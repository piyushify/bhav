import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:powersync/powersync.dart' as ps;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'db.dart';

const places = <String, String>{'sd': 'Shop down', 'su': 'Shop up', 'gd': 'Godown', 'hm': 'Home'};
const priceTypes = <String, String>{
  'cp': 'Cost price',
  'mr': 'Min retail',
  'mw': 'Min wholesale',
  'ur': 'Usual retail',
  'uw': 'Usual wholesale',
};
// Where to restock each place from, in order.
const _chain = <String, List<String>>{'sd': ['su', 'gd', 'hm'], 'su': ['gd', 'hm']};
const _uuid = Uuid();
String uid() => _uuid.v4(); // Postgres ids are uuids
String money(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

/// Reads money typed by a person: "1,200" and "₹ 1200" are both 1200. Null if not a valid amount.
double? amount(String s) {
  final x = double.tryParse(s.replaceAll(RegExp(r'[,\s₹]'), ''));
  return x != null && x.isFinite && x >= 0 ? x : null;
}

/// category id -> parent id. Loops (two phones moving categories into each other) are broken,
/// and categories whose parent was deleted are left out.
Map<String, String?> liveParents(Map<String, String?> all) {
  final par = Map<String, String?>.of(all);
  for (final id in all.keys) {
    final seen = <String>[id];
    var x = par[id];
    while (x != null && !seen.contains(x)) {
      seen.add(x);
      x = par[x];
    }
    if (x != null) {
      final loop = seen.sublist(seen.indexOf(x))..sort();
      par[loop.first] = null;
    }
  }
  bool rooted(String id) {
    var x = par[id];
    while (x != null) {
      if (!par.containsKey(x)) return false;
      x = par[x];
    }
    return true;
  }

  return {for (final id in par.keys) if (rooted(id)) id: par[id]};
}

/// One ledger row: a 'count' row sets the stock (delta holds the counted number), others add to it.
int applyMove(int now, String? ref, int delta) => ref == 'count' ? delta : now + delta;

Map<String, dynamic> parsePrices(List<String> v) {
  final m = <String, dynamic>{};
  var i = 0;
  for (final k in priceTypes.keys) {
    final x = amount(v[i++]);
    if (x != null) m[k] = x;
  }
  return m;
}

class Alert {
  final String kind, text;
  final String? cat, item, from, to;
  final int max;
  Alert(this.kind, this.text, this.cat, {this.item, this.from, this.to, this.max = 0});
}

/// One row-level change, kept so it can be undone: before == null is an insert, after == null is a delete.
class _Op {
  final String t;
  final Map<String, Object?>? before, after;
  _Op(this.t, this.before, this.after);
  _Op get inv => _Op(t, after, before);
}

/// The app's data. PowerSync keeps it on the phone and in step with Supabase; Drift reads it.
/// The lists below are rebuilt from the database after every change, so the screens can read them directly.
class Store extends ChangeNotifier {
  late final ps.PowerSyncDatabase pdb;
  late final AppDb db;
  SharedPreferences? _p;
  Timer? _t;
  final _undo = <List<_Op>>[];
  final _redo = <List<_Op>>[];

  List<Map<String, dynamic>> cats = [], products = [], sales = [];

  int get low => _p?.getInt('bhav_low') ?? 3;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  List<Map<String, dynamic>> colors(Map p) => (p['colors'] as List).cast<Map<String, dynamic>>();
  Iterable<Map<String, dynamic>> get allColors => products.expand((p) => colors(p));

  Future<void> init() async {
    _p = await SharedPreferences.getInstance();
    final dir = Directory('${Directory.systemTemp.parent.path}/bhav_db')..createSync(recursive: true);
    pdb = ps.PowerSyncDatabase(schema: psSchema, path: '${dir.path}/bhav.db');
    await pdb.initialize();
    db = AppDb(pdb);
    try {
      await _importLegacy();
    } catch (_) {
      // the old data could not be read; start normally instead of crashing
    }
    await _reload();
    // Reload whenever anything changes, including changes that arrive from the cloud.
    for (final q in <Stream<Object>>[
      db.select(db.categories).watch(),
      db.select(db.products).watch(),
      db.select(db.productImages).watch(),
      db.select(db.productColors).watch(),
      db.select(db.stockMoves).watch(),
      db.select(db.sales).watch(),
    ]) {
      q.listen((_) {
        _t?.cancel();
        _t = Timer(const Duration(milliseconds: 40), _reload);
      });
    }
  }

  Future<void>? _loop;
  bool _again = false;

  /// Reloads never overlap (an older one finishing last could show old data). A request that arrives
  /// during a reload makes it run once more, and the caller waits for that final pass.
  Future<void> _reload() {
    if (_loop != null) {
      _again = true;
      return _loop!;
    }
    return _loop = _reloadLoop();
  }

  Future<void> _reloadLoop() async {
    try {
      do {
        _again = false;
        await _reloadOnce();
      } while (_again);
    } finally {
      _loop = null;
    }
  }

  Future<void> _reloadOnce() async {
    int o(int? a, String x, int? b, String y) {
      final c = (a ?? 0).compareTo(b ?? 0);
      return c != 0 ? c : x.compareTo(y);
    }

    final cr = await db.select(db.categories).get();
    final pr = await db.select(db.products).get();
    final ir = await db.select(db.productImages).get();
    final kr = await db.select(db.productColors).get();
    final mr = await db.select(db.stockMoves).get();
    final sr = await db.select(db.sales).get();
    cr.sort((a, b) => o(a.ts, a.id, b.ts, b.id));
    pr.sort((a, b) => o(a.ts, a.id, b.ts, b.id));
    ir.sort((a, b) => o(a.ts, a.id, b.ts, b.id));
    kr.sort((a, b) => o(a.ts, a.id, b.ts, b.id));
    mr.sort((a, b) => o(a.ts, a.id, b.ts, b.id));
    sr.sort((a, b) => o(a.ts, a.id, b.ts, b.id));

    Map<String, dynamic> prices(double? a, double? b, double? c, double? d, double? e) =>
        <String, dynamic>{if (a != null) 'cp': a, if (b != null) 'mr': b, if (c != null) 'mw': c, if (d != null) 'ur': d, if (e != null) 'uw': e};

    // stock = sum of the ledger; a place only appears once something was recorded there
    final stock = <String, Map<String, dynamic>>{};
    for (final m in mr) {
      final s = stock.putIfAbsent(m.colorId ?? '', () => <String, dynamic>{});
      final k = m.place ?? '';
      s[k] = applyMove((s[k] as int?) ?? 0, m.ref, m.delta ?? 0);
    }

    // drop anything whose parent was deleted on another phone
    final par = liveParents({for (final c in cr) c.id: c.parentId});
    final live = cr.where((c) => par.containsKey(c.id)).toList();
    final catIds = par.keys.toSet();
    final imgs = <String, List<String>>{};
    for (final i in ir) {
      (imgs[i.productId ?? ''] ??= <String>[]).add(i.file ?? '');
    }
    final cols = <String, List<Map<String, dynamic>>>{};
    for (final c in kr) {
      (cols[c.productId ?? ''] ??= <Map<String, dynamic>>[]).add(<String, dynamic>{
        'id': c.id,
        'pid': c.productId,
        'name': c.name ?? '',
        'code': c.code ?? '',
        'img': c.photo,
        'stock': stock[c.id] ?? <String, dynamic>{},
      });
    }
    cats = [
      for (final c in live) <String, dynamic>{'id': c.id, 'name': c.name ?? '', 'parent': par[c.id], 'prices': prices(c.pCp, c.pMr, c.pMw, c.pUr, c.pUw)},
    ];
    products = [
      for (final p in pr)
        if (catIds.contains(p.categoryId))
          <String, dynamic>{
            'id': p.id,
            'cat': p.categoryId,
            'name': p.name ?? '',
            'code': p.code ?? '',
            'images': imgs[p.id] ?? <String>[],
            'prices': prices(p.pCp, p.pMr, p.pMw, p.pUr, p.pUw),
            'colors': cols[p.id] ?? <Map<String, dynamic>>[],
          },
    ];
    sales = [
      for (final s in sr)
        <String, dynamic>{'id': s.id, 'item': s.colorId, 'place': s.place, 'qty': s.qty ?? 0, 'rate': s.rate ?? 0.0, 'mode': s.mode ?? 'retail', 'cost': s.cost, 't': s.ts ?? 0},
    ];
    notifyListeners();
  }

  // ---- changes are made as lists of row operations so they can be undone ----
  int get _now => DateTime.now().millisecondsSinceEpoch;

  Future<Map<String, Object?>?> _row(String t, String id) async {
    final r = await pdb.getAll('SELECT * FROM $t WHERE id = ?', [id]);
    return r.isEmpty ? null : Map<String, Object?>.from(r.first);
  }

  _Op _ins(String t, Map<String, Object?> row) => _Op(t, null, row);

  Future<void> _delTo(List<_Op> ops, String t, String id) async {
    final b = await _row(t, id);
    if (b != null) ops.add(_Op(t, b, null));
  }

  Future<void> _updTo(List<_Op> ops, String t, String id, Map<String, Object?> changes) async {
    final b = await _row(t, id);
    if (b != null) ops.add(_Op(t, b, {...b, ...changes}));
  }

  Future<void> _exec(dynamic tx, _Op o) async {
    if (o.after == null) {
      await tx.execute('DELETE FROM ${o.t} WHERE id = ?', [o.before!['id']]);
      return;
    }
    final a = o.after!;
    if (o.before == null) {
      final k = a.keys.toList();
      await tx.execute('INSERT INTO ${o.t} (${k.join(',')}) VALUES (${List.filled(k.length, '?').join(',')})', [for (final c in k) a[c]]);
      return;
    }
    final k = a.keys.where((c) => c != 'id' && a[c] != o.before![c]).toList();
    if (k.isEmpty) return;
    await tx.execute('UPDATE ${o.t} SET ${k.map((c) => '$c = ?').join(',')} WHERE id = ?', [for (final c in k) a[c], a['id']]);
  }

  Future<void> _run(List<_Op> ops, {bool record = true}) async {
    if (ops.isEmpty) return;
    await pdb.writeTransaction((tx) async {
      for (final o in ops) {
        await _exec(tx, o);
      }
    });
    if (record) {
      _undo.add(ops);
      _redo.clear();
      if (_undo.length > 80) _undo.removeAt(0);
    }
    await _reload();
  }

  Future<void> undo() async {
    if (_undo.isEmpty) return;
    final ops = _undo.removeLast();
    await _run([for (final o in ops.reversed) o.inv], record: false);
    _redo.add(ops);
    notifyListeners();
  }

  Future<void> redo() async {
    if (_redo.isEmpty) return;
    final ops = _redo.removeLast();
    await _run(ops, record: false);
    _undo.add(ops);
    notifyListeners();
  }

  /// Lets the cloud code redraw the screens after photos have been downloaded.
  void notifyListeners2() => notifyListeners();

  void setLow(int n) {
    _p?.setInt('bhav_low', n);
    notifyListeners();
  }

  // ---- images (files live in the app's private folder; sync copies them to Supabase Storage) ----
  String get _root => '${Directory.systemTemp.parent.path}/bhav_images';
  String imgPath(String file) => '$_root/$file';

  Future<String> _store(XFile f) async {
    final dir = Directory(_root);
    if (!await dir.exists()) await dir.create(recursive: true);
    final dot = f.path.lastIndexOf('.');
    final ext = dot > 0 && f.path.length - dot <= 5 ? f.path.substring(dot) : '.jpg';
    final file = '${uid()}$ext';
    await File(f.path).copy('$_root/$file');
    return file;
  }

  Set<String> imageNames() {
    final r = <String>{};
    for (final p in products) {
      for (final i in p['images'] as List) {
        r.add('$i');
      }
      for (final c in colors(p)) {
        if (c['img'] != null) r.add('${c['img']}');
      }
    }
    return r;
  }

  Future<void> addProductImage(Map p, XFile f) async {
    final n = await _store(f);
    await _run([_ins('product_images', {'id': uid(), 'product_id': p['id'], 'file': n, 'ts': _now})]);
  }

  Future<void> removeProductImage(Map p, String file) async {
    final ops = <_Op>[];
    for (final r in await pdb.getAll('SELECT id FROM product_images WHERE product_id = ? AND file = ?', [p['id'], file])) {
      await _delTo(ops, 'product_images', r['id'] as String);
    }
    await _run(ops);
  }

  Future<void> setColorImage(Map cv, XFile f) async {
    final n = await _store(f);
    final ops = <_Op>[];
    await _updTo(ops, 'colors', cv['id'] as String, {'photo': n});
    await _run(ops);
  }

  Future<void> clearColorImage(Map cv) async {
    final ops = <_Op>[];
    await _updTo(ops, 'colors', cv['id'] as String, {'photo': null});
    await _run(ops);
  }

  // ---- categories ----
  Map<String, Object?> _pc(Map prices) => {'p_cp': prices['cp'], 'p_mr': prices['mr'], 'p_mw': prices['mw'], 'p_ur': prices['ur'], 'p_uw': prices['uw']};

  Future<String> addCats(String? parent, List<String> names, Map<String, dynamic> prices) async {
    var last = '';
    var t = _now;
    final ops = <_Op>[];
    for (final n in names) {
      last = uid();
      ops.add(_ins('categories', {'id': last, 'name': n, 'parent_id': parent, ..._pc(prices), 'ts': t++}));
    }
    await _run(ops);
    return last;
  }

  Future<void> editCat(String id, String n, Map<String, dynamic> prices) async {
    final ops = <_Op>[];
    await _updTo(ops, 'categories', id, {'name': n, ..._pc(prices)});
    await _run(ops);
  }

  Future<bool> moveCat(String id, String? parent) async {
    if (parent != null && sub(id).contains(parent)) return false;
    final ops = <_Op>[];
    await _updTo(ops, 'categories', id, {'parent_id': parent});
    await _run(ops);
    return true;
  }

  Future<void> delCat(String id) async {
    final ops = <_Op>[];
    for (final c in sub(id)) {
      for (final p in products.where((p) => p['cat'] == c)) {
        await _delProductOps(ops, p['id'] as String);
      }
      await _delTo(ops, 'categories', c);
    }
    await _run(ops);
  }

  // ---- products and colors ----
  Future<void> _delColorOps(List<_Op> ops, String cid) async {
    for (final r in await pdb.getAll('SELECT id FROM stock_moves WHERE color_id = ?', [cid])) {
      await _delTo(ops, 'stock_moves', r['id'] as String);
    }
    await _delTo(ops, 'colors', cid);
  }

  Future<void> _delProductOps(List<_Op> ops, String pid) async {
    for (final r in await pdb.getAll('SELECT id FROM product_images WHERE product_id = ?', [pid])) {
      await _delTo(ops, 'product_images', r['id'] as String);
    }
    for (final r in await pdb.getAll('SELECT id FROM colors WHERE product_id = ?', [pid])) {
      await _delColorOps(ops, r['id'] as String);
    }
    await _delTo(ops, 'products', pid);
  }

  /// "Maroon (C-101), Navy" becomes two colors; the text in brackets is the color code.
  List<_Op> _colorOps(String text, String pid, {bool blankIfEmpty = false}) {
    final ops = <_Op>[];
    var t = _now;
    for (final part in text.split(',')) {
      final s = part.trim();
      if (s.isEmpty) continue;
      final m = RegExp(r'^(.*?)\s*\((.*)\)\s*$').firstMatch(s);
      ops.add(_ins('colors', {'id': uid(), 'product_id': pid, 'name': (m?.group(1) ?? s).trim(), 'code': (m?.group(2) ?? '').trim(), 'photo': null, 'ts': t++}));
    }
    if (ops.isEmpty && blankIfEmpty) ops.add(_ins('colors', {'id': uid(), 'product_id': pid, 'name': '', 'code': '', 'photo': null, 'ts': t}));
    return ops;
  }

  Future<String> addProduct(String catId, String name, String code, String colorsText, Map<String, dynamic> prices) async {
    final id = uid();
    await _run([
      _ins('products', {'id': id, 'category_id': catId, 'name': name, 'code': code, ..._pc(prices), 'ts': _now}),
      ..._colorOps(colorsText, id, blankIfEmpty: true),
    ]);
    return id;
  }

  Future<void> editProduct(Map p, String name, String code) async {
    final ops = <_Op>[];
    await _updTo(ops, 'products', p['id'] as String, {'name': name, 'code': code});
    await _run(ops);
  }

  Future<void> moveProduct(Map p, String catId) async {
    final ops = <_Op>[];
    await _updTo(ops, 'products', p['id'] as String, {'category_id': catId});
    await _run(ops);
  }

  Future<void> setProductPrices(Map p, Map<String, dynamic> prices) async {
    final ops = <_Op>[];
    await _updTo(ops, 'products', p['id'] as String, _pc(prices));
    await _run(ops);
  }

  Future<void> delProduct(Map p) async {
    final ops = <_Op>[];
    await _delProductOps(ops, p['id'] as String);
    await _run(ops);
  }

  Future<void> addColors(Map p, String text) => _run(_colorOps(text, p['id'] as String));

  Future<void> editColor(Map cv, String name, String code) async {
    final ops = <_Op>[];
    await _updTo(ops, 'colors', cv['id'] as String, {'name': name, 'code': code});
    await _run(ops);
  }

  Future<void> delColor(Map cv) async {
    final ops = <_Op>[];
    await _delColorOps(ops, cv['id'] as String);
    await _run(ops);
  }

  // ---- stock and sales (every change is a ledger row) ----
  void _bump(Map cv, String place, int d) {
    final st = cv['stock'] as Map<String, dynamic>;
    st[place] = ((st[place] as int?) ?? 0) + d;
  }

  Future<void> setStock(Map cv, String place, int n) async {
    final d = (n < 0 ? 0 : n) - qty(cv, place);
    _bump(cv, place, d);
    notifyListeners();
    await _run([_ins('stock_moves', {'id': uid(), 'color_id': cv['id'], 'place': place, 'delta': d, 'ref': null, 'ts': _now})]);
  }

  Future<void> countStock(Map cv, String place, int n) async {
    final v = n < 0 ? 0 : n;
    if (v == qty(cv, place)) return;
    _bump(cv, place, v - qty(cv, place));
    notifyListeners();
    await _run([_ins('stock_moves', {'id': uid(), 'color_id': cv['id'], 'place': place, 'delta': v, 'ref': 'count', 'ts': _now})]);
  }

  Future<void> move(Map cv, String from, String to, int n) async {
    final ref = uid(), t = _now;
    _bump(cv, from, -n);
    _bump(cv, to, n);
    notifyListeners();
    await _run([
      _ins('stock_moves', {'id': uid(), 'color_id': cv['id'], 'place': from, 'delta': -n, 'ref': ref, 'ts': t}),
      _ins('stock_moves', {'id': uid(), 'color_id': cv['id'], 'place': to, 'delta': n, 'ref': ref, 'ts': t}),
    ]);
  }

  Future<void> sell(String place, String mode, List<Map<String, dynamic>> lines) async {
    final ops = <_Op>[];
    final t = _now;
    for (final l in lines) {
      final cid = l['item'] as String, sid = uid(), n = l['qty'] as int;
      ops.add(_ins('sales', {'id': sid, 'color_id': cid, 'place': place, 'qty': n, 'rate': l['rate'], 'mode': mode, 'ts': t}));
      ops.add(_ins('stock_moves', {'id': uid(), 'color_id': cid, 'place': place, 'delta': -n, 'ref': sid, 'ts': t}));
      final cv = col(cid);
      ops[ops.length - 2].after!['cost'] = cv == null ? null : price(pOf(cv), 'cp');
      if (cv != null) _bump(cv, place, -n);
    }
    notifyListeners();
    await _run(ops);
  }

  Future<void> undoSale(String id) async {
    final ops = <_Op>[];
    for (final r in await pdb.getAll('SELECT id FROM stock_moves WHERE ref = ?', [id])) {
      await _delTo(ops, 'stock_moves', r['id'] as String);
    }
    await _delTo(ops, 'sales', id);
    await _run(ops);
  }

  // ---- bring over data saved by the earlier JSON version of Bhav (same app id), once ----
  Future<void> _importLegacy() async {
    final raw = _p!.getString('bhav');
    if (raw == null || _p!.getBool('bhav_imported') == true) return;
    final n = (await pdb.getAll('SELECT count(*) AS n FROM categories')).first['n'] as int;
    if (n > 0) {
      await _p!.setBool('bhav_imported', true);
      return;
    }
    final d = jsonDecode(raw) as Map<String, dynamic>;
    if (d['products'] == null) return;
    var t = _now;
    final ops = <_Op>[];
    final cm = <String, String>{};
    final c0 = (d['cats'] as List).cast<Map<String, dynamic>>();
    for (final c in c0) {
      cm[c['id'] as String] = uid();
    }
    for (final c in c0) {
      final pr = (c['prices'] as Map?) ?? {};
      ops.add(_ins('categories', {
        'id': cm[c['id']],
        'name': c['name'],
        'parent_id': cm[c['parent']],
        'p_cp': (pr['cp'] as num?)?.toDouble(),
        'p_mr': (pr['mr'] as num?)?.toDouble(),
        'p_mw': (pr['mw'] as num?)?.toDouble(),
        'p_ur': (pr['ur'] as num?)?.toDouble(),
        'p_uw': (pr['uw'] as num?)?.toDouble(),
        'ts': t++,
      }));
    }
    final colMap = <String, String>{};
    for (final p in (d['products'] as List).cast<Map<String, dynamic>>()) {
      final pid = uid();
      final pr = (p['prices'] as Map?) ?? {};
      ops.add(_ins('products', {
        'id': pid,
        'category_id': cm[p['cat']],
        'name': p['name'],
        'code': p['code'],
        'p_cp': (pr['cp'] as num?)?.toDouble(),
        'p_mr': (pr['mr'] as num?)?.toDouble(),
        'p_mw': (pr['mw'] as num?)?.toDouble(),
        'p_ur': (pr['ur'] as num?)?.toDouble(),
        'p_uw': (pr['uw'] as num?)?.toDouble(),
        'ts': t++,
      }));
      for (final f in (p['images'] as List? ?? [])) {
        ops.add(_ins('product_images', {'id': uid(), 'product_id': pid, 'file': '$f', 'ts': t++}));
      }
      for (final c in (p['colors'] as List).cast<Map<String, dynamic>>()) {
        final cid = uid();
        colMap[c['id'] as String] = cid;
        ops.add(_ins('colors', {'id': cid, 'product_id': pid, 'name': c['name'], 'code': c['code'], 'photo': c['img'], 'ts': t++}));
        ((c['stock'] as Map?) ?? {}).forEach((place, v) {
          ops.add(_ins('stock_moves', {'id': uid(), 'color_id': cid, 'place': place, 'delta': (v as num).toInt(), 'ref': 'import', 'ts': t++}));
        });
      }
    }
    for (final s in (d['sales'] as List? ?? []).cast<Map<String, dynamic>>()) {
      final cid = colMap[s['item']];
      if (cid == null) continue;
      ops.add(_ins('sales', {'id': uid(), 'color_id': cid, 'place': s['place'], 'qty': s['qty'], 'rate': (s['rate'] as num?)?.toDouble() ?? 0.0, 'mode': s['mode'] ?? 'retail', 'ts': s['t']}));
    }
    await _run(ops, record: false);
    await _p!.setInt('bhav_low', (d['low'] as int?) ?? 3);
    await _p!.setBool('bhav_imported', true);
  }

  // ---- queries ----
  Map<String, dynamic>? cat(String? id) {
    for (final c in cats) {
      if (c['id'] == id) return c;
    }
    return null;
  }

  Map<String, dynamic>? prod(String id) {
    for (final p in products) {
      if (p['id'] == id) return p;
    }
    return null;
  }

  Map<String, dynamic>? col(String id) {
    for (final c in allColors) {
      if (c['id'] == id) return c;
    }
    return null;
  }

  Map<String, dynamic> pOf(Map cv) => prod(cv['pid'] as String)!;

  List<Map<String, dynamic>> kids(String? p) => cats.where((c) => c['parent'] == p).toList();
  List<String> sub(String id) => [id, for (final k in kids(id)) ...sub(k['id'] as String)];

  List<String> chainOf(String id) {
    final r = <String>[];
    String? x = id;
    while (x != null) {
      r.insert(0, x);
      x = cat(x)!['parent'] as String?;
    }
    return r;
  }

  String path(String id) => chainOf(id).skip(1).map((x) => cat(x)!['name']).join(' / ');

  /// Price of a type for a category, taken from the nearest category above that sets it.
  double? catPrice(String? id, String k) {
    String? x = id;
    while (x != null) {
      final c = cat(x)!;
      final v = (c['prices'] as Map?)?[k];
      if (v != null) return (v as num).toDouble();
      x = c['parent'] as String?;
    }
    return null;
  }

  /// A product's own price if set, otherwise its category's.
  double? price(Map p, String k) {
    final v = (p['prices'] as Map?)?[k];
    if (v != null) return (v as num).toDouble();
    return catPrice(p['cat'] as String, k);
  }

  bool ownPrice(Map p, String k) => (p['prices'] as Map?)?[k] != null;

  Map<String, dynamic> _st(Map cv) => cv['stock'] as Map<String, dynamic>;
  int qty(Map cv, String place) {
    final st = _st(cv);
    if (place == 'all') return places.keys.fold(0, (a, k) => a + ((st[k] as int?) ?? 0));
    return (st[place] as int?) ?? 0;
  }

  int pqty(Map p, String place) => colors(p).fold(0, (a, c) => a + qty(c, place));

  String pname(Map p) {
    final n = '${p['name']} ${p['code']}'.trim();
    return n.isEmpty ? 'Unnamed' : n;
  }

  String vname(Map cv) {
    final n = '${cv['name']} ${cv['code']}'.trim();
    return n.isEmpty ? 'Standard' : n;
  }

  String plabel(Map p) {
    final pa = path(p['cat'] as String);
    return pa.isEmpty ? pname(p) : '$pa: ${pname(p)}';
  }

  String clabel(Map cv) => '${plabel(pOf(cv))}, ${vname(cv)}';

  /// (pieces, value at cost, value at usual retail)
  (int, double, double) roll(String? id, String place) {
    final ids = id == null ? null : sub(id);
    int n = 0;
    double cv = 0, rv = 0;
    for (final p in products) {
      if (ids != null && !ids.contains(p['cat'])) continue;
      final q = pqty(p, place);
      n += q;
      cv += q * (price(p, 'cp') ?? 0);
      rv += q * (price(p, 'ur') ?? 0);
    }
    return (n, cv, rv);
  }

  // ---- notifications ----
  List<Alert> alerts() {
    final out = <Alert>[];
    final low = this.low;
    final wk = DateTime.now().millisecondsSinceEpoch - 604800000;
    for (final cv in allColors) {
      final st = _st(cv);
      final cid = pOf(cv)['cat'] as String;
      final nm = clabel(cv);
      int? g(String k) => st[k] as int?;
      int n(String k) => g(k) ?? 0;
      MapEntry<String, int>? src(List<String> ks) {
        for (final k in ks) {
          if (n(k) > 0) return MapEntry(k, n(k));
        }
        return null;
      }

      final tot = qty(cv, 'all');
      for (final k in places.keys) {
        if (n(k) < 0) out.add(Alert('check', '$nm: ${places[k]} shows ${n(k)}. Count it again.', cid));
      }
      if (places.keys.every((k) => g(k) == 0)) {
        out.add(Alert('buy', '$nm: out of stock everywhere. Buy more.', cid));
        continue;
      }
      var nos = false;
      _chain.forEach((k, ks) {
        final x = g(k);
        if (x == null) return;
        final s = src(ks);
        if (x == 0) {
          if (s != null) {
            out.add(Alert('out', '$nm: ${places[k]} finished. Get from ${places[s.key]} (${s.value}).', cid,
                item: cv['id'] as String, from: s.key, to: k, max: s.value));
          } else if (!nos) {
            nos = true;
            out.add(Alert('buy', '$nm: ${places[k]} finished and nothing left elsewhere. Buy more.', cid));
          }
        } else if (x <= low) {
          if (s != null) {
            out.add(Alert('low', '$nm: ${places[k]} running low ($x left). Get from ${places[s.key]} (${s.value}).', cid,
                item: cv['id'] as String, from: s.key, to: k, max: s.value));
          } else {
            nos = true;
            out.add(Alert('low', '$nm: ${places[k]} running low ($x left) and nothing in the other places.', cid));
          }
        }
      });
      if (tot > 0 && tot <= low && !nos) {
        out.add(Alert('buy', '$nm: only $tot left in all places. Buy more.', cid));
      }
      final sold = sales.where((s) => s['item'] == cv['id'] && (s['t'] as int) >= wk).fold(0, (a, s) => a + (s['qty'] as int));
      if (sold >= 3 && tot > low) {
        final dl = tot ~/ (sold / 7);
        if (dl <= 7) out.add(Alert('fast', '$nm: sold $sold in 7 days, about $dl days of stock left. Buy more.', cid));
      }
    }
    for (final p in products) {
      if (pqty(p, 'all') > 0 && price(p, 'ur') == null) {
        out.add(Alert('price', '${plabel(p)}: has stock but no usual retail price. Set a price.', p['cat'] as String));
      }
    }
    return out;
  }
}
