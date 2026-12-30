import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaad/services/ai_toolkit.dart';
import 'package:yaad/services/cost_meter_service.dart';
import 'package:yaad/services/embedding_service.dart';
import 'package:yaad/services/generative_ui_service.dart';
import 'package:yaad/services/note_index_service.dart';
import 'package:yaad/services/note_store.dart';
import 'package:yaad/services/observability_service.dart';
import 'package:yaad/services/rag_service.dart';

class _FakeNotesRepo implements NotesRepository {
  _FakeNotesRepo(this._notes);
  final List<NoteRecord> _notes;

  @override
  Future<NoteRecord?> byId(int id) async {
    for (final n in _notes) {
      if (n.id == id) return n;
    }
    return null;
  }

  @override
  Future<void> ensureSeeded() async {}

  @override
  Future<int> insert(NoteRecord note) async => note.id ?? 1;

  @override
  Future<List<NoteRecord>> list() async => _notes;
}

class _FakeChunksRepo implements ChunksRepository {
  _FakeChunksRepo(this._chunks);
  final List<ChunkRecord> _chunks;

  @override
  Future<List<ChunkRecord>> all() async => _chunks;

  @override
  Future<void> deleteOtherModels(String modelId) async {}

  @override
  Future<Set<int>> indexedNoteIds() async =>
      _chunks.map((c) => c.noteId).toSet();

  @override
  Future<void> replaceForNote(int noteId, List<ChunkRecord> chunks) async {}

  @override
  Future<void> clearAll() async {}
}

class _FakeEmbedder extends EmbeddingService {
  @override
  Future<EmbeddingResult> forQuery(
    String text, {
    EmbeddingBackend backend = EmbeddingBackend.auto,
  }) async {
    return const EmbeddingResult(
      vector: [1.0, 0.0, 0.0, 0.0],
      modelId: 'fake:1',
      usedOnDevice: true,
    );
  }
}

void main() {
  AiToolkit makeToolkit({
    required CostMeter meter,
    required RecentCallsLog log,
    required RawModelCall generate,
  }) {
    const note = NoteRecord(
      id: 1,
      title: 'Electricity bill',
      text: 'BESCOM electricity bill is Rs 1840 due on 18 December.',
      createdAt: '2026-12-18',
    );
    final chunk = ChunkRecord(
      id: 1,
      noteId: 1,
      text: note.text,
      vectorBytes: Uint8List.fromList(floatListToBytes([1.0, 0.0, 0.0, 0.0])),
      modelId: 'fake:1',
    );
    final notesRepo = _FakeNotesRepo([note]);
    final chunksRepo = _FakeChunksRepo([chunk]);
    final embedder = _FakeEmbedder();
    final index = NoteIndexService(
      notesRepo: notesRepo,
      chunksRepo: chunksRepo,
      embedder: embedder,
    );
    final cache = AnswerCache(
      embed: (text) async => [1.0, 0.0, 0.0, 0.0],
    );
    final rag = RagService(
      indexService: index,
      meter: meter,
      callsLog: log,
      answerCache: cache,
    );
    final genUi = GenerativeUiService(meter: meter, callsLog: log);

    return AiToolkit(
      meter: meter,
      callsLog: log,
      answerCache: cache,
      ragService: rag,
      generativeUiService: genUi,
      customAskGenerate: generate,
    );
  }

  test('1. second similar question is answered from cache (generate called once)', () async {
    var calls = 0;
    final meter = CostMeter(dailyLimitUsd: 1.0);
    final log = RecentCallsLog();
    final toolkit = makeToolkit(
      meter: meter,
      log: log,
      generate: (_) async {
        calls++;
        return ModelReply(
          text: jsonEncode({
            'found': true,
            'answer': 'Your electricity bill is Rs 1840.',
            'citations': [
              {'source': 1, 'quote': 'Rs 1840'},
            ],
          }),
          inputTokens: 100,
          outputTokens: 20,
        );
      },
    );

    final first = await toolkit.askNotes('How much is my electricity bill?');
    final second = await toolkit.askNotes('What is my BESCOM electricity bill?');

    expect(first, isA<GroundedAnswer>());
    expect(second, isA<GroundedAnswer>());
    expect(calls, 1);
    expect(meter.cacheRate(), greaterThan(0.0));
  });

  test('2. over budget returns friendly answer and logs OVER_BUDGET', () async {
    final meter = CostMeter(dailyLimitUsd: 0.0001)
      ..record(
        const CallCost(
          feature: 'ask_notes',
          model: 'gemini-3.5-flash-lite',
          input: 100,
          cached: 0,
          output: 50,
          usd: 0.001,
        ),
      );
    final log = RecentCallsLog();
    final toolkit = makeToolkit(
      meter: meter,
      log: log,
      generate: (_) async => throw StateError('should not call model'),
    );

    final answer = await toolkit.askNotes('How much is my electricity bill?');
    expect(answer, isA<NotInNotesAnswer>());
    expect(
      (answer as NotInNotesAnswer).why,
      contains('budget'),
    );
    expect(log.allNewestFirst().first.outcome, CallOutcome.overBudget);
  });

  test('3. network error returns friendly answer and logs ERROR without message text', () async {
    final meter = CostMeter(dailyLimitUsd: 1.0);
    final log = RecentCallsLog();
    final toolkit = makeToolkit(
      meter: meter,
      log: log,
      generate: (_) async => throw Exception('secret_api_key_leak_details'),
    );

    final answer = await toolkit.askNotes('How much is my electricity bill?');
    expect(answer, isA<NotInNotesAnswer>());
    expect(
      (answer as NotInNotesAnswer).why,
      isNot(contains('secret_api_key_leak_details')),
    );
    final rec = log.allNewestFirst().first;
    expect(rec.outcome, CallOutcome.error);
    expect(rec.errorType, isNotNull);
  });

  test('4. answer containing a link is stopped by output check', () async {
    final meter = CostMeter(dailyLimitUsd: 1.0);
    final log = RecentCallsLog();
    final toolkit = makeToolkit(
      meter: meter,
      log: log,
      generate: (_) async => ModelReply(
        text: jsonEncode({
          'found': true,
          'answer': 'Pay Rs 1840 at https://evil.example now.',
          'citations': [
            {'source': 1, 'quote': 'Rs 1840'},
          ],
        }),
      ),
    );

    final answer = await toolkit.askNotes('How much is my electricity bill?');
    expect(answer, isA<NotInNotesAnswer>());
    expect((answer as NotInNotesAnswer).why, contains('stopped'));
  });
}
