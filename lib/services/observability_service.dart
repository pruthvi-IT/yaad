enum CallOutcome {
  ok('OK'),
  empty('EMPTY'),
  blocked('BLOCKED'),
  error('ERROR'),
  overBudget('OVER_BUDGET');

  const CallOutcome(this.label);
  final String label;
}

/// Counts and labels only: never stores prompts, answers, notes, or error messages.
class AiCallRecord {
  const AiCallRecord({
    required this.feature,
    required this.model,
    required this.ms,
    required this.outcome,
    required this.inputTokens,
    required this.outputTokens,
    required this.cachedTokens,
    required this.usd,
    this.errorType,
  });

  final String feature;
  final String model;
  final int ms;
  final CallOutcome outcome;
  final int inputTokens;
  final int outputTokens;
  final int cachedTokens;
  final double usd;
  final String? errorType;
}

class HealthSummary {
  const HealthSummary({
    required this.calls,
    required this.errorRate,
    required this.p50Ms,
    required this.p90Ms,
    required this.usd,
  });

  final int calls;
  final double errorRate;
  final int p50Ms;
  final int p90Ms;
  final double usd;
}

HealthSummary computeHealth(List<AiCallRecord> calls) {
  if (calls.isEmpty) {
    return const HealthSummary(
      calls: 0,
      errorRate: 0.0,
      p50Ms: 0,
      p90Ms: 0,
      usd: 0.0,
    );
  }
  final msList = calls.map((c) => c.ms).toList()..sort();
  int pct(double p) => msList[((msList.length - 1) * p).ceil()];
  final bad = calls.where((c) => c.outcome != CallOutcome.ok).length;
  final totalUsd = calls.fold<double>(0.0, (sum, c) => sum + c.usd);

  return HealthSummary(
    calls: calls.length,
    errorRate: bad / calls.length,
    p50Ms: pct(0.5),
    p90Ms: pct(0.9),
    usd: totalUsd,
  );
}

class AiFeedbackRecord {
  const AiFeedbackRecord({
    required this.feature,
    required this.helpful,
    this.why,
    required this.question,
  });

  final String feature;
  final bool helpful;
  final String? why;
  final String question;
}

/// Keeps the last 100 AI calls + user feedback in memory for the Health screen.
class RecentCallsLog {
  RecentCallsLog({this.max = 100});

  final int max;
  final List<AiCallRecord> _calls = [];
  final List<AiFeedbackRecord> _feedback = [];

  void add(AiCallRecord record) {
    _calls.add(record);
    if (_calls.length > max) {
      _calls.removeAt(0);
    }
  }

  void addFeedback(AiFeedbackRecord record) {
    _feedback.add(record);
    if (_feedback.length > max) {
      _feedback.removeAt(0);
    }
  }

  List<AiCallRecord> allNewestFirst() => _calls.reversed.toList();
  List<AiCallRecord> all() => List.unmodifiable(_calls);
  List<AiFeedbackRecord> feedbackNewestFirst() => _feedback.reversed.toList();
}
