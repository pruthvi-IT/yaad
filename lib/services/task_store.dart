import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

class TaskRecord {
  const TaskRecord({
    this.id,
    required this.title,
    this.due,
    this.done = false,
  });

  final int? id;
  final String title;
  final String? due;
  final bool done;

  bool isOverdue(DateTime now) {
    if (done || due == null || due!.isEmpty) return false;
    final parsed = DateTime.tryParse(due!);
    if (parsed == null) return false;
    final today = DateTime(now.year, now.month, now.day);
    return parsed.isBefore(today);
  }

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'title': title,
        'due': due,
        'done': done ? 1 : 0,
      };

  static TaskRecord fromMap(Map<String, Object?> map) => TaskRecord(
        id: map['id'] as int?,
        title: (map['title'] as String?) ?? '',
        due: map['due'] as String?,
        done: (map['done'] as int? ?? 0) == 1,
      );
}

abstract class TasksRepository {
  /// Returns -1 if a task with this title already exists (idempotent).
  Future<int> insert(TaskRecord task);
  Future<List<TaskRecord>> listAll();
  Future<void> toggleDone(int id, bool done);
}

class SqliteTasksRepository implements TasksRepository {
  Database? _db;

  Future<Database> _open() async {
    if (_db != null) return _db!;
    final dbPath = p.join(await getDatabasesPath(), 'tasks.db');
    _db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE tasks (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL UNIQUE,
            due TEXT,
            done INTEGER NOT NULL DEFAULT 0
          )
        ''');
      },
    );
    return _db!;
  }

  @override
  Future<int> insert(TaskRecord task) async {
    final db = await _open();
    final rowId = await db.insert(
      'tasks',
      task.toMap(),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    return rowId == 0 ? -1 : rowId;
  }

  @override
  Future<List<TaskRecord>> listAll() async {
    final db = await _open();
    final rows = await db.query(
      'tasks',
      orderBy: 'due IS NULL, due ASC, id DESC',
    );
    return rows.map(TaskRecord.fromMap).toList();
  }

  @override
  Future<void> toggleDone(int id, bool done) async {
    final db = await _open();
    await db.update(
      'tasks',
      {'done': done ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }
}

class InMemoryTasksRepository implements TasksRepository {
  final List<TaskRecord> _tasks = [];
  int _nextId = 1;

  @override
  Future<int> insert(TaskRecord task) async {
    final exists = _tasks.any(
      (t) => t.title.toLowerCase() == task.title.toLowerCase(),
    );
    if (exists) return -1;
    final id = _nextId++;
    _tasks.add(
      TaskRecord(id: id, title: task.title, due: task.due, done: task.done),
    );
    return id;
  }

  @override
  Future<List<TaskRecord>> listAll() async {
    final copy = List<TaskRecord>.from(_tasks);
    copy.sort((a, b) {
      if (a.due == null && b.due == null) return 0;
      if (a.due == null) return 1;
      if (b.due == null) return -1;
      return a.due!.compareTo(b.due!);
    });
    return copy;
  }

  @override
  Future<void> toggleDone(int id, bool done) async {
    final idx = _tasks.indexWhere((t) => t.id == id);
    if (idx < 0) return;
    final old = _tasks[idx];
    _tasks[idx] = TaskRecord(
      id: old.id,
      title: old.title,
      due: old.due,
      done: done,
    );
  }
}
