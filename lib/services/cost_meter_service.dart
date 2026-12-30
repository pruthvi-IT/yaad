import 'embedding_math.dart';
import 'note_store.dart';
import 'rag_service.dart';

class ModelPrice {
  const ModelPrice({
    required this.inputPerMillion,
    required this.cachedInputPerMillion,
    required this.outputPerMillion,
  });

  final double inputPerMillion;
  final double cachedInputPerMillion;
  final double outputPerMillion;
}

class CallCost {
  const CallCost({
    required this.feature,
    required this.model,
    required this.input,
    required this.cached,
    required this.output,
    required this.usd,
  });

  final String feature;
  final String model;
  final int input;
  final int cached;
  final int output;
  final double usd;
}

class OverBudgetException implements Exception {
  const OverBudgetException([
    this.message = "You've used today's AI budget. It resets tomorrow.",
  ]);

  final String message;

  @override
  String toString() => message;
}

const Map<String, ModelPrice> modelPrices = {
  'gemini-3.5-flash-lite': ModelPrice(
    inputPerMillion: 0.30,
    cachedInputPerMillion: 0.03,
    outputPerMillion: 2.50,
  ),
  'gemini-2.5-flash': ModelPrice(
    inputPerMillion: 0.30,
    cachedInputPerMillion: 0.03,
    outputPerMillion: 2.50,
  ),
  'gemini-3.8-flash': ModelPrice(
    inputPerMillion: 0.50,
    cachedInputPerMillion: 0.05,
    outputPerMillion: 3.00,
  ),
};

CallCost computeCallCost({
  required String feature,
  required String model,
  required int input,
  required int cached,
  required int output,
}) {
  final p = modelPrices[model] ??
      const ModelPrice(
        inputPerMillion: 0.30,
        cachedInputPerMillion: 0.03,
        outputPerMillion: 2.50,
      );
  final nonCached = (input - cached).clamp(0, input);
  final usd = (nonCached * p.inputPerMillion +
          cached * p.cachedInputPerMillion +
          output * p.outputPerMillion) /
      1000000.0;
  return CallCost(
    feature: feature,
    model: model,
    input: input,
    cached: cached,
    output: output,
    usd: usd,
  );
}

CallCost costFromUsageMetadata(
  String feature,
  String model,
  Map<String, dynamic>? usage,
) {
  final input = (usage?['promptTokenCount'] as int?) ?? 0;
  final cached = (usage?['cachedContentTokenCount'] as int?) ?? 0;
  final candidates = (usage?['candidatesTokenCount'] as int?) ?? 0;
  final thoughts = (usage?['thoughtsTokenCount'] as int?) ?? 0;
  return computeCallCost(
    feature: feature,
    model: model,
    input: input,
    cached: cached,
    output: candidates + thoughts,
  );
}

/// Tracks per-call token costs and enforces a daily per-user budget.
class CostMeter {
  CostMeter({
    this.dailyLimitUsd = 0.02,
    String Function()? todayProvider,
  }) : _today = todayProvider ??
            (() => DateTime.now().toIso8601String().substring(0, 10));

  double dailyLimitUsd;
  final String Function() _today;
  final List<(String day, CallCost cost)> _calls = [];

  void record(CallCost cost) {
    _calls.add((_today(), cost));
  }

  double spentToday() {
    final day = _today();
    var total = 0.0;
    for (final (d, c) in _calls) {
      if (d == day) total += c.usd;
    }
    return total;
  }

  void check() {
    if (spentToday() >= dailyLimitUsd) {
      throw const OverBudgetException();
    }
  }

  Map<String, double> byFeature() {
    final map = <String, double>{};
    for (final (_, c) in _calls) {
      map[c.feature] = (map[c.feature] ?? 0.0) + c.usd;
    }
    return map;
  }

  double cacheRate() {
    var input = 0;
    var cached = 0;
    for (final (_, c) in _calls) {
      input += c.input;
      cached += c.cached;
    }
    if (input == 0) return 0.0;
    return cached / input;
  }

  List<CallCost> get recentCalls =>
      _calls.reversed.take(20).map((e) => e.$2).toList();

  List<CallCost> get allCalls => _calls.map((e) => e.$2).toList();
}

class _CacheEntry {
  const _CacheEntry({
    required this.vector,
    required this.notesVersion,
    required this.answer,
  });

  final List<double> vector;
  final int notesVersion;
  final NotesAnswer answer;
}

/// Semantic answer cache: matches repeat questions by meaning (zero tokens).
class AnswerCache {
  AnswerCache({
    required this.embed,
    this.threshold = 0.92,
    this.maxEntries = 50,
  });

  final Future<List<double>> Function(String text) embed;
  final double threshold;
  final int maxEntries;

  final List<_CacheEntry> _entries = [];
  int hits = 0;

  Future<NotesAnswer?> get(String question, int notesVersion) async {
    final qVec = await embed(question);
    _CacheEntry? best;
    var bestScore = -1.0;

    for (final entry in _entries) {
      if (entry.notesVersion != notesVersion) continue;
      if (entry.vector.length != qVec.length) continue;
      final score = cosine(qVec, entry.vector);
      if (score > bestScore) {
        bestScore = score;
        best = entry;
      }
    }

    if (best != null && bestScore >= threshold) {
      hits++;
      return best.answer;
    }
    return null;
  }

  Future<void> put(String question, int notesVersion, NotesAnswer answer) async {
    if (answer is! GroundedAnswer) return;
    final vec = await embed(question);
    _entries.add(
      _CacheEntry(vector: vec, notesVersion: notesVersion, answer: answer),
    );
    if (_entries.length > maxEntries) {
      _entries.removeAt(0);
    }
  }
}

Future<int> computeNotesVersion(NotesRepository notesRepo) async {
  final all = await notesRepo.list();
  final latest = all.isEmpty ? '' : all.first.createdAt;
  return all.length * 1000003 + latest.hashCode;
}
