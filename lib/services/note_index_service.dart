import 'embedding_math.dart';
import 'embedding_service.dart';
import 'note_store.dart';

enum SearchMode {
  words('Words'),
  meaning('Meaning'),
  both('Both');

  const SearchMode(this.label);
  final String label;
}

class SearchHit {
  const SearchHit({
    required this.noteId,
    required this.text,
    required this.cosine,
    required this.words,
  });

  final int noteId;
  final String text;
  final double cosine;
  final int words;
}

class Probe {
  const Probe({
    required this.question,
    required this.noteId,
  });

  final String question;
  final int noteId;
}

class EvalResult {
  const EvalResult({
    required this.mode,
    required this.recallAt5,
    required this.foundCount,
    required this.totalCount,
    required this.avgMs,
    required this.failedProbes,
  });

  final SearchMode mode;
  final double recallAt5;
  final int foundCount;
  final int totalCount;
  final double avgMs;
  final List<Probe> failedProbes;
}

/// Day 17 Vector Store + Hybrid Search (Reciprocal Rank Fusion) + Recall@5.
class NoteIndexService {
  NoteIndexService({
    required this.notesRepo,
    required this.chunksRepo,
    required this.embedder,
  });

  final NotesRepository notesRepo;
  final ChunksRepository chunksRepo;
  final EmbeddingService embedder;

  static const Set<String> _smallWords = {
    'the',
    'and',
    'for',
    'are',
    'was',
    'what',
    'when',
    'where',
    'which',
    'who',
    'how',
    'does',
    'did',
    'can',
    'you',
    'your',
    'have',
    'has',
    'this',
    'that',
    'with',
    'from',
    'about',
    'there',
  };

  static final RegExp _wordSplitRegex = RegExp(
    r'[^\p{L}\p{M}\p{N}]+',
    unicode: true,
  );

  Future<void> addNote(
    NoteRecord note, {
    int maxChars = 600,
    int overlap = 100,
    EmbeddingBackend backend = EmbeddingBackend.auto,
  }) async {
    final noteId = note.id;
    if (noteId == null) return;

    final fullText = [note.title, note.text, note.todos]
        .where((s) => s.trim().isNotEmpty)
        .join('\n');
    final pieces = chunkText(fullText, maxChars: maxChars, overlap: overlap);
    final rows = <ChunkRecord>[];

    for (final piece in pieces) {
      final result = await embedder.forDocument(
        note.title,
        piece,
        backend: backend,
      );
      rows.add(
        ChunkRecord(
          noteId: noteId,
          text: piece,
          vectorBytes: floatListToBytes(result.vector),
          modelId: result.modelId,
        ),
      );
    }

    await chunksRepo.replaceForNote(noteId, rows);
  }

  /// Indexes any notes not yet in `index.db`, rebuilding if the model changed.
  Future<int> catchUp({
    int maxChars = 600,
    int overlap = 100,
    EmbeddingBackend backend = EmbeddingBackend.auto,
    void Function(int done, int total)? onProgress,
  }) async {
    final notes = await notesRepo.list();
    if (notes.isEmpty) return 0;

    // Probe modelId with the first note if needed so model changes invalidate old vectors.
    final probe = await embedder.forQuery('model check', backend: backend);
    await chunksRepo.deleteOtherModels(probe.modelId);

    final indexedIds = await chunksRepo.indexedNoteIds();
    final pending = notes
        .where((n) => n.id != null && !indexedIds.contains(n.id))
        .toList();

    for (var i = 0; i < pending.length; i++) {
      await addNote(
        pending[i],
        maxChars: maxChars,
        overlap: overlap,
        backend: backend,
      );
      onProgress?.call(i + 1, pending.length);
    }
    return pending.length;
  }

  Future<int> rebuildAll({
    int maxChars = 600,
    int overlap = 100,
    EmbeddingBackend backend = EmbeddingBackend.auto,
    void Function(int done, int total)? onProgress,
  }) async {
    await chunksRepo.clearAll();
    final notes = await notesRepo.list();
    for (var i = 0; i < notes.length; i++) {
      await addNote(
        notes[i],
        maxChars: maxChars,
        overlap: overlap,
        backend: backend,
      );
      onProgress?.call(i + 1, notes.length);
    }
    return notes.length;
  }

  List<String> _extractQueryWords(String query) {
    return query
        .toLowerCase()
        .split(_wordSplitRegex)
        .where((w) => w.length > 2 && !_smallWords.contains(w))
        .toSet()
        .toList();
  }

  Future<List<SearchHit>> _scoreAllChunks(
    String query, {
    EmbeddingBackend backend = EmbeddingBackend.auto,
  }) async {
    final chunks = await chunksRepo.all();
    if (chunks.isEmpty) return const [];

    final qResult = await embedder.forQuery(query, backend: backend);
    final qVec = qResult.vector;
    final queryWords = _extractQueryWords(query);

    return chunks.map((c) {
      final lower = c.text.toLowerCase();
      final wordMatches = queryWords.where((w) => lower.contains(w)).length;
      final cVec = bytesToFloatList(c.vectorBytes);
      final score = cVec.length == qVec.length ? dot(qVec, cVec) : 0.0;
      return SearchHit(
        noteId: c.noteId,
        text: c.text,
        cosine: score,
        words: wordMatches,
      );
    }).toList();
  }

  List<SearchHit> _dedupeByNote(List<SearchHit> hits, int k) {
    final seen = <int>{};
    final deduped = <SearchHit>[];
    for (final h in hits) {
      if (seen.add(h.noteId)) {
        deduped.add(h);
        if (deduped.length >= k) break;
      }
    }
    return deduped;
  }

  Future<List<SearchHit>> byMeaning(
    String query, {
    int k = 5,
    EmbeddingBackend backend = EmbeddingBackend.auto,
  }) async {
    final hits = await _scoreAllChunks(query, backend: backend);
    hits.sort((a, b) => b.cosine.compareTo(a.cosine));
    return _dedupeByNote(hits, k);
  }

  Future<List<SearchHit>> byWords(
    String query, {
    int k = 5,
    EmbeddingBackend backend = EmbeddingBackend.auto,
  }) async {
    final chunks = await chunksRepo.all();
    final queryWords = _extractQueryWords(query);
    if (queryWords.isEmpty) return const [];

    final hits = <SearchHit>[];
    for (final c in chunks) {
      final lower = c.text.toLowerCase();
      final wordMatches = queryWords.where((w) => lower.contains(w)).length;
      if (wordMatches > 0) {
        hits.add(
          SearchHit(
            noteId: c.noteId,
            text: c.text,
            cosine: 0.0,
            words: wordMatches,
          ),
        );
      }
    }
    hits.sort((a, b) => b.words.compareTo(a.words));
    return _dedupeByNote(hits, k);
  }

  /// Hybrid search using Reciprocal Rank Fusion (RRF) with constant 60.
  Future<List<SearchHit>> search(
    String query, {
    int k = 5,
    EmbeddingBackend backend = EmbeddingBackend.auto,
  }) async {
    final hits = await _scoreAllChunks(query, backend: backend);
    if (hits.isEmpty) return const [];

    final meaning = List<SearchHit>.from(hits)
      ..sort((a, b) => b.cosine.compareTo(a.cosine));
    final topMeaning = meaning.take(20).toList();

    final words = hits.where((h) => h.words > 0).toList()
      ..sort((a, b) => b.words.compareTo(a.words));
    final topWords = words.take(20).toList();

    final points = <SearchHit, double>{};
    for (final list in [topMeaning, topWords]) {
      for (var place = 0; place < list.length; place++) {
        final hit = list[place];
        points[hit] = (points[hit] ?? 0.0) + 1.0 / (60 + place + 1);
      }
    }

    final ranked = points.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return _dedupeByNote(ranked.map((e) => e.key).toList(), k);
  }

  Future<List<SearchHit>> runSearch(
    String query,
    SearchMode mode, {
    int k = 5,
    EmbeddingBackend backend = EmbeddingBackend.auto,
  }) {
    switch (mode) {
      case SearchMode.words:
        return byWords(query, k: k, backend: backend);
      case SearchMode.meaning:
        return byMeaning(query, k: k, backend: backend);
      case SearchMode.both:
        return search(query, k: k, backend: backend);
    }
  }

  Future<EvalResult> evaluateProbes(
    List<Probe> probes,
    SearchMode mode, {
    EmbeddingBackend backend = EmbeddingBackend.auto,
  }) async {
    if (probes.isEmpty) {
      return EvalResult(
        mode: mode,
        recallAt5: 0.0,
        foundCount: 0,
        totalCount: 0,
        avgMs: 0.0,
        failedProbes: const [],
      );
    }

    var found = 0;
    final failed = <Probe>[];
    final sw = Stopwatch()..start();

    for (final probe in probes) {
      final results = await runSearch(
        probe.question,
        mode,
        k: 5,
        backend: backend,
      );
      final hit = results.any((r) => r.noteId == probe.noteId);
      if (hit) {
        found++;
      } else {
        failed.add(probe);
      }
    }

    sw.stop();
    return EvalResult(
      mode: mode,
      recallAt5: found / probes.length,
      foundCount: found,
      totalCount: probes.length,
      avgMs: sw.elapsedMilliseconds / probes.length,
      failedProbes: failed,
    );
  }

  static const List<Probe> defaultProbes = [
    Probe(question: 'doctor visit this week', noteId: 1),
    Probe(question: 'BESCOM 4471', noteId: 2),
    Probe(question: 'that power bill due soon', noteId: 2),
    Probe(question: 'breakfast items to buy', noteId: 3),
    Probe(question: 'buy medicine for mom', noteId: 4),
    Probe(question: 'Rajesh Sharma rent', noteId: 10),
    Probe(question: 'flight PNR XK94LP', noteId: 7),
    Probe(question: 'login token crash bug', noteId: 6),
    Probe(question: 'tax saving investment receipt', noteId: 11),
    Probe(question: 'laptop spacebar repair', noteId: 14),
  ];
}
