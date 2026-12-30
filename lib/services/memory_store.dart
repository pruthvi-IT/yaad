import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

abstract class MemoryRepository {
  Future<List<String>> facts();
  Future<void> add(String fact);
  Future<void> forget(String fact);
  Future<void> forgetAll();
}

class SqliteMemoryRepository implements MemoryRepository {
  Database? _db;

  Future<Database> _open() async {
    if (_db != null) return _db!;
    final dbPath = p.join(await getDatabasesPath(), 'memory.db');
    _db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE memory_facts (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            fact TEXT NOT NULL UNIQUE
          )
        ''');
      },
    );
    return _db!;
  }

  @override
  Future<List<String>> facts() async {
    final db = await _open();
    final rows = await db.query('memory_facts', orderBy: 'id ASC');
    return rows.map((r) => r['fact'] as String).toList();
  }

  @override
  Future<void> add(String fact) async {
    final clean = fact.trim();
    if (clean.isEmpty) return;
    final db = await _open();
    await db.transaction((txn) async {
      await txn.delete('memory_facts', where: 'fact = ?', whereArgs: [clean]);
      await txn.insert('memory_facts', {'fact': clean});
      final all = await txn.query('memory_facts', orderBy: 'id ASC');
      if (all.length > 20) {
        final excess = all.length - 20;
        final idsToDelete =
            all.take(excess).map((r) => r['id'] as int).toList();
        await txn.delete(
          'memory_facts',
          where: 'id IN (${List.filled(idsToDelete.length, '?').join(',')})',
          whereArgs: idsToDelete,
        );
      }
    });
  }

  @override
  Future<void> forget(String fact) async {
    final db = await _open();
    await db.delete('memory_facts', where: 'fact = ?', whereArgs: [fact]);
  }

  @override
  Future<void> forgetAll() async {
    final db = await _open();
    await db.delete('memory_facts');
  }
}

class InMemoryMemoryRepository implements MemoryRepository {
  final List<String> _facts = [];

  @override
  Future<List<String>> facts() async => List.unmodifiable(_facts);

  @override
  Future<void> add(String fact) async {
    final clean = fact.trim();
    if (clean.isEmpty) return;
    _facts.remove(clean);
    _facts.add(clean);
    if (_facts.length > 20) {
      _facts.removeRange(0, _facts.length - 20);
    }
  }

  @override
  Future<void> forget(String fact) async {
    _facts.remove(fact);
  }

  @override
  Future<void> forgetAll() async {
    _facts.clear();
  }
}
