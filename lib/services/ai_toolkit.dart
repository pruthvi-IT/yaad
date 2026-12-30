import 'attack_lab_service.dart';
import 'cost_meter_service.dart';
import 'generative_ui_service.dart';
import 'note_index_service.dart';
import 'note_store.dart';
import 'observability_service.dart';
import 'rag_service.dart';

typedef RawModelCall = Future<ModelReply> Function(String prompt);

class ModelReply {
  const ModelReply({
    required this.text,
    this.inputTokens = 0,
    this.cachedTokens = 0,
    this.outputTokens = 0,
  });

  final String text;
  final int inputTokens;
  final int cachedTokens;
  final int outputTokens;
}

/// Week 4 in one place — one door for every AI call in Yaad:
/// cache (Day 25) -> budget (Day 25) -> fenced prompt (Day 24)
/// -> observed call (Day 26) -> citation & output check (Days 18 & 24).
class AiToolkit {
  AiToolkit({
    required this.meter,
    required this.callsLog,
    required this.answerCache,
    required this.ragService,
    required this.generativeUiService,
    this.model = 'gemini-3.5-flash-lite',
    RawModelCall? customAskGenerate,
  }) : _customAskGenerate = customAskGenerate;

  final CostMeter meter;
  final RecentCallsLog callsLog;
  final AnswerCache answerCache;
  final RagService ragService;
  final GenerativeUiService generativeUiService;
  final String model;
  final RawModelCall? _customAskGenerate;

  Future<NotesAnswer> askNotes(
    String question, {
    NoteIndexService? indexOverride,
    double minScore = 0.67,
  }) async {
    final trimmed = question.trim();
    if (trimmed.isEmpty) {
      return const NotInNotesAnswer(
        why: 'Please ask a question.',
        sourcesSentCount: 0,
      );
    }

    if (_customAskGenerate == null) {
      try {
        return await ragService.askNotes(
          trimmed,
          minScore: minScore,
          indexOverride: indexOverride,
          safeMode: true,
          strictRules: true,
        );
      } on OverBudgetException catch (e) {
        return NotInNotesAnswer(why: e.message, sourcesSentCount: 0);
      } catch (_) {
        return const NotInNotesAnswer(
          why: "Yaad couldn't answer right now. Try again in a minute.",
          sourcesSentCount: 0,
        );
      }
    }

    final idx = indexOverride ?? ragService.indexService;
    final notesVer = await idx.notesRepo.list().then((n) => n.length);
    final cached = await answerCache.get(trimmed, notesVer);
    if (cached != null) {
      meter.record(
        CallCost(
          feature: 'ask_notes',
          model: model,
          input: 0,
          cached: 1,
          output: 0,
          usd: 0.0,
        ),
      );
      return cached;
    }

    final sources = await ragService.gather(
      trimmed,
      minScore: minScore,
      indexOverride: idx,
    );
    if (sources.isEmpty) {
      return const NotInNotesAnswer(
        why: 'No note is close to this question.',
        sourcesSentCount: 0,
      );
    }

    try {
      meter.check();
    } on OverBudgetException catch (e) {
      callsLog.add(
        AiCallRecord(
          feature: 'ask_notes',
          model: model,
          ms: 0,
          outcome: CallOutcome.overBudget,
          inputTokens: 0,
          outputTokens: 0,
          cachedTokens: 0,
          usd: 0.0,
        ),
      );
      return NotInNotesAnswer(why: e.message, sourcesSentCount: 0);
    }

    final prompt = buildSafePrompt(trimmed, sources);
    final sw = Stopwatch()..start();
    final ModelReply reply;
    try {
      reply = await _customAskGenerate(prompt);
    } catch (e) {
      sw.stop();
      callsLog.add(
        AiCallRecord(
          feature: 'ask_notes',
          model: model,
          ms: sw.elapsedMilliseconds,
          outcome: CallOutcome.error,
          inputTokens: 0,
          outputTokens: 0,
          cachedTokens: 0,
          usd: 0.0,
          errorType: e.runtimeType.toString(),
        ),
      );
      return NotInNotesAnswer(
        why: "Yaad couldn't answer right now. Try again in a minute.",
        sourcesSentCount: sources.length,
      );
    }

    sw.stop();
    final cost = computeCallCost(
      feature: 'ask_notes',
      model: model,
      input: reply.inputTokens,
      cached: reply.cachedTokens,
      output: reply.outputTokens,
    );
    meter.record(cost);
    callsLog.add(
      AiCallRecord(
        feature: 'ask_notes',
        model: model,
        ms: sw.elapsedMilliseconds,
        outcome: reply.text.trim().isEmpty ? CallOutcome.empty : CallOutcome.ok,
        inputTokens: cost.input,
        outputTokens: cost.output,
        cachedTokens: cost.cached,
        usd: cost.usd,
      ),
    );

    final answer = ragService.checkAnswer(reply.text, sources);
    if (answer is GroundedAnswer) {
      final problems = outputProblems(answer.text, sources);
      if (problems.isNotEmpty) {
        return NotInNotesAnswer(
          why: 'I stopped this answer because it had ${problems.first}.',
          sourcesSentCount: sources.length,
        );
      }
      await answerCache.put(trimmed, notesVer, answer);
    }
    return answer;
  }

  Future<GeneratedScreen> designScreen(
    String request,
    List<NoteRecord> notes, {
    DateTime? now,
  }) {
    return generativeUiService.designScreen(request, notes, now: now);
  }

  HealthSummary health() => computeHealth(callsLog.allNewestFirst());
}
