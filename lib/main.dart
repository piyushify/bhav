import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'cloud.dart';
import 'store.dart';

const placeColors = <String, Color>{
  'sd': Color(0xFFB3205F),
  'su': Color(0xFF0E8A7D),
  'gd': Color(0xFFC27A00),
  'hm': Color(0xFF4757B8),
};

// ----------------------------------------------------------------- app ----
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final s = Store();
    await s.init();
    final sy = Cloud(s);
    await sy.init();
    runApp(App(s, sy));
  } catch (e) {
    runApp(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(body: Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('Bhav could not start.\n\n$e', textAlign: TextAlign.center)))),
    ));
  }
}

class App extends StatelessWidget {
  final Store s;
  final Cloud sy;
  const App(this.s, this.sy, {super.key});
  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF9C1F5B);
    ThemeData theme(Brightness b) => ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: seed, brightness: b),
          appBarTheme: const AppBarTheme(centerTitle: false, scrolledUnderElevation: 0),
        );
    return MaterialApp(
      title: 'Bhav',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      builder: (context, child) => ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: SafeArea(
          top: false,
          child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: child!),
        ),
      ),
      home: Home(s, sy),
    );
  }
}

// ------------------------------------------------------------- helpers ----
Future<List<String>?> ask(BuildContext c, String title, List<String> labels,
    {List<String>? init, int numericFrom = 99, String? prefix, String? note, int maxLines = 1}) {
  final cs = [for (var i = 0; i < labels.length; i++) TextEditingController(text: init?[i] ?? '')];
  return showDialog<List<String>>(
    context: c,
    builder: (d) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (note != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(note, style: Theme.of(d).textTheme.bodySmall)),
          for (var i = 0; i < labels.length; i++)
            TextField(
              controller: cs[i],
              autofocus: i == 0,
              maxLines: maxLines,
              keyboardType: i >= numericFrom
                  ? const TextInputType.numberWithOptions(decimal: true)
                  : (maxLines > 1 ? TextInputType.multiline : TextInputType.text),
              decoration: InputDecoration(labelText: labels[i], prefixText: i >= numericFrom ? prefix : null),
            ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(d, [for (final x in cs) x.text.trim()]), child: const Text('Save')),
      ],
    ),
  );
}

Future<bool> sure(BuildContext c, String msg, {String ok = 'Delete'}) async {
  final r = await showDialog<bool>(
    context: c,
    builder: (d) => AlertDialog(
      content: Text(msg),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(ok)),
      ],
    ),
  );
  return r ?? false;
}

/// Pick a category from the whole tree. Returns its id, '' for "Top level", or null if cancelled.
Future<String?> pickCat(BuildContext c, Store s, {String? exclude, bool allowTop = false}) {
  final skip = exclude == null ? <String>[] : s.sub(exclude);
  return showDialog<String>(
    context: c,
    builder: (d) {
      final rows = <Widget>[];
      void walk(String? parent, int depth) {
        for (final k in s.kids(parent)) {
          final id = k['id'] as String;
          if (skip.contains(id)) continue;
          rows.add(SimpleDialogOption(
            onPressed: () => Navigator.pop(d, id),
            child: Padding(padding: EdgeInsets.only(left: depth * 16.0), child: Text('${k['name']}')),
          ));
          walk(id, depth + 1);
        }
      }

      if (allowTop) rows.add(SimpleDialogOption(onPressed: () => Navigator.pop(d, ''), child: const Text('Top level')));
      walk(null, 0);
      return SimpleDialog(title: const Text('Move to'), children: rows);
    },
  );
}

/// Ask camera or gallery, then hand the chosen photo to [onPicked].
void pickPhoto(BuildContext context, Future<void> Function(XFile) onPicked) {
  Future<void> go(ImageSource src) async {
    final m = ScaffoldMessenger.of(context);
    try {
      final x = await ImagePicker().pickImage(source: src, maxWidth: 1400, imageQuality: 82);
      if (x != null) await onPicked(x);
    } catch (e) {
      m.showSnackBar(SnackBar(content: Text('Could not add the photo: $e')));
    }
  }

  showModalBottomSheet(
    context: context,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(Icons.photo_camera_outlined),
          title: const Text('Take a photo'),
          onTap: () {
            Navigator.pop(c);
            go(ImageSource.camera);
          },
        ),
        ListTile(
          leading: const Icon(Icons.photo_library_outlined),
          title: const Text('Choose from gallery'),
          onTap: () {
            Navigator.pop(c);
            go(ImageSource.gallery);
          },
        ),
      ]),
    ),
  );
}

Future<void> moveDialog(BuildContext c, Store s, Map<String, dynamic> cv, String from, {String? to, int? max}) {
  final have = s.qty(cv, from);
  String dest = to ?? places.keys.firstWhere((k) => k != from);
  final n = TextEditingController(text: '${max ?? have}');
  return showDialog(
    context: c,
    builder: (_) => StatefulBuilder(
      builder: (d, set) => AlertDialog(
        title: Text('Move from ${places[from]}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('${s.clabel(cv)}, $have here'),
          DropdownButton<String>(
            value: dest,
            isExpanded: true,
            items: [for (final e in places.entries) if (e.key != from) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => set(() => dest = v!),
          ),
          TextField(controller: n, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Pieces')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              var k = int.tryParse(n.text) ?? 0;
              if (k > have) k = have;
              if (k > 0) s.move(cv, from, dest, k);
              Navigator.pop(d);
            },
            child: const Text('Move'),
          ),
        ],
      ),
    ),
  );
}

/// A photo, or a coloured tile with the first letter.
Widget tile(Store s, String? file, String initial, double size, BuildContext c) {
  final cs = Theme.of(c).colorScheme;
  return ClipRRect(
    borderRadius: BorderRadius.circular(size > 50 ? 14 : 10),
    child: SizedBox(
      width: size,
      height: size,
      child: file == null
          ? Container(
              color: cs.primaryContainer,
              alignment: Alignment.center,
              child: Text(initial.isEmpty ? '?' : initial[0].toUpperCase(),
                  style: TextStyle(fontSize: size * .4, fontWeight: FontWeight.w700, color: cs.onPrimaryContainer)),
            )
          : Image.file(
              File(s.imgPath(file)),
              fit: BoxFit.cover,
              cacheWidth: (size * 3).toInt(),
              errorBuilder: (_, __, ___) => Container(color: cs.surfaceContainerHighest, child: const Icon(Icons.broken_image_outlined)),
            ),
    ),
  );
}

Widget thumb(Store s, Map<String, dynamic> p, double size, BuildContext c) {
  final imgs = p['images'] as List;
  return tile(s, imgs.isEmpty ? null : imgs.first as String, '${p['name']}', size, c);
}

Widget card(BuildContext c, Widget child, {Color? color, EdgeInsets pad = const EdgeInsets.all(14)}) {
  final cs = Theme.of(c).colorScheme;
  return Card(
    elevation: 0,
    margin: const EdgeInsets.only(bottom: 10),
    color: color ?? cs.surfaceContainerLow,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    child: Padding(padding: pad, child: child),
  );
}

Widget chips(List<Widget> items) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [for (final c in items) Padding(padding: const EdgeInsets.only(right: 8), child: c)]),
    );

Widget placeChips(String place, void Function(String) onPick) => chips([
      for (final e in {'all': 'All places', ...places}.entries)
        ChoiceChip(
          label: Text(e.value),
          selected: place == e.key,
          selectedColor: e.key == 'all' ? null : placeColors[e.key]!.withValues(alpha: .25),
          onSelected: (_) => onPick(e.key),
        ),
    ]);

// ---------------------------------------------------------------- home ----
class Home extends StatefulWidget {
  final Store s;
  final Cloud sy;
  const Home(this.s, this.sy, {super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  String? cur;
  String place = 'all';
  Store get s => widget.s;
  Cloud get sy => widget.sy;

  IconData _cloudIcon() => switch (sy.state) {
        'idle' => Icons.cloud_done_outlined,
        'syncing' => Icons.cloud_sync_outlined,
        'error' || 'conflict' => Icons.cloud_off_outlined,
        _ => Icons.cloud_outlined,
      };

  Future<void> _go(Widget page) async {
    final r = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => page));
    if (r != null) setState(() => cur = r);
  }

  List<String> get _priceLabels => priceTypes.values.map((v) => '$v (optional)').toList();

  Future<void> _addCat() async {
    final r = await ask(context, cur == null ? 'New category' : 'New subcategory', ['Name (add several with commas)', ..._priceLabels],
        numericFrom: 1, prefix: '₹ ', note: 'Prices you fill in are used by everything inside, unless a product has its own.');
    if (r == null) return;
    final names = r[0].split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (names.isEmpty) return;
    final last = await s.addCats(cur, names, parsePrices(r.sublist(1)));
    if (names.length == 1) setState(() => cur = last);
  }

  Future<void> _editCat() async {
    final c = s.cat(cur)!;
    final pr = (c['prices'] as Map?) ?? {};
    final r = await ask(context, 'Edit name and prices', ['Name', ..._priceLabels],
        init: [c['name'] as String, for (final k in priceTypes.keys) pr[k] == null ? '' : money(pr[k] as num)], numericFrom: 1, prefix: '₹ ');
    if (r != null && r[0].isNotEmpty) s.editCat(cur!, r[0], parsePrices(r.sublist(1)));
  }

  Future<void> _moveCat() async {
    final t = await pickCat(context, s, exclude: cur, allowTop: true);
    if (t != null) s.moveCat(cur!, t.isEmpty ? null : t);
  }

  Future<void> _delCat() async {
    if (await sure(context, 'Delete this category with all its subcategories and products?')) {
      final parent = s.cat(cur)!['parent'] as String?;
      s.delCat(cur!);
      setState(() => cur = parent);
    }
  }

  Future<void> _addProduct() async {
    final r = await ask(context, 'New product', ['Name', 'Code (optional)', 'Colors (separate with commas)', ..._priceLabels],
        numericFrom: 3,
        prefix: '₹ ',
        note: 'Write a color code in brackets, like Maroon (C-101), Navy (C-102). Leave colors empty if the product has none. Empty prices use the category prices.');
    if (r == null || (r[0].isEmpty && r[1].isEmpty)) return;
    final id = await s.addProduct(cur!, r[0], r[1], r[2], parsePrices(r.sublist(3)));
    if (mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => ProductPage(s, id, place: place)));
  }

  Widget _card(Map<String, dynamic> p, bool combined) {
    final n = s.pqty(p, place);
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final ur = s.price(p, 'ur'), uw = s.price(p, 'uw');
    final nc = s.colors(p).length;
    final prices = [if (ur != null) 'Retail ₹${money(ur)}', if (uw != null) 'Wholesale ₹${money(uw)}'].join('   ');
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 8),
      color: cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProductPage(s, p['id'] as String, place: place))),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 0, 10),
          child: Row(children: [
            thumb(s, p, 58, context),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.pname(p), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                if (combined) Text(s.path(p['cat'] as String), style: t.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text('$nc color${nc == 1 ? '' : 's'}', style: t.bodySmall),
                if (prices.isNotEmpty) Text(prices, style: t.bodySmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w600)),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text('$n', style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w800, color: place == 'all' ? cs.onSurface : placeColors[place])),
            ),
            PopupMenuButton<String>(
              onSelected: (v) async {
                if (v == 'edit') {
                  final r = await ask(context, 'Edit product', ['Name', 'Code'], init: ['${p['name']}', '${p['code']}']);
                  if (r != null) s.editProduct(p, r[0], r[1]);
                } else if (v == 'move') {
                  final t = await pickCat(context, s);
                  if (t != null && t.isNotEmpty) s.moveProduct(p, t);
                } else if (v == 'del') {
                  if (await sure(context, 'Delete this product and its colors?')) s.delProduct(p);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit')),
                PopupMenuItem(value: 'move', child: Text('Move to another category')),
                PopupMenuItem(value: 'del', child: Text('Delete')),
              ],
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([s, sy]),
      builder: (context, _) {
        if (cur != null && s.cat(cur) == null) cur = null;
        final kids = s.kids(cur);
        final String? host = cur == null ? null : (kids.isNotEmpty ? cur : (s.cat(cur)!['parent'] as String? ?? cur));
        final tabs = s.kids(host);
        final combined = kids.isNotEmpty;
        final ids = cur == null ? <String>[] : s.sub(cur!);
        final shown = cur == null ? <Map<String, dynamic>>[] : s.products.where((p) => ids.contains(p['cat'])).toList();
        final (pcs, cv, rv) = s.roll(cur, place);
        final n = s.alerts().length;
        final t = Theme.of(context).textTheme;
        final cs = Theme.of(context).colorScheme;
        final trail = cur == null ? <String>[] : s.chainOf(cur!);

        return Scaffold(
          appBar: AppBar(
            title: Text('Bhav', style: TextStyle(fontWeight: FontWeight.w800, color: cs.primary, letterSpacing: .5)),
            actions: [
              IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.undo), tooltip: 'Undo', onPressed: s.canUndo ? s.undo : null),
              IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.redo), tooltip: 'Redo', onPressed: s.canRedo ? s.redo : null),
              IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.sell_outlined), tooltip: 'Price list', onPressed: () => _go(PriceListPage(s))),
              IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.receipt_long_outlined), tooltip: 'Sales', onPressed: () => _go(SalesPage(s))),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Notifications',
                icon: Badge(label: Text('$n'), isLabelVisible: n > 0, child: const Icon(Icons.notifications_outlined)),
                onPressed: () => _go(AlertsPage(s)),
              ),
              IconButton(visualDensity: VisualDensity.compact, icon: Icon(_cloudIcon()), tooltip: 'Cloud sync', onPressed: () => _go(SyncPage(sy))),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            icon: const Icon(Icons.point_of_sale),
            label: const Text('Sell'),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SellPage(s, place, null))),
          ),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 96), children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                InkWell(onTap: () => setState(() => cur = null), child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('All stock', style: t.bodyMedium?.copyWith(color: cs.primary)))),
                for (final id in trail) ...[
                  Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Text('/', style: t.bodyMedium)),
                  InkWell(onTap: () => setState(() => cur = id), child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('${s.cat(id)!['name']}', style: t.bodyMedium?.copyWith(color: cs.primary)))),
                ],
              ]),
            ),
            Text(cur == null ? 'All stock' : '${s.cat(cur)!['name']}', style: t.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            card(
              context,
              Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('$pcs', style: t.displaySmall?.copyWith(fontWeight: FontWeight.w800, color: cs.onPrimaryContainer)),
                    Text(place == 'all' ? 'pieces in total' : 'pieces at ${places[place]}', style: t.bodyMedium?.copyWith(color: cs.onPrimaryContainer)),
                  ]),
                ),
                Flexible(child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text('At cost ₹${money(cv)}', style: t.bodyMedium?.copyWith(color: cs.onPrimaryContainer)),
                  Text('At retail ₹${money(rv)}', style: t.bodyMedium?.copyWith(color: cs.onPrimaryContainer, fontWeight: FontWeight.w700)),
                ])),
              ]),
              color: cs.primaryContainer,
              pad: const EdgeInsets.all(18),
            ),
            placeChips(place, (k) => setState(() => place = k)),
            const SizedBox(height: 8),
            if (tabs.isNotEmpty)
              chips([
                if (cur != null)
                  ChoiceChip(
                    label: Text(s.chainOf(host!).length >= 3 ? 'All brands' : 'All'),
                    selected: cur == host,
                    onSelected: (_) => setState(() => cur = host),
                  ),
                for (final k in tabs)
                  ChoiceChip(
                    label: Text('${k['name']} (${s.roll(k['id'] as String, place).$1})'),
                    selected: cur == k['id'],
                    onSelected: (_) => setState(() => cur = k['id'] as String),
                  ),
              ]),
            const SizedBox(height: 4),
            Wrap(spacing: 8, children: [
              OutlinedButton(onPressed: _addCat, child: Text(cur == null ? '+ Category' : '+ Subcategory')),
              if (cur != null) FilledButton.tonal(onPressed: _addProduct, child: const Text('+ Product')),
              if (cur != null) OutlinedButton(onPressed: _editCat, child: const Text('Name and prices')),
              if (cur != null) OutlinedButton(onPressed: _moveCat, child: const Text('Move')),
              if (cur != null) TextButton(onPressed: _delCat, child: const Text('Delete')),
            ]),
            const SizedBox(height: 10),
            if (cur != null && shown.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('No products here yet. Tap + Product.')),
            if (cur == null && s.cats.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Nothing here yet. Tap + Category to start, for example Blouse.')),
            for (final p in shown) _card(p, combined),
          ]),
        );
      },
    );
  }
}

// ------------------------------------------------------ product details ----
class ProductPage extends StatefulWidget {
  final Store s;
  final String id;
  final String place;
  const ProductPage(this.s, this.id, {this.place = 'all', super.key});
  @override
  State<ProductPage> createState() => _ProductState();
}

class _ProductState extends State<ProductPage> {
  int page = 0;
  late String place = widget.place;
  Store get s => widget.s;

  Future<void> _editPrices(Map<String, dynamic> p) async {
    final r = await ask(context, 'Prices for ${s.pname(p)}', priceTypes.values.toList(),
        init: [for (final k in priceTypes.keys) s.ownPrice(p, k) ? money((p['prices'] as Map)[k] as num) : ''],
        numericFrom: 0,
        prefix: '₹ ',
        note: 'Leave a box empty to use the category price.');
    if (r != null) s.setProductPrices(p, parsePrices(r));
  }

  Future<void> _setN(Map<String, dynamic> cv) async {
    final r = await ask(context, 'Pieces at ${places[place]}', ['Pieces'], init: ['${s.qty(cv, place)}'], numericFrom: 0);
    final n = int.tryParse(r?[0] ?? '');
    if (n != null) s.countStock(cv, place, n);
  }

  Widget _priceRow(Map<String, dynamic> p, String k) {
    final v = s.price(p, k);
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(children: [
        Expanded(child: Text(priceTypes[k]!, style: t.bodyLarge)),
        if (v != null && !s.ownPrice(p, k)) Text('from category  ', style: t.bodySmall),
        Text(v == null ? 'Not set' : '₹${money(v)}', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: v == null ? Theme.of(context).colorScheme.outline : null)),
      ]),
    );
  }

  Widget _colorRow(Map<String, dynamic> cv) {
    final n = s.qty(cv, place);
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        tile(s, cv['img'] as String?, '${cv['name']}', 44, context),
        const SizedBox(width: 12),
        Expanded(child: Text(s.vname(cv), style: t.bodyLarge)),
        if (place != 'all') IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.remove_circle_outline), onPressed: n > 0 ? () => s.setStock(cv, place, n - 1) : null),
        InkWell(
          onTap: place == 'all' ? null : () => _setN(cv),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Text('$n', style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: place == 'all' ? cs.onSurface : placeColors[place])),
          ),
        ),
        if (place != 'all') IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.add_circle_outline), onPressed: () => s.setStock(cv, place, n + 1)),
        PopupMenuButton<String>(
          onSelected: (v) async {
            if (v == 'edit') {
              final r = await ask(context, 'Edit color', ['Color', 'Color code'], init: ['${cv['name']}', '${cv['code']}']);
              if (r != null) s.editColor(cv, r[0], r[1]);
            } else if (v == 'photo') {
              pickPhoto(context, (x) => s.setColorImage(cv, x));
            } else if (v == 'nophoto') {
              s.clearColorImage(cv);
            } else if (v == 'sell') {
              Navigator.push(context, MaterialPageRoute(builder: (_) => SellPage(s, place, cv['id'] as String)));
            } else if (v == 'move') {
              moveDialog(context, s, cv, place);
            } else if (v == 'del') {
              if (await sure(context, 'Delete this color?')) s.delColor(cv);
            }
          },
          itemBuilder: (_) => [
            if (place != 'all') const PopupMenuItem(value: 'sell', child: Text('Sell')),
            if (place != 'all') const PopupMenuItem(value: 'move', child: Text('Move')),
            const PopupMenuItem(value: 'edit', child: Text('Edit name and code')),
            PopupMenuItem(value: 'photo', child: Text(cv['img'] == null ? 'Add photo for this color' : 'Change photo')),
            if (cv['img'] != null) const PopupMenuItem(value: 'nophoto', child: Text('Remove photo')),
            const PopupMenuItem(value: 'del', child: Text('Delete color')),
          ],
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final p = s.prod(widget.id);
        if (p == null) return Scaffold(appBar: AppBar(), body: const Center(child: Text('This product was deleted.')));
        final t = Theme.of(context).textTheme;
        final cs = Theme.of(context).colorScheme;
        final imgs = (p['images'] as List).cast<String>();
        final pg = page < imgs.length ? page : 0;
        final cp = s.price(p, 'cp'), ur = s.price(p, 'ur'), uw = s.price(p, 'uw');
        final cols = s.colors(p);
        return Scaffold(
          appBar: AppBar(
            title: Text(s.pname(p)),
            actions: [
              PopupMenuButton<String>(
                onSelected: (v) async {
                  if (v == 'edit') {
                    final r = await ask(context, 'Edit product', ['Name', 'Code'], init: ['${p['name']}', '${p['code']}']);
                    if (r != null) s.editProduct(p, r[0], r[1]);
                  } else if (v == 'move') {
                    final c = await pickCat(context, s);
                    if (c != null && c.isNotEmpty) s.moveProduct(p, c);
                  } else if (v == 'del') {
                    if (await sure(context, 'Delete this product and its colors?')) {
                      s.delProduct(p);
                      if (context.mounted) Navigator.pop(context);
                    }
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'edit', child: Text('Edit name and code')),
                  PopupMenuItem(value: 'move', child: Text('Move to another category')),
                  PopupMenuItem(value: 'del', child: Text('Delete product')),
                ],
              ),
            ],
          ),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: SizedBox(
                height: 280,
                child: imgs.isEmpty
                    ? InkWell(
                        onTap: () => pickPhoto(context, (x) => s.addProductImage(p, x)),
                        child: Container(
                          color: cs.primaryContainer,
                          alignment: Alignment.center,
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.add_a_photo_outlined, size: 44, color: cs.onPrimaryContainer),
                            const SizedBox(height: 8),
                            Text('Add a photo of this product', style: t.titleMedium?.copyWith(color: cs.onPrimaryContainer)),
                          ]),
                        ),
                      )
                    : Stack(children: [
                        PageView.builder(
                          itemCount: imgs.length,
                          onPageChanged: (i) => setState(() => page = i),
                          itemBuilder: (_, i) => Image.file(
                            File(s.imgPath(imgs[i])),
                            fit: BoxFit.cover,
                            width: double.infinity,
                            errorBuilder: (_, __, ___) => Container(color: cs.surfaceContainerHighest, child: const Icon(Icons.broken_image_outlined, size: 40)),
                          ),
                        ),
                        Positioned(
                          right: 8,
                          top: 8,
                          child: Row(children: [
                            IconButton.filledTonal(icon: const Icon(Icons.add_a_photo_outlined), tooltip: 'Add photo', onPressed: () => pickPhoto(context, (x) => s.addProductImage(p, x))),
                            IconButton.filledTonal(
                              icon: const Icon(Icons.delete_outline),
                              tooltip: 'Delete this photo',
                              onPressed: () async {
                                if (await sure(context, 'Delete this photo?')) {
                                  s.removeProductImage(p, imgs[pg]);
                                  setState(() => page = 0);
                                }
                              },
                            ),
                          ]),
                        ),
                        if (imgs.length > 1)
                          Positioned(
                            bottom: 10,
                            left: 0,
                            right: 0,
                            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                              for (var i = 0; i < imgs.length; i++)
                                Container(
                                  width: 8,
                                  height: 8,
                                  margin: const EdgeInsets.symmetric(horizontal: 3),
                                  decoration: BoxDecoration(shape: BoxShape.circle, color: i == pg ? Colors.white : Colors.white54),
                                ),
                            ]),
                          ),
                      ]),
              ),
            ),
            const SizedBox(height: 12),
            Text(s.pname(p), style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
            Text(s.path(p['cat'] as String), style: t.bodyMedium),
            const SizedBox(height: 12),
            card(
              context,
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text('Prices', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                  TextButton.icon(onPressed: () => _editPrices(p), icon: const Icon(Icons.edit_outlined, size: 18), label: const Text('Edit')),
                ]),
                for (final k in priceTypes.keys) _priceRow(p, k),
                if (cp != null && (ur != null || uw != null)) ...[
                  const Divider(),
                  if (ur != null) Text('Retail profit ₹${money(ur - cp)} per piece (${cp == 0 ? '-' : ((ur - cp) / cp * 100).toStringAsFixed(0)}% on cost)', style: t.bodySmall),
                  if (uw != null) Text('Wholesale profit ₹${money(uw - cp)} per piece (${cp == 0 ? '-' : ((uw - cp) / cp * 100).toStringAsFixed(0)}% on cost)', style: t.bodySmall),
                ],
              ]),
            ),
            card(
              context,
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text('Colors and stock', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                  Text('${s.pqty(p, place)} ${place == 'all' ? 'in total' : 'at ${places[place]}'}', style: t.bodyMedium),
                ]),
                const SizedBox(height: 6),
                placeChips(place, (k) => setState(() => place = k)),
                const SizedBox(height: 4),
                if (cols.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('No colors yet.')),
                for (final cv in cols) _colorRow(cv),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.add),
                    label: const Text('Add colors'),
                    onPressed: () async {
                      final r = await ask(context, 'Add colors', ['Colors (separate with commas)'], note: 'Write a color code in brackets, like Maroon (C-101), Navy (C-102).');
                      if (r != null && r[0].isNotEmpty) s.addColors(p, r[0]);
                    },
                  ),
                ),
              ]),
            ),
          ]),
        );
      },
    );
  }
}

// ----------------------------------------------------------- price list ----
class PriceListPage extends StatefulWidget {
  final Store s;
  const PriceListPage(this.s, {super.key});
  @override
  State<PriceListPage> createState() => _PriceListState();
}

class _PriceListState extends State<PriceListPage> {
  String q = '';
  bool staff = false;
  Store get s => widget.s;
  String _p(Map<String, dynamic> p, String k) {
    final v = s.price(p, k);
    return v == null ? '-' : '₹${money(v)}';
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Price list'),
        actions: [
          IconButton(
            icon: Icon(staff ? Icons.visibility_off_outlined : Icons.visibility_outlined),
            tooltip: staff ? 'Hide cost and minimum prices' : 'Show cost and minimum prices',
            onPressed: () => setState(() => staff = !staff),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: s,
        builder: (context, _) {
          final k = q.toLowerCase();
          final list = s.products.where((p) => s.plabel(p).toLowerCase().contains(k) || s.colors(p).any((c) => s.vname(c).toLowerCase().contains(k))).toList()
            ..sort((a, b) => s.plabel(a).compareTo(s.plabel(b)));
          return Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: TextField(
                onChanged: (v) => setState(() => q = v),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Search products, colors, brands',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                ),
              ),
            ),
            Expanded(
              child: list.isEmpty
                  ? const Center(child: Text('Nothing to show yet.'))
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 24),
                      itemCount: list.length,
                      itemBuilder: (c, i) {
                        final p = list[i];
                        return ListTile(
                          leading: thumb(s, p, 50, context),
                          title: Text(s.pname(p), style: t.titleMedium),
                          subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(s.path(p['cat'] as String), maxLines: 1, overflow: TextOverflow.ellipsis),
                            if (staff) Text('Cost ${_p(p, 'cp')}, min retail ${_p(p, 'mr')}, min wholesale ${_p(p, 'mw')}', style: t.bodySmall),
                          ]),
                          trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                            Text('Retail ${_p(p, 'ur')}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                            Text('Wholesale ${_p(p, 'uw')}', style: t.bodySmall),
                          ]),
                          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProductPage(s, p['id'] as String))),
                        );
                      },
                    ),
            ),
          ]);
        },
      ),
    );
  }
}

// ---------------------------------------------------------------- sell ----
class _Line {
  String? pid, cid;
  final q = TextEditingController(text: '1');
  final r = TextEditingController();
}

class SellPage extends StatefulWidget {
  final Store s;
  final String place;
  final String? cid; // preselected color
  const SellPage(this.s, this.place, this.cid, {super.key});
  @override
  State<SellPage> createState() => _SellState();
}

class _SellState extends State<SellPage> {
  Store get s => widget.s;
  late String from = widget.place == 'all' ? 'sd' : widget.place;
  final List<_Line> lines = [_Line()];
  String mode = 'ur'; // ur = retail, uw = wholesale
  String err = '';

  @override
  void initState() {
    super.initState();
    final cv = widget.cid == null ? null : s.col(widget.cid!);
    if (cv != null) {
      lines.first
        ..pid = cv['pid'] as String
        ..cid = cv['id'] as String;
      _auto(lines.first);
    }
  }

  void _auto(_Line l) {
    final p = l.pid == null ? null : s.prod(l.pid!);
    final rt = p == null ? null : s.price(p, mode);
    if (rt != null && l.r.text.isEmpty) l.r.text = money(rt);
  }

  String? _warn(_Line l) {
    final p = l.pid == null ? null : s.prod(l.pid!);
    final mn = p == null ? null : s.price(p, mode == 'ur' ? 'mr' : 'mw');
    final r = amount(l.r.text);
    if (mn != null && r != null && r < mn) return 'Below the minimum price of ₹${money(mn)}';
    return null;
  }

  void _save() {
    final need = <String, int>{};
    final ls = <Map<String, dynamic>>[];
    for (final l in lines) {
      if (l.pid == null) continue;
      if (l.cid == null) {
        setState(() => err = 'Choose the color for every product.');
        return;
      }
      final n = int.tryParse(l.q.text) ?? 0;
      if (n <= 0) {
        setState(() => err = 'Enter the pieces for every item.');
        return;
      }
      final rate = amount(l.r.text);
      if (rate == null || rate == 0) {
        setState(() => err = 'Enter the price for every item.');
        return;
      }
      need[l.cid!] = (need[l.cid!] ?? 0) + n;
      ls.add({'item': l.cid, 'qty': n, 'rate': rate});
    }
    if (ls.isEmpty) {
      setState(() => err = 'Choose at least one item.');
      return;
    }
    for (final e in need.entries) {
      final cv = s.col(e.key)!;
      if (e.value > s.qty(cv, from)) {
        setState(() => err = '${s.clabel(cv)}: only ${s.qty(cv, from)} at ${places[from]}, but you entered ${e.value}.');
        return;
      }
    }
    final m = ScaffoldMessenger.of(context);
    s.sell(from, mode == 'ur' ? 'retail' : 'wholesale', ls);
    Navigator.pop(context);
    m.showSnackBar(SnackBar(content: Text('Sale saved: ${ls.length} item${ls.length > 1 ? 's' : ''} sold from ${places[from]}.')));
  }

  Widget _lineCard(_Line l, List<Map<String, dynamic>> all) {
    final w = _warn(l);
    final p = l.pid == null ? null : s.prod(l.pid!);
    return card(
      context,
      Column(children: [
        DropdownButtonFormField<String>(
          key: ValueKey('p${l.pid}'),
          initialValue: l.pid,
          isExpanded: true,
          hint: const Text('Choose product'),
          items: [for (final x in all) DropdownMenuItem(value: x['id'] as String, child: Text('${s.plabel(x)} (${s.pqty(x, from)})', overflow: TextOverflow.ellipsis))],
          onChanged: (v) => setState(() {
            l.pid = v;
            final cs = s.colors(s.prod(v!)!);
            l.cid = cs.length == 1 ? cs.first['id'] as String : null;
            l.r.clear();
            _auto(l);
          }),
        ),
        if (p != null)
          KeyedSubtree(
            key: ValueKey('c${l.pid}'),
            child: DropdownButtonFormField<String>(
              key: ValueKey('cc${l.cid}'),
              initialValue: l.cid,
              isExpanded: true,
              hint: const Text('Choose color'),
              items: [for (final c in s.colors(p)) DropdownMenuItem(value: c['id'] as String, child: Text('${s.vname(c)} (${s.qty(c, from)})'))],
              onChanged: (v) => setState(() => l.cid = v),
            ),
          ),
        Row(children: [
          Expanded(child: TextField(controller: l.q, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Pieces'), onChanged: (_) => setState(() {}))),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: l.r,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Price each', prefixText: '₹ '),
              onChanged: (_) => setState(() {}),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => setState(() {
              lines.remove(l);
              if (lines.isEmpty) lines.add(_Line());
            }),
          ),
        ]),
        if (w != null) Align(alignment: Alignment.centerLeft, child: Text(w, style: TextStyle(color: Theme.of(context).colorScheme.error))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = [...s.products]..sort((a, b) => s.plabel(a).compareTo(s.plabel(b)));
    for (final l in lines) {
      if (l.pid != null && s.prod(l.pid!) == null) {
        l.pid = null;
        l.cid = null;
      } else if (l.cid != null && s.col(l.cid!) == null) {
        l.cid = null;
      }
    }
    double total = 0;
    int pcs = 0;
    for (final l in lines) {
      final n = int.tryParse(l.q.text) ?? 0;
      pcs += n;
      total += n * (amount(l.r.text) ?? 0);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Sell')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        SegmentedButton<String>(
          segments: const [ButtonSegment(value: 'ur', label: Text('Retail')), ButtonSegment(value: 'uw', label: Text('Wholesale'))],
          selected: {mode},
          onSelectionChanged: (v) => setState(() {
            mode = v.first;
            for (final l in lines) {
              l.r.clear();
              _auto(l);
            }
          }),
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          initialValue: from,
          decoration: const InputDecoration(labelText: 'Sold from'),
          items: [for (final e in places.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (v) => setState(() => from = v!),
        ),
        const SizedBox(height: 4),
        Text('Numbers in brackets are pieces at that place. Prices fill in from the usual ${mode == 'ur' ? 'retail' : 'wholesale'} price.', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        for (final l in lines) KeyedSubtree(key: ObjectKey(l), child: _lineCard(l, all)),
        Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: () => setState(() => lines.add(_Line())), child: const Text('+ Add item'))),
        Text('Total ₹${money(total)} for $pcs pieces', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
        if (err.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(err, style: TextStyle(color: Theme.of(context).colorScheme.error))),
        const SizedBox(height: 12),
        FilledButton(onPressed: _save, child: const Padding(padding: EdgeInsets.all(10), child: Text('Save sale'))),
      ]),
    );
  }
}

// --------------------------------------------------------- notifications ----
const _groups = [
  ('check', 'Check the count'),
  ('out', 'Finished, restock now'),
  ('low', 'Running low'),
  ('fast', 'Selling fast'),
  ('buy', 'Buy more'),
  ('price', 'Set a price'),
];

class AlertsPage extends StatefulWidget {
  final Store s;
  const AlertsPage(this.s, {super.key});
  @override
  State<AlertsPage> createState() => _AlertsState();
}

class _AlertsState extends State<AlertsPage> {
  Store get s => widget.s;
  late final lowC = TextEditingController(text: '${s.low}');

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Notifications')),
      body: ListenableBuilder(
        listenable: s,
        builder: (context, _) {
          final al = s.alerts();
          return ListView(padding: const EdgeInsets.all(16), children: [
            Row(children: [
              const Text('Running low at or below '),
              SizedBox(width: 64, child: TextField(controller: lowC, keyboardType: TextInputType.number, onChanged: (v) => s.setLow(int.tryParse(v) ?? 0))),
              const Text(' pieces'),
            ]),
            if (al.isEmpty)
              const Padding(padding: EdgeInsets.only(top: 24), child: Text('No notifications. When a color finishes at a place, it shows up here with where to get it from.')),
            for (final g in _groups)
              if (al.any((a) => a.kind == g.$1)) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 18, bottom: 4),
                  child: Text('${g.$2} (${al.where((a) => a.kind == g.$1).length})', style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w700)),
                ),
                for (final a in al.where((a) => a.kind == g.$1))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(a.text),
                    onTap: a.cat == null ? null : () => Navigator.pop(context, a.cat),
                    trailing: a.from == null
                        ? null
                        : FilledButton.tonal(
                            onPressed: () => moveDialog(context, s, s.col(a.item!)!, a.from!, to: a.to, max: a.max),
                            child: const Text('Move'),
                          ),
                  ),
              ],
          ]);
        },
      ),
    );
  }
}

// ----------------------------------------------------------------- sales ----
class SalesPage extends StatelessWidget {
  final Store s;
  const SalesPage(this.s, {super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Sales')),
      body: ListenableBuilder(
        listenable: s,
        builder: (context, _) {
          final now = DateTime.now();
          final d0 = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
          final wk = now.millisecondsSinceEpoch - 604800000;
          int pcs(Iterable<Map<String, dynamic>> a) => a.fold(0, (x, e) => x + (e['qty'] as int));
          double amt(Iterable<Map<String, dynamic>> a) => a.fold(0.0, (x, e) => x + (e['qty'] as int) * ((e['rate'] as num).toDouble()));
          double profit(Iterable<Map<String, dynamic>> a) => a.fold(0.0, (x, e) {
                final cv = s.col(e['item'] as String);
                final cp = (e['cost'] as double?) ?? (cv == null ? null : s.price(s.pOf(cv), 'cp'));
                return cp == null || (e['rate'] as num) <= 0 ? x : x + (e['qty'] as int) * ((e['rate'] as num).toDouble() - cp);
              });
          final today = s.sales.where((e) => (e['t'] as int) >= d0);
          final week = s.sales.where((e) => (e['t'] as int) >= wk);
          final list = s.sales.reversed.take(40).toList();
          final t = Theme.of(context).textTheme;
          final cs = Theme.of(context).colorScheme;
          Widget stat(String title, Iterable<Map<String, dynamic>> a) => Expanded(
                child: card(
                  context,
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: t.bodyMedium?.copyWith(color: cs.onPrimaryContainer)),
                    Text('₹${money(amt(a))}', style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w800, color: cs.onPrimaryContainer)),
                    Text('${pcs(a)} pieces', style: t.bodyMedium?.copyWith(color: cs.onPrimaryContainer)),
                    Text('Profit ₹${money(profit(a))}', style: t.bodySmall?.copyWith(color: cs.onPrimaryContainer)),
                  ]),
                  color: cs.primaryContainer,
                ),
              );
          return ListView(padding: const EdgeInsets.all(16), children: [
            Row(children: [stat('Today', today), const SizedBox(width: 8), stat('Last 7 days', week)]),
            Text('Profit counts only products that have a cost price.', style: t.bodySmall),
            if (list.isEmpty) const Padding(padding: EdgeInsets.only(top: 24), child: Text('No sales yet. Tap Sell on the home screen.')),
            for (final e in list)
              Builder(builder: (_) {
                final cv = s.col(e['item'] as String);
                final r = (e['rate'] as num).toDouble();
                final when = DateTime.fromMillisecondsSinceEpoch(e['t'] as int);
                final kind = e['mode'] == 'wholesale' ? ', wholesale' : '';
                final price = r > 0 ? ' at ₹${money(r)}' : '';
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${cv == null ? 'Deleted item' : s.clabel(cv)}: ${e['qty']} sold from ${places[e['place']]}$price$kind'),
                  subtitle: Text('${when.day}/${when.month}/${when.year}'),
                  trailing: TextButton(onPressed: () => s.undoSale(e['id'] as String), child: const Text('Undo')),
                );
              }),
          ]);
        },
      ),
    );
  }
}

// ------------------------------------------------------------ cloud sync ----
class SyncPage extends StatefulWidget {
  final Cloud sy;
  const SyncPage(this.sy, {super.key});
  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  final em = TextEditingController();
  final pw = TextEditingController();
  bool busy = false;
  String err = '';
  Cloud get sy => widget.sy;

  String _when(DateTime? t) => t == null ? 'not yet' : '${t.day}/${t.month} ${t.hour}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _signIn() async {
    setState(() {
      busy = true;
      err = '';
    });
    try {
      await sy.signIn(em.text.trim(), pw.text);
      pw.clear();
    } catch (e) {
      err = '$e';
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Cloud sync')),
      body: ListenableBuilder(
        listenable: sy,
        builder: (context, _) {
          return ListView(padding: const EdgeInsets.all(16), children: [
            if (!sy.enabled)
              card(context, const Text('Cloud sync is not set up yet. Open lib/config.dart, paste your Supabase URL, anon key and PowerSync URL, then build the app again. The steps are in SETUP_POWERSYNC.md.'))
            else if (!sy.signedIn) ...[
              Text('Sign in to keep your stock in the cloud and share it between phones. Your data stays on this phone and works without internet.', style: t.bodyMedium),
              const SizedBox(height: 12),
              TextField(controller: em, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Email')),
              TextField(controller: pw, obscureText: true, decoration: const InputDecoration(labelText: 'Password')),
              if (err.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(err, style: TextStyle(color: cs.error))),
              const SizedBox(height: 12),
              FilledButton(onPressed: busy ? null : _signIn, child: Padding(padding: const EdgeInsets.all(10), child: Text(busy ? 'Signing in...' : 'Sign in'))),
            ] else ...[
              card(
                context,
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(sy.email ?? '', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  Text(sy.message.isEmpty ? sy.state : sy.message, style: t.bodyMedium?.copyWith(color: sy.state == 'error' ? cs.error : null)),
                  Text('Last synced: ${_when(sy.last)}', style: t.bodySmall),
                ]),
              ),
              if (sy.rejected.isNotEmpty)
                card(
                  context,
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${sy.rejected.length} change(s) were refused by the cloud and saved aside.', style: TextStyle(color: cs.error)),
                    Text(sy.rejected.last, maxLines: 4, overflow: TextOverflow.ellipsis, style: t.bodySmall),
                    TextButton(onPressed: sy.retryRejected, child: const Text('Try again')),
                  ]),
                ),
              Wrap(spacing: 8, children: [
                FilledButton(onPressed: sy.connect, child: const Text('Reconnect')),
                TextButton(onPressed: sy.signOut, child: const Text('Sign out')),
              ]),
              const SizedBox(height: 12),
              Text('Changes are saved on this phone first and sent to the cloud whenever there is internet. Several phones can change stock at the same time and the counts add up.', style: t.bodySmall),
            ],
          ]);
        },
      ),
    );
  }
}
