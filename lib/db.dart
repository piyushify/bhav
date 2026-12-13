import 'package:drift/drift.dart';
import 'package:drift_sqlite_async/drift_sqlite_async.dart';
import 'package:powersync/powersync.dart' as ps;

part 'db.g.dart';

/// The tables PowerSync keeps in step with Supabase. Every table also gets an `id` column automatically.
/// ts = when the row was created (milliseconds), used to keep lists in the order they were made.
final psSchema = ps.Schema([
  ps.Table('categories', [
    ps.Column.text('name'),
    ps.Column.text('parent_id'),
    ps.Column.real('p_cp'),
    ps.Column.real('p_mr'),
    ps.Column.real('p_mw'),
    ps.Column.real('p_ur'),
    ps.Column.real('p_uw'),
    ps.Column.integer('ts'),
  ]),
  ps.Table('products', [
    ps.Column.text('category_id'),
    ps.Column.text('name'),
    ps.Column.text('code'),
    ps.Column.real('p_cp'),
    ps.Column.real('p_mr'),
    ps.Column.real('p_mw'),
    ps.Column.real('p_ur'),
    ps.Column.real('p_uw'),
    ps.Column.integer('ts'),
  ]),
  ps.Table('product_images', [ps.Column.text('product_id'), ps.Column.text('file'), ps.Column.integer('ts')]),
  ps.Table('colors', [ps.Column.text('product_id'), ps.Column.text('name'), ps.Column.text('code'), ps.Column.text('photo'), ps.Column.integer('ts')]),
  // Stock is never overwritten: every change is one row (+10, -2 ...) and the count is the sum.
  ps.Table('stock_moves', [ps.Column.text('color_id'), ps.Column.text('place'), ps.Column.integer('delta'), ps.Column.text('ref'), ps.Column.integer('ts')]),
  ps.Table('sales', [ps.Column.text('color_id'), ps.Column.text('place'), ps.Column.integer('qty'), ps.Column.real('rate'), ps.Column.text('mode'), ps.Column.real('cost'), ps.Column.integer('ts')]),
]);

// Drift reads the same tables. PowerSync owns them, so Drift never creates or migrates anything.
@DataClassName('CatRow')
class Categories extends Table {
  @override
  String get tableName => 'categories';
  @override
  bool get withoutRowId => true;
  @override
  Set<Column> get primaryKey => {id};
  TextColumn get id => text()();
  TextColumn get name => text().nullable()();
  TextColumn get parentId => text().named('parent_id').nullable()();
  RealColumn get pCp => real().named('p_cp').nullable()();
  RealColumn get pMr => real().named('p_mr').nullable()();
  RealColumn get pMw => real().named('p_mw').nullable()();
  RealColumn get pUr => real().named('p_ur').nullable()();
  RealColumn get pUw => real().named('p_uw').nullable()();
  IntColumn get ts => integer().nullable()();
}

@DataClassName('ProdRow')
class Products extends Table {
  @override
  String get tableName => 'products';
  @override
  bool get withoutRowId => true;
  @override
  Set<Column> get primaryKey => {id};
  TextColumn get id => text()();
  TextColumn get categoryId => text().named('category_id').nullable()();
  TextColumn get name => text().nullable()();
  TextColumn get code => text().nullable()();
  RealColumn get pCp => real().named('p_cp').nullable()();
  RealColumn get pMr => real().named('p_mr').nullable()();
  RealColumn get pMw => real().named('p_mw').nullable()();
  RealColumn get pUr => real().named('p_ur').nullable()();
  RealColumn get pUw => real().named('p_uw').nullable()();
  IntColumn get ts => integer().nullable()();
}

@DataClassName('ImgRow')
class ProductImages extends Table {
  @override
  String get tableName => 'product_images';
  @override
  bool get withoutRowId => true;
  @override
  Set<Column> get primaryKey => {id};
  TextColumn get id => text()();
  TextColumn get productId => text().named('product_id').nullable()();
  TextColumn get file => text().nullable()();
  IntColumn get ts => integer().nullable()();
}

@DataClassName('ColRow')
class ProductColors extends Table {
  @override
  String get tableName => 'colors';
  @override
  bool get withoutRowId => true;
  @override
  Set<Column> get primaryKey => {id};
  TextColumn get id => text()();
  TextColumn get productId => text().named('product_id').nullable()();
  TextColumn get name => text().nullable()();
  TextColumn get code => text().nullable()();
  TextColumn get photo => text().nullable()();
  IntColumn get ts => integer().nullable()();
}

@DataClassName('MoveRow')
class StockMoves extends Table {
  @override
  String get tableName => 'stock_moves';
  @override
  bool get withoutRowId => true;
  @override
  Set<Column> get primaryKey => {id};
  TextColumn get id => text()();
  TextColumn get colorId => text().named('color_id').nullable()();
  TextColumn get place => text().nullable()();
  IntColumn get delta => integer().nullable()();
  TextColumn get ref => text().nullable()();
  IntColumn get ts => integer().nullable()();
}

@DataClassName('SaleRow')
class Sales extends Table {
  @override
  String get tableName => 'sales';
  @override
  bool get withoutRowId => true;
  @override
  Set<Column> get primaryKey => {id};
  TextColumn get id => text()();
  TextColumn get colorId => text().named('color_id').nullable()();
  TextColumn get place => text().nullable()();
  IntColumn get qty => integer().nullable()();
  RealColumn get rate => real().nullable()();
  TextColumn get mode => text().nullable()();
  RealColumn get cost => real().nullable()();
  IntColumn get ts => integer().nullable()();
}

@DriftDatabase(tables: [Categories, Products, ProductImages, ProductColors, StockMoves, Sales])
class AppDb extends _$AppDb {
  AppDb(ps.PowerSyncDatabase db) : super(SqliteAsyncDriftConnection(db));
  @override
  int get schemaVersion => 1;
  @override
  MigrationStrategy get migration => MigrationStrategy(onCreate: (m) async {}, onUpgrade: (m, a, b) async {});
}
