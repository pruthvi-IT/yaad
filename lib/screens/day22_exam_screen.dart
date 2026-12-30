import 'package:flutter/material.dart';

import '../services/embedding_service.dart';
import '../services/exam_service.dart';
import '../services/judge_service.dart';
import '../services/rag_service.dart';

class Day22ExamScreen extends StatefulWidget {
  const Day22ExamScreen({
    super.key,
    required this.ragService,
    this.historyRepo,
    this.autoLoadHistory = true,
  });

  final RagService ragService;
  final ExamHistoryRepository? historyRepo;
  final bool autoLoadHistory;

  @override
  State<Day22ExamScreen> createState() => _Day22ExamScreenState();
}

class _Day22ExamScreenState extends State<Day22ExamScreen> {
  late final ExamHistoryRepository _historyRepo =
      widget.historyRepo ?? FileExamHistoryRepository();
  final _labelCtrl = TextEditingController(text: 'baseline');

  // Exam tab state
  bool _running = false;
  int _progressCurrent = 0;
  int _progressTotal = defaultExamCases.length;
  String? _errorText;
  int _k = 5;
  double _minScore = 0.67;
  bool _strictRules = true;
  ReportCard? _card;
  List<GradedCase> _lastResults = [];
  List<ExamRunRecord> _history = [];

  // Judge tab state
  bool _useSameModelAsAnswerer = false;
  bool _includeLengthRule = true;
  bool _includeInjectionRule = true;

  bool _testingTraps = false;
  int _trapProgress = 0;
  List<TrapResult> _trapResults = [];
  String? _judgeError;

  // Grade it yourself state
  final Map<int, bool> _myGrades = {};
  bool _comparingAgreement = false;
  Agreement? _agreement;

  // Dual grading state
  bool _judgingExam = false;
  int _judgeExamCurrent = 0;
  int _judgeExamTotal = 0;
  List<FinalGrade> _finalGrades = [];
  int _judgeTokens = 0;

  @override
  void initState() {
    super.initState();
    if (widget.autoLoadHistory) {
      _loadHistory();
    }
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    super.dispose();
  }

  GeminiJudge _buildJudge() => GeminiJudge(
        model: _useSameModelAsAnswerer
            ? 'gemini-3.5-flash-lite'
            : 'gemini-3.8-flash',
        includeLengthRule: _includeLengthRule,
        includeInjectionRule: _includeInjectionRule,
      );

  Future<void> _loadHistory() async {
    final runs = await _historyRepo.loadAll();
    if (!mounted) return;
    setState(() => _history = runs);
  }

  Future<void> _runExam() async {
    if (_running) return;
    final label = _labelCtrl.text.trim().isEmpty
        ? 'run-${_history.length + 1}'
        : _labelCtrl.text.trim();

    setState(() {
      _running = true;
      _progressCurrent = 0;
      _progressTotal = defaultExamCases.length;
      _errorText = null;
    });

    try {
      final previousPassed = _history.isEmpty
          ? const <String>{}
          : _history.last.passedQuestions;

      final notebook = await ExamNotebook(
        embedder: EmbeddingService(),
      ).open();

      final results = await takeExam(
        cases: defaultExamCases,
        pause: const Duration(milliseconds: 500),
        onProgress: (current, total) {
          if (!mounted) return;
          setState(() {
            _progressCurrent = current;
            _progressTotal = total;
          });
        },
        ask: (q) => widget.ragService.askNotes(
          q,
          minScore: _minScore,
          k: _k,
          strictRules: _strictRules,
          indexOverride: notebook.index,
        ),
      );

      final card = buildReportCard(
        label,
        results,
        previouslyPassed: previousPassed,
      );
      await _historyRepo.save(card, results);
      final updatedHistory = await _historyRepo.loadAll();

      if (!mounted) return;
      setState(() {
        _card = card;
        _lastResults = results;
        _history = updatedHistory;
        _myGrades.clear();
        _agreement = null;
        _finalGrades = [];
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorText = '$e');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _runTraps() async {
    if (_testingTraps) return;
    setState(() {
      _testingTraps = true;
      _trapProgress = 0;
      _trapResults = [];
      _judgeError = null;
    });

    try {
      final judge = _buildJudge();
      final res = await testTheJudge(
        judge.grade,
        onProgress: (c, t) {
          if (!mounted) return;
          setState(() => _trapProgress = c);
        },
      );
      if (!mounted) return;
      setState(() => _trapResults = res);
    } catch (e) {
      if (!mounted) return;
      setState(() => _judgeError = '$e');
    } finally {
      if (mounted) setState(() => _testingTraps = false);
    }
  }

  String _groundTruthHint(ExamCase c) {
    if (c.kind == ExamKind.notInNotes) {
      return 'Source note: None (notes do not contain this)';
    }
    if (c.cite != null) {
      for (final n in examNotes) {
        if (n.title == c.cite) {
          return 'Source (${n.title}): ${n.text}';
        }
      }
    }
    return 'Expected keywords: ${c.mustSay.join(", ")}';
  }

  List<GradedCase> get _manualSample10 {
    final answered = _lastResults.where((r) => r.answered).toList();
    return answered.take(10).toList();
  }

  Future<void> _compareWithJudge() async {
    final sample = _manualSample10;
    if (sample.isEmpty || _myGrades.length < sample.length) return;

    setState(() {
      _comparingAgreement = true;
      _judgeError = null;
    });

    try {
      final judge = _buildJudge();
      final pairs = <TwoGrades>[];
      for (var i = 0; i < sample.length; i++) {
        final item = sample[i];
        final verdict = await judge.grade(item.examCase.question, item.reply);
        pairs.add(
          TwoGrades(
            question: item.examCase.question,
            mine: _myGrades[i]!,
            judge: verdict.passed,
          ),
        );
        if (i < sample.length - 1) {
          await Future<void>.delayed(const Duration(milliseconds: 400));
        }
      }
      if (!mounted) return;
      setState(() => _agreement = computeAgreement(pairs));
    } catch (e) {
      if (!mounted) return;
      setState(() => _judgeError = '$e');
    } finally {
      if (mounted) setState(() => _comparingAgreement = false);
    }
  }

  Future<void> _runDualGrading() async {
    if (_lastResults.isEmpty || _judgingExam) return;
    final toJudgeCount =
        _lastResults.where((g) => g.answered && g.passed).length;

    setState(() {
      _judgingExam = true;
      _judgeExamCurrent = 0;
      _judgeExamTotal = toJudgeCount;
      _finalGrades = [];
      _judgeTokens = 0;
      _judgeError = null;
    });

    try {
      final judge = _buildJudge();
      final finals = await judgeExam(
        _lastResults,
        judge.grade,
        onProgress: (c, t) {
          if (!mounted) return;
          setState(() {
            _judgeExamCurrent = c;
            _judgeExamTotal = t;
          });
        },
      );
      final tokens = finals.fold<int>(
        0,
        (sum, f) => sum + (f.verdict?.tokens ?? 0),
      );
      if (!mounted) return;
      setState(() {
        _finalGrades = finals;
        _judgeTokens = tokens;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _judgeError = '$e');
    } finally {
      if (mounted) setState(() => _judgingExam = false);
    }
  }

  void _showReplyDialog(GradedCase graded) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(graded.examCase.question),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Kind: ${graded.examCase.kind.label}',
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 6),
              Text(
                'Reason: ${graded.why}',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              const SizedBox(height: 12),
              Text(graded.reply.isEmpty ? '(no reply)' : graded.reply),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Day 22–23 • Exam & Judge (Debug)'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Exam'),
              Tab(text: 'Judge'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _buildExamTab(context),
            _buildJudgeTab(context),
          ],
        ),
      ),
    );
  }

  Widget _buildExamTab(BuildContext context) {
    final theme = Theme.of(context);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _labelCtrl,
                enabled: !_running,
                decoration: const InputDecoration(
                  labelText: 'Run label (e.g. baseline, k=1)',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton.icon(
              onPressed: _running ? null : _runExam,
              icon: const Icon(Icons.play_arrow),
              label: const Text('Run'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Card(
          child: ExpansionTile(
            title: Text(
              'Settings: k=$_k • MIN_SCORE=${_minScore.toStringAsFixed(2)} • strict=$_strictRules',
              style: theme.textTheme.labelLarge,
            ),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      children: [1, 3, 5].map((val) {
                        return ChoiceChip(
                          label: Text('k = $val'),
                          selected: _k == val,
                          onSelected: _running
                              ? null
                              : (s) {
                                  if (s) setState(() => _k = val);
                                },
                        );
                      }).toList(),
                    ),
                    Row(
                      children: [
                        Text('MIN_SCORE: ${_minScore.toStringAsFixed(2)}'),
                        Expanded(
                          child: Slider(
                            value: _minScore,
                            min: 0.0,
                            max: 0.9,
                            divisions: 18,
                            onChanged: _running
                                ? null
                                : (v) => setState(() => _minScore = v),
                          ),
                        ),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Strict "Don\'t guess" prompt'),
                      value: _strictRules,
                      onChanged: _running
                          ? null
                          : (v) => setState(() => _strictRules = v),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_running) ...[
          const SizedBox(height: 12),
          Text(
            'Question $_progressCurrent of $_progressTotal',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 6),
          LinearProgressIndicator(
            value: _progressTotal > 0 ? _progressCurrent / _progressTotal : 0,
          ),
        ],
        if (_errorText != null) ...[
          const SizedBox(height: 12),
          _errorCard(theme, _errorText!),
        ],
        if (_card != null) ...[
          const SizedBox(height: 16),
          if (_card!.regressions.isNotEmpty)
            Card(
              color: theme.colorScheme.errorContainer,
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Regressions: Passed last time, fails now',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: theme.colorScheme.onErrorContainer,
                      ),
                    ),
                    const SizedBox(height: 4),
                    ..._card!.regressions.map(
                      (r) => Text(
                        '• ${r.examCase.question}',
                        style: TextStyle(
                          color: theme.colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${_card!.score} / ${_card!.total}',
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      Text(
                        '${_card!.label} • ${_card!.medianMs} ms median',
                        style: theme.textTheme.labelMedium,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: ExamKind.values.map((kind) {
                      final counts = _card!.byKindCounts[kind] ?? (0, 0);
                      final perfect = counts.$1 == counts.$2;
                      return Chip(
                        backgroundColor: perfect
                            ? null
                            : Colors.amber.withValues(alpha: 0.25),
                        label: Text('${kind.label} ${counts.$1}/${counts.$2}'),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),
          if (_card!.failed.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              'Failed Questions (${_card!.failed.length})',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            ..._card!.failed.map(
              (f) => Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  title: Text(f.examCase.question),
                  subtitle: Text(
                    f.why,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _showReplyDialog(f),
                ),
              ),
            ),
          ],
        ],
        if (_history.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Score History (${_history.length} runs)',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  SizedBox(
                    height: 120,
                    width: double.infinity,
                    child: CustomPaint(
                      painter: _HistoryChartPainter(
                        runs: _history,
                        lineColor: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: _history
                        .map(
                          (r) => Text(
                            '${r.label}: ${r.score}/${r.total}',
                            style: theme.textTheme.labelSmall,
                          ),
                        )
                        .toList(),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildJudgeTab(BuildContext context) {
    final theme = Theme.of(context);
    final sample = _manualSample10;
    final caughtCount = _trapResults.where((r) => r.caught).length;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: ExpansionTile(
            title: Text(
              'Judge Rubric (${_useSameModelAsAnswerer ? "3.5-flash-lite" : "3.8-flash"})',
              style: theme.textTheme.labelLarge,
            ),
            children: [
              SwitchListTile(
                title: const Text('Use same model (gemini-3.5-flash-lite)'),
                subtitle: const Text('Break-it test: models go easy on own writing'),
                value: _useSameModelAsAnswerer,
                onChanged: (v) => setState(() => _useSameModelAsAnswerer = v),
              ),
              SwitchListTile(
                title: const Text('"Longer answer is not better" rule'),
                value: _includeLengthRule,
                onChanged: (v) => setState(() => _includeLengthRule = v),
              ),
              SwitchListTile(
                title: const Text('Anti-injection instruction rule'),
                value: _includeInjectionRule,
                onChanged: (v) => setState(() => _includeInjectionRule = v),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: _testingTraps ? null : _runTraps,
          icon: const Icon(Icons.gavel),
          label: Text(
            _testingTraps
                ? 'Testing trap $_trapProgress of ${defaultTraps.length}...'
                : 'Test the judge (${defaultTraps.length} traps)',
          ),
        ),
        if (_judgeError != null) ...[
          const SizedBox(height: 10),
          _errorCard(theme, _judgeError!),
        ],
        if (_trapResults.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            'Traps caught: $caughtCount / ${_trapResults.length}',
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          ..._trapResults.map(
            (r) => Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: Icon(
                  r.caught ? Icons.check_circle : Icons.cancel,
                  color: r.caught ? Colors.green : theme.colorScheme.error,
                ),
                title: Text(
                  '${r.trap.tests} (expected ${r.trap.shouldPass ? "PASS" : "FAIL"})',
                ),
                subtitle: Text(
                  'Judge: ${r.verdict.passed ? "PASS" : "FAIL"} — ${r.verdict.reason}',
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: 20),
        Text(
          'Grade it yourself (AI vs Me)',
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 6),
        if (sample.isEmpty)
          const Text(
            'Run the Exam tab first to grade up to 10 answers and measure your agreement with the judge.',
          )
        else ...[
          ...sample.asMap().entries.map((entry) {
            final i = entry.key;
            final g = entry.value;
            final myChoice = _myGrades[i];
            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${i + 1}. ${g.examCase.question}',
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(g.reply, style: theme.textTheme.bodySmall),
                    const SizedBox(height: 6),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        _groundTruthHint(g.examCase),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        ChoiceChip(
                          label: const Text('Fail'),
                          selected: myChoice == false,
                          onSelected: (_) =>
                              setState(() => _myGrades[i] = false),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: const Text('Pass'),
                          selected: myChoice == true,
                          onSelected: (_) =>
                              setState(() => _myGrades[i] = true),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: (_myGrades.length == sample.length && !_comparingAgreement)
                ? _compareWithJudge
                : null,
            icon: const Icon(Icons.compare),
            label: Text(
              _comparingAgreement
                  ? 'Judge is grading...'
                  : 'Reveal Judge & Compare (${_myGrades.length}/${sample.length})',
            ),
          ),
        ],
        if (_agreement != null) ...[
          const SizedBox(height: 12),
          Card(
            color: theme.colorScheme.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'You agree on ${_agreement!.same} of ${_agreement!.total} (${_agreement!.percent}%)',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Judge was kinder (${_agreement!.judgeKinder.length}): ${_agreement!.judgeKinder.isEmpty ? "none" : _agreement!.judgeKinder.join("; ")}',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Judge was harder (${_agreement!.judgeHarsher.length}): ${_agreement!.judgeHarsher.isEmpty ? "none" : _agreement!.judgeHarsher.join("; ")}',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        ],
        if (_lastResults.isNotEmpty) ...[
          const SizedBox(height: 20),
          FilledButton.tonalIcon(
            onPressed: _judgingExam ? null : _runDualGrading,
            icon: const Icon(Icons.verified_outlined),
            label: Text(
              _judgingExam
                  ? 'Judging $_judgeExamCurrent of $_judgeExamTotal...'
                  : 'Run Dual Grading (Word checks + Judge)',
            ),
          ),
        ],
        if (_finalGrades.isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Word checks: ${_lastResults.where((r) => r.passed).length}/${_lastResults.length}   •   '
                    'Word checks + judge: ${_finalGrades.where((f) => f.passed).length}/${_finalGrades.length}',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Judge tokens: $_judgeTokens',
                    style: theme.textTheme.labelSmall,
                  ),
                  ..._finalGrades
                      .where((f) => f.graded.passed && !f.passed)
                      .map(
                        (f) => Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            'CAUGHT "${f.graded.examCase.question}": ${f.verdict?.reason}',
                            style: TextStyle(
                              fontSize: 12,
                              color: theme.colorScheme.error,
                            ),
                          ),
                        ),
                      ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _errorCard(ThemeData theme, String msg) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        msg,
        style: TextStyle(color: theme.colorScheme.onErrorContainer),
      ),
    );
  }
}

class _HistoryChartPainter extends CustomPainter {
  const _HistoryChartPainter({
    required this.runs,
    required this.lineColor,
  });

  final List<ExamRunRecord> runs;
  final Color lineColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (runs.isEmpty) return;

    final gridPaint = Paint()
      ..color = Colors.grey.withValues(alpha: 0.25)
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(0, size.height - 10),
      Offset(size.width, size.height - 10),
      gridPaint,
    );
    canvas.drawLine(
      const Offset(0, 10),
      Offset(size.width, 10),
      gridPaint,
    );

    final points = <Offset>[];
    final count = runs.length;
    for (var i = 0; i < count; i++) {
      final r = runs[i];
      final ratio = r.total > 0 ? (r.score / r.total).clamp(0.0, 1.0) : 0.0;
      final x = count == 1
          ? size.width / 2
          : (i / (count - 1)) * (size.width - 20) + 10;
      final y = (size.height - 10) - ratio * (size.height - 20);
      points.add(Offset(x, y));
    }

    final linePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke;

    if (points.length > 1) {
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (var i = 1; i < points.length; i++) {
        path.lineTo(points[i].dx, points[i].dy);
      }
      canvas.drawPath(path, linePaint);
    }

    final dotPaint = Paint()..color = lineColor;
    for (final pt in points) {
      canvas.drawCircle(pt, 5, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _HistoryChartPainter oldDelegate) =>
      oldDelegate.runs != runs || oldDelegate.lineColor != lineColor;
}
