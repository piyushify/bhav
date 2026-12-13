import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:powersync/powersync.dart' as ps;
import 'package:shared_preferences/shared_preferences.dart';
import 'config.dart';
import 'store.dart';

/// Supabase login (plain HTTPS, no plugin), the PowerSync connection, and photo copying to Supabase Storage.
/// PowerSync itself moves the table data in both directions; this class only provides the login token,
/// sends the phone's changes to Supabase (see _Connector.uploadData) and reports the status.
class Cloud extends ChangeNotifier {
  final Store store;
  Cloud(this.store);

  SharedPreferences? _p;
  String state = 'off'; // off, idle, syncing, offline, error
  String message = '';
  String? email, _uid, _access, _refresh;
  DateTime? _exp, last;
  StreamSubscription? _sub;
  Timer? _imgT;
  bool _imgBusy = false;
  final _miss = <String>{}; // photos not in the cloud yet; asked for again after a minute
  Timer? _retry;

  bool get enabled => ![supabaseUrl, supabaseAnonKey, powersyncUrl].any((v) => v.contains('YOUR-'));
  bool get signedIn => _uid != null;
  String? get access => _access;
  Map<String, String> get headers => {'apikey': supabaseAnonKey, 'Authorization': 'Bearer $_access', 'Content-Type': 'application/json'};

  Future<void> init() async {
    _p = await SharedPreferences.getInstance();
    final a = _p!.getString('cloud_auth');
    if (a != null) {
      try {
        final j = jsonDecode(a) as Map<String, dynamic>;
        _uid = j['uid'] as String?;
        email = j['email'] as String?;
        _access = j['access'] as String?;
        _refresh = j['refresh'] as String?;
        _exp = DateTime.fromMillisecondsSinceEpoch((j['exp'] as int?) ?? 0);
      } catch (_) {
        // a damaged saved login must never stop the app from opening; the person just signs in again
        _uid = _access = _refresh = email = null;
        await _p!.remove('cloud_auth');
      }
    }
    store.addListener(_imgSoon);
    if (enabled && signedIn) unawaited(connect());
  }

  void _set(String st, String m) {
    state = st;
    message = m;
    notifyListeners();
  }

  // ---- login ----
  void _keepAuth(Map<String, dynamic> j) {
    _access = j['access_token'] as String?;
    _refresh = j['refresh_token'] as String?;
    _exp = DateTime.now().add(Duration(seconds: (j['expires_in'] as num?)?.toInt() ?? 3600));
    final u = j['user'] as Map<String, dynamic>?;
    if (u != null) {
      _uid = u['id'] as String?;
      email = u['email'] as String?;
    }
    _p?.setString('cloud_auth', jsonEncode({'uid': _uid, 'email': email, 'access': _access, 'refresh': _refresh, 'exp': _exp!.millisecondsSinceEpoch}));
  }

  Never _fail(http.Response r) {
    var m = r.body;
    try {
      final j = jsonDecode(r.body) as Map<String, dynamic>;
      m = '${j['message'] ?? j['msg'] ?? j['error_description'] ?? r.body}';
    } catch (_) {}
    throw '$m (${r.statusCode})';
  }

  Future<void> signIn(String e, String pw) async {
    final r = await http
        .post(Uri.parse('$supabaseUrl/auth/v1/token?grant_type=password'),
            headers: {'apikey': supabaseAnonKey, 'Content-Type': 'application/json'}, body: jsonEncode({'email': e, 'password': pw}))
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) _fail(r);
    _keepAuth(jsonDecode(r.body) as Map<String, dynamic>);
    await connect();
  }

  Future<void>? _refreshing;

  Future<void> ensureToken() {
    if (_exp != null && DateTime.now().isBefore(_exp!.subtract(const Duration(minutes: 2)))) return Future<void>.value();
    return _refreshing ??= _refreshToken().whenComplete(() => _refreshing = null);
  }

  Future<void> _refreshToken() async {
    if (_refresh == null) throw 'Please sign in again.';
    final r = await http
        .post(Uri.parse('$supabaseUrl/auth/v1/token?grant_type=refresh_token'),
            headers: {'apikey': supabaseAnonKey, 'Content-Type': 'application/json'}, body: jsonEncode({'refresh_token': _refresh}))
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw 'Please sign in again.';
    _keepAuth(jsonDecode(r.body) as Map<String, dynamic>);
  }

  Future<void> signOut() async {
    await _sub?.cancel();
    _sub = null;
    try {
      await store.pdb.disconnect(); // the data stays on the phone
    } catch (_) {}
    _uid = _access = _refresh = email = null;
    await _p?.remove('cloud_auth');
    _set('off', '');
  }

  // ---- sending changes ----
  Future<http.Response> send(Map<String, dynamic> c) {
    final url = Uri.parse('$supabaseUrl/rest/v1/${c['table']}');
    final one = url.replace(query: 'id=eq.${c['id']}');
    return (switch (c['op']) {
      'put' => http.post(url,
          headers: {...headers, 'Prefer': 'resolution=merge-duplicates,return=minimal'},
          body: jsonEncode({...?(c['data'] as Map<String, dynamic>?), 'id': c['id']})),
      'patch' => http.patch(one, headers: headers, body: jsonEncode(c['data'])),
      _ => http.delete(one, headers: headers),
    })
        .timeout(const Duration(seconds: 30));
  }

  List<String> get rejected => _p?.getStringList('cloud_rejected') ?? [];

  Future<void> setAside(Map<String, dynamic> c) async {
    await _p!.setStringList('cloud_rejected', [...rejected, jsonEncode(c)]);
    notifyListeners();
  }

  Future<void> retryRejected() async {
    try {
      await ensureToken();
      final sent = <String>{};
      for (final s in rejected) {
        final r = await send(jsonDecode(s) as Map<String, dynamic>);
        if (r.statusCode < 300) sent.add(s);
      }
      await _p!.setStringList('cloud_rejected', rejected.where((s) => !sent.contains(s)).toList());
      notifyListeners();
    } catch (e) {
      _set('error', '$e');
    }
  }

  // ---- PowerSync connection ----
  Future<void> connect() async {
    if (!enabled || !signedIn) return;
    _set('syncing', 'Connecting...');
    try {
      _sub ??= store.pdb.statusStream.listen(_onStatus);
      await store.pdb.connect(connector: _Connector(this));
    } catch (e) {
      _set('error', '$e');
    }
  }

  void _onStatus(ps.SyncStatus s) {
    last = s.lastSyncedAt;
    if (s.anyError != null) {
      _set('error', '${s.anyError}');
    } else if (!s.connected) {
      _set('offline', 'Offline. Changes are saved on this phone and will be sent later.');
    } else if (s.uploading || s.downloading) {
      _set('syncing', s.uploading ? 'Sending changes...' : 'Receiving changes...');
    } else {
      _set('idle', 'Up to date');
      _imgSoon();
    }
  }

  // ---- photos (PowerSync does not move files, so they go to Supabase Storage) ----
  void _imgSoon() {
    if (!enabled || !signedIn || state == 'off') return;
    _imgT?.cancel();
    _imgT = Timer(const Duration(seconds: 5), () => unawaited(_syncImages()));
  }

  Future<void> _syncImages() async {
    if (_imgBusy || _p == null) return;
    _imgBusy = true;
    var again = false;
    _miss.clear();
    try {
      await ensureToken();
      final up = (_p!.getStringList('cloud_up_$_uid') ?? []).toSet();
      for (final n in store.imageNames()) {
        final f = File(store.imgPath(n));
        if (await f.exists()) {
          if (up.contains(n)) continue;
          final r = await http
              .post(Uri.parse('$supabaseUrl/storage/v1/object/bhav-images/$_uid/$n'),
                  headers: {'apikey': supabaseAnonKey, 'Authorization': 'Bearer $_access', 'Content-Type': 'application/octet-stream', 'x-upsert': 'true'},
                  body: await f.readAsBytes())
              .timeout(const Duration(seconds: 60));
          if (r.statusCode >= 200 && r.statusCode < 300) {
            up.add(n);
          } else {
            again = true;
          }
        } else {
          if (_miss.contains(n)) continue;
          final r = await http
              .get(Uri.parse('$supabaseUrl/storage/v1/object/authenticated/bhav-images/$_uid/$n'), headers: {'apikey': supabaseAnonKey, 'Authorization': 'Bearer $_access'})
              .timeout(const Duration(seconds: 60));
          if (r.statusCode == 200) {
            await f.parent.create(recursive: true);
            await f.writeAsBytes(r.bodyBytes);
            up.add(n);
            store.notifyListeners2();
          } else if (r.statusCode == 400 || r.statusCode == 404) {
            _miss.add(n);
          }
        }
      }
      again = again || _miss.isNotEmpty;
      await _p!.setStringList('cloud_up_$_uid', up.toList());
    } catch (_) {
      again = true;
      // photos are retried on the next sync; they must never stop the data sync
    } finally {
      _imgBusy = false;
      _retry?.cancel();
      if (again && signedIn) _retry = Timer(const Duration(minutes: 1), _imgSoon);
    }
  }
}

/// Tells PowerSync how to log in and how to send the phone's changes to Supabase.
class _Connector extends ps.PowerSyncBackendConnector {
  final Cloud c;
  _Connector(this.c);

  @override
  Future<ps.PowerSyncCredentials?> fetchCredentials() async {
    if (!c.signedIn) return null;
    await c.ensureToken();
    return ps.PowerSyncCredentials(endpoint: powersyncUrl, token: c.access!);
  }

  @override
  Future<void> uploadData(ps.PowerSyncDatabase database) async {
    final tx = await database.getNextCrudTransaction();
    if (tx == null) return;
    await c.ensureToken();
    for (final op in tx.crud) {
      final change = <String, dynamic>{'op': op.op.name, 'table': op.table, 'id': op.id, 'data': op.opData};
      final r = await c.send(change);
      if (r.statusCode < 300) continue;
      // Database codes 22xxx and 23xxx mean this data itself is invalid: keep a copy and go on.
      // Anything else (login, setup, network, server) stays queued and is tried again.
      if (RegExp(r'"code"\s*:\s*"2[23]').hasMatch(r.body)) {
        await c.setAside({...change, 'error': r.body});
      } else {
        throw 'Upload failed (${r.statusCode}) for ${op.table}: ${r.body}';
      }
    }
    await tx.complete();
  }
}
