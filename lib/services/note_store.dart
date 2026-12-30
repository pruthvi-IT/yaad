import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

class NoteRecord {
  const NoteRecord({
    this.id,
    required this.title,
    required this.text,
    this.todos = '',
    required this.createdAt,
  });

  final int? id;
  final String title;
  final String text;
  final String todos;
  final String createdAt;

  NoteRecord copyWith({
    int? id,
    String? title,
    String? text,
    String? todos,
    String? createdAt,
  }) {
    return NoteRecord(
      id: id ?? this.id,
      title: title ?? this.title,
      text: text ?? this.text,
      todos: todos ?? this.todos,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'title': title,
        'text': text,
        'todos': todos,
        'created_at': createdAt,
      };

  static NoteRecord fromMap(Map<String, Object?> map) => NoteRecord(
        id: map['id'] as int?,
        title: (map['title'] as String?) ?? '',
        text: (map['text'] as String?) ?? '',
        todos: (map['todos'] as String?) ?? '',
        createdAt: (map['created_at'] as String?) ?? '',
      );
}

class ChunkRecord {
  const ChunkRecord({
    this.id,
    required this.noteId,
    required this.text,
    required this.vectorBytes,
    required this.modelId,
  });

  final int? id;
  final int noteId;
  final String text;
  final Uint8List vectorBytes;
  final String modelId;

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'note_id': noteId,
        'text': text,
        'vector': vectorBytes,
        'model_id': modelId,
      };

  static ChunkRecord fromMap(Map<String, Object?> map) => ChunkRecord(
        id: map['id'] as int?,
        noteId: map['note_id'] as int,
        text: (map['text'] as String?) ?? '',
        vectorBytes: (map['vector'] as Uint8List?) ?? Uint8List(0),
        modelId: (map['model_id'] as String?) ?? '',
      );
}

/// Converts a list of doubles into compact little-endian float32 bytes (4 bytes each).
Uint8List floatListToBytes(List<double> values) {
  final byteData = ByteData(values.length * 4);
  for (var i = 0; i < values.length; i++) {
    byteData.setFloat32(i * 4, values[i], Endian.little);
  }
  return byteData.buffer.asUint8List();
}

/// Converts little-endian float32 bytes back into a list of doubles.
List<double> bytesToFloatList(Uint8List bytes) {
  final count = bytes.lengthInBytes ~/ 4;
  final byteData = ByteData.sublistView(bytes);
  return List<double>.generate(
    count,
    (i) => byteData.getFloat32(i * 4, Endian.little),
  );
}

/// Splits [text] into overlapping chunks along natural boundaries.
List<String> chunkText(
  String text, {
  int maxChars = 600,
  int overlap = 100,
}) {
  final clean = text.trim();
  if (clean.isEmpty) return const [];

  final chunks = <String>[];
  var start = 0;

  while (start < clean.length) {
    var end = math.min(start + maxChars, clean.length);
    if (end < clean.length) {
      final window = clean.substring(start, end);
      int? cut;
      for (final sep in const ['\n\n', '\n', '. ', ' ']) {
        final idx = window.lastIndexOf(sep);
        if (idx > maxChars ~/ 2) {
          cut = idx;
          break;
        }
      }
      if (cut != null) {
        end = start + cut + 1;
      }
    }

    final piece = clean.substring(start, end).trim();
    if (piece.isNotEmpty) {
      chunks.add(piece);
    }

    if (end == clean.length) break;

    final overlapStart = math.max(0, end - overlap);
    final back = clean.indexOf(' ', overlapStart);
    start = (back >= 0 && back < end - 1) ? back + 1 : end;
  }

  return chunks;
}

abstract class NotesRepository {
  Future<List<NoteRecord>> list();
  Future<NoteRecord?> byId(int id);
  Future<int> insert(NoteRecord note);
  Future<void> ensureSeeded();
}

abstract class ChunksRepository {
  Future<List<ChunkRecord>> all();
  Future<Set<int>> indexedNoteIds();
  Future<void> replaceForNote(int noteId, List<ChunkRecord> chunks);
  Future<void> deleteOtherModels(String modelId);
  Future<void> clearAll();
}

class SqliteNotesRepository implements NotesRepository {
  Database? _db;

  Future<Database> _open() async {
    if (_db != null) return _db!;
    final dbPath = p.join(await getDatabasesPath(), 'notes.db');
    _db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE notes (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL,
            text TEXT NOT NULL,
            todos TEXT NOT NULL,
            created_at TEXT NOT NULL
          )
        ''');
      },
    );
    return _db!;
  }

  @override
  Future<void> ensureSeeded() async {
    final db = await _open();
    final count = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM notes'),
        ) ??
        0;
    if (count > 0) return;

    final batch = db.batch();
    for (final note in seedNotes) {
      batch.insert('notes', note.toMap());
    }
    await batch.commit(noResult: true);
  }

  @override
  Future<List<NoteRecord>> list() async {
    final db = await _open();
    final rows = await db.query('notes', orderBy: 'id DESC');
    return rows.map(NoteRecord.fromMap).toList();
  }

  @override
  Future<NoteRecord?> byId(int id) async {
    final db = await _open();
    final rows = await db.query('notes', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return null;
    return NoteRecord.fromMap(rows.first);
  }

  @override
  Future<int> insert(NoteRecord note) async {
    final db = await _open();
    return db.insert('notes', note.toMap());
  }
}

class SqliteChunksRepository implements ChunksRepository {
  Database? _db;

  Future<Database> _open() async {
    if (_db != null) return _db!;
    final dbPath = p.join(await getDatabasesPath(), 'index.db');
    _db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE chunks (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            note_id INTEGER NOT NULL,
            text TEXT NOT NULL,
            vector BLOB NOT NULL,
            model_id TEXT NOT NULL
          )
        ''');
        await db.execute('CREATE INDEX idx_chunks_note_id ON chunks(note_id)');
      },
    );
    return _db!;
  }

  @override
  Future<List<ChunkRecord>> all() async {
    final db = await _open();
    final rows = await db.query('chunks');
    return rows.map(ChunkRecord.fromMap).toList();
  }

  @override
  Future<Set<int>> indexedNoteIds() async {
    final db = await _open();
    final rows = await db.rawQuery('SELECT DISTINCT note_id FROM chunks');
    return rows.map((r) => r['note_id'] as int).toSet();
  }

  @override
  Future<void> replaceForNote(int noteId, List<ChunkRecord> chunks) async {
    final db = await _open();
    await db.transaction((txn) async {
      await txn.delete('chunks', where: 'note_id = ?', whereArgs: [noteId]);
      for (final chunk in chunks) {
        await txn.insert('chunks', chunk.toMap());
      }
    });
  }

  @override
  Future<void> deleteOtherModels(String modelId) async {
    final db = await _open();
    await db.delete('chunks', where: 'model_id != ?', whereArgs: [modelId]);
  }

  @override
  Future<void> clearAll() async {
    final db = await _open();
    await db.delete('chunks');
  }
}

class InMemoryNotesRepository implements NotesRepository {
  final List<NoteRecord> _notes = [];
  int _nextId = 1;

  @override
  Future<void> ensureSeeded() async {
    if (_notes.isNotEmpty) return;
    for (final note in seedNotes) {
      await insert(note);
    }
  }

  @override
  Future<List<NoteRecord>> list() async => List.unmodifiable(_notes.reversed);

  @override
  Future<NoteRecord?> byId(int id) async {
    for (final n in _notes) {
      if (n.id == id) return n;
    }
    return null;
  }

  @override
  Future<int> insert(NoteRecord note) async {
    final id = note.id ?? _nextId++;
    if (id >= _nextId) _nextId = id + 1;
    _notes.add(note.copyWith(id: id));
    return id;
  }
}

class InMemoryChunksRepository implements ChunksRepository {
  final List<ChunkRecord> _chunks = [];
  int _nextId = 1;

  @override
  Future<List<ChunkRecord>> all() async => List.unmodifiable(_chunks);

  @override
  Future<Set<int>> indexedNoteIds() async =>
      _chunks.map((c) => c.noteId).toSet();

  @override
  Future<void> replaceForNote(int noteId, List<ChunkRecord> chunks) async {
    _chunks.removeWhere((c) => c.noteId == noteId);
    for (final c in chunks) {
      _chunks.add(
        ChunkRecord(
          id: _nextId++,
          noteId: c.noteId,
          text: c.text,
          vectorBytes: c.vectorBytes,
          modelId: c.modelId,
        ),
      );
    }
  }

  @override
  Future<void> deleteOtherModels(String modelId) async {
    _chunks.removeWhere((c) => c.modelId != modelId);
  }

  @override
  Future<void> clearAll() async {
    _chunks.clear();
  }
}

const List<NoteRecord> seedNotes = [
  NoteRecord(
    id: 1,
    title: 'Dentist appointment',
    text:
        'Dentist at 5 PM on Friday at Smile Care Clinic in Indiranagar. Bring previous dental X-rays and arrive 10 minutes early for cleaning.',
    todos: 'Confirm slot; Carry X-rays',
    createdAt: '2026-12-10',
  ),
  NoteRecord(
    id: 2,
    title: 'BESCOM Electricity Bill',
    text:
        'BESCOM account 4471092381 monthly electricity bill is Rs 2,340. Due before the 18th to avoid late fee.',
    todos: 'Pay BESCOM bill #4471 via UPI',
    createdAt: '2026-12-11',
  ),
  NoteRecord(
    id: 3,
    title: 'Weekly Groceries',
    text:
        'Need milk, brown eggs, sourdough bread, spinach, tomatoes, and paneer for dinner.',
    todos: 'Order from BigBasket',
    createdAt: '2026-12-12',
  ),
  NoteRecord(
    id: 4,
    title: "Mom's Medicine",
    text:
        'Mummy ki dawai laani hai from Apollo Pharmacy: Metformin 500mg and Vitamin D3 strips.',
    todos: 'Pick up prescription tonight',
    createdAt: '2026-12-12',
  ),
  NoteRecord(
    id: 5,
    title: "Riya's Wedding",
    text:
        "Riya's wedding reception is on Friday evening at Taj West End. Dress code is pastel ethnic. Gift envelope ready.",
    todos: 'Book cab; Pack gift',
    createdAt: '2026-12-13',
  ),
  NoteRecord(
    id: 6,
    title: 'OAuth Login Bug',
    text:
        'Investigate the login crash on Android 15 when the refresh token expires while offline. Check token interceptor retry loop.',
    todos: 'Add unit test for 401 refresh',
    createdAt: '2026-12-13',
  ),
  NoteRecord(
    id: 7,
    title: 'Goa Flight Booking',
    text:
        'IndiGo flight 6E-512 to Goa on Dec 24 at 07:15 AM. PNR: XK94LP. Terminal 1, seat 14A window.',
    todos: 'Web check-in 24h before',
    createdAt: '2026-12-14',
  ),
  NoteRecord(
    id: 8,
    title: 'Car Annual Service',
    text:
        'Honda City 40,000 km service due. Ask advisor to check brake pads, engine oil, and AC cabin filter.',
    todos: 'Call Whitefield service center',
    createdAt: '2026-12-14',
  ),
  NoteRecord(
    id: 9,
    title: 'Burrito Bowl Lunch',
    text:
        'Tex-Mex burrito bowl with white rice, black beans, bell peppers, corn, salsa, sour cream, and paneer. Roughly 650 kcal.',
    todos: 'Log lunch calories',
    createdAt: '2026-12-15',
  ),
  NoteRecord(
    id: 10,
    title: 'House Rent & Maintenance',
    text:
        'Monthly apartment rent Rs 28,000 to landlord Rajesh Sharma plus Rs 3,200 society maintenance due on the 5th.',
    todos: 'NEFT transfer to Rajesh Sharma',
    createdAt: '2026-12-15',
  ),
  NoteRecord(
    id: 11,
    title: 'Tax & PPF Receipt',
    text:
        'Deposited Rs 50,000 into SBI PPF account #8821045 for FY 2026-27 Section 80C deduction. Keep PDF receipt for CA.',
    todos: 'Email receipt to CA',
    createdAt: '2026-12-15',
  ),
  NoteRecord(
    id: 12,
    title: 'Gym & Running Plan',
    text:
        'Monday upper body, Wednesday 5K easy run at Cubbon Park, Friday leg day and core stretching.',
    todos: 'Buy new running socks',
    createdAt: '2026-12-16',
  ),
  NoteRecord(
    id: 13,
    title: 'Wifi Broadband Renewal',
    text:
        'ACT Fibernet annual plan renewal ID ACT-90312. Speed 300 Mbps, expires on Dec 28.',
    todos: 'Renew before Dec 28',
    createdAt: '2026-12-16',
  ),
  NoteRecord(
    id: 14,
    title: 'Laptop Keyboard Repair',
    text:
        'Spacebar key on MacBook Pro sticks occasionally. Book Genius Bar or authorized service appointment next week.',
    todos: 'Back up SSD before repair',
    createdAt: '2026-12-16',
  ),
  NoteRecord(
    id: 15,
    title: '31 Days AI Notes',
    text:
        'Day 15 multimodal JSON schema extraction, Day 16 on-device EmbeddingGemma 2 cosine similarity, Day 17 hybrid vector search with RRF.',
    todos: 'Publish Day 17 Recall@5 results',
    createdAt: '2026-12-17',
  ),
];
