import 'package:flutter/material.dart';

import '../services/cost_meter_service.dart';
import '../services/observability_service.dart';
import '../services/rag_service.dart';

class Day2526HealthScreen extends StatefulWidget {
  const Day2526HealthScreen({
    super.key,
    required this.meter,
    required this.callsLog,
    required this.answerCache,
    required this.ragService,
  });

  final CostMeter meter;
  final RecentCallsLog callsLog;
  final AnswerCache answerCache;
  final RagService ragService;

  @override
  State<Day2526HealthScreen> createState() => _Day2526HealthScreenState();
}

class _Day2526HealthScreenState extends State<Day2526HealthScreen> {
  double _inrPerUsd = 85.0;
  double _whatIfUsers = 1000;
  double _whatIfQuestionsPerDay = 20;
  String _selectedFeature = 'All';

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Day 25–26 • Costs & Health (Debug)'),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh metrics',
              onPressed: () => setState(() {}),
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Costs (Day 25)'),
              Tab(text: 'AI Health (Day 26)'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _buildCostsTab(context),
            _buildHealthTab(context),
          ],
        ),
      ),
    );
  }

  Widget _buildCostsTab(BuildContext context) {
    final theme = Theme.of(context);
    final spent = widget.meter.spentToday();
    final limit = widget.meter.dailyLimitUsd;
    final ratio = limit > 0 ? (spent / limit).clamp(0.0, 1.0) : 0.0;
    final byFeature = widget.meter.byFeature().entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final totalUsd = byFeature.fold<double>(0.0, (s, e) => s + e.value);
    final calls = widget.meter.recentCalls;
    final avgCost = calls.isEmpty ? 0.0 : totalUsd / widget.meter.allCalls.length;
    final cachePct = (widget.meter.cacheRate() * 100).toStringAsFixed(0);
    final whatIfMonthlyUsd =
        _whatIfUsers * _whatIfQuestionsPerDay * 30 * (avgCost > 0 ? avgCost : 0.0005);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text("Today's AI Budget", style: theme.textTheme.titleSmall),
                    Text(
                      '\$${spent.toStringAsFixed(4)} / \$${limit.toStringAsFixed(2)} '
                      '(₹${(spent * _inrPerUsd).toStringAsFixed(2)} / ₹${(limit * _inrPerUsd).toStringAsFixed(2)})',
                      style: theme.textTheme.labelMedium,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                LinearProgressIndicator(value: ratio, minHeight: 10),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Text('1 USD = ₹${_inrPerUsd.toStringAsFixed(0)}'),
                    Expanded(
                      child: Slider(
                        value: _inrPerUsd,
                        min: 75,
                        max: 95,
                        divisions: 20,
                        onChanged: (v) => setState(() => _inrPerUsd = v),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _miniStatCard(
                theme,
                'Cache Rate',
                '$cachePct% cached',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _miniStatCard(
                theme,
                'Cache Hits',
                '${widget.answerCache.hits} free',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _miniStatCard(
                theme,
                'Avg / Call',
                '\$${avgCost.toStringAsFixed(5)}',
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Card(
          child: ExpansionTile(
            title: const Text('Cost-Cut Controls (Day 25)'),
            children: [
              SwitchListTile(
                title: const Text('Semantic Answer Cache (0 tokens on hit)'),
                value: widget.ragService.useAnswerCache,
                onChanged: (v) =>
                    setState(() => widget.ragService.useAnswerCache = v),
              ),
              SwitchListTile(
                title: const Text('maxOutputTokens = 300'),
                value: widget.ragService.maxOutputTokens == 300,
                onChanged: (v) => setState(
                  () => widget.ragService.maxOutputTokens = v ? 300 : null,
                ),
              ),
              SwitchListTile(
                title: const Text('Minimal thinking (thinkingBudget = 0)'),
                value: widget.ragService.minimalThinking,
                onChanged: (v) =>
                    setState(() => widget.ragService.minimalThinking = v),
              ),
            ],
          ),
        ),
        if (byFeature.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text('Spend by Feature', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          ...byFeature.map((e) {
            final share = totalUsd > 0 ? e.value / totalUsd : 0.0;
            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(e.key, style: theme.textTheme.titleSmall),
                        Text(
                          '\$${e.value.toStringAsFixed(5)} (${(share * 100).toStringAsFixed(0)}%)',
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    LinearProgressIndicator(value: share),
                  ],
                ),
              ),
            );
          }),
        ],
        const SizedBox(height: 12),
        Card(
          color: theme.colorScheme.secondaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('"What if" Monthly Calculator', style: theme.textTheme.titleSmall),
                const SizedBox(height: 6),
                Text(
                  '${_whatIfUsers.toInt()} users × ${_whatIfQuestionsPerDay.toInt()} Q/day = '
                  '\$${whatIfMonthlyUsd.toStringAsFixed(2)}/mo (₹${(whatIfMonthlyUsd * _inrPerUsd).toStringAsFixed(0)}/mo)',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Slider(
                  value: _whatIfUsers,
                  min: 100,
                  max: 5000,
                  divisions: 49,
                  label: '${_whatIfUsers.toInt()} users',
                  onChanged: (v) => setState(() => _whatIfUsers = v),
                ),
                Slider(
                  value: _whatIfQuestionsPerDay,
                  min: 5,
                  max: 100,
                  divisions: 19,
                  label: '${_whatIfQuestionsPerDay.toInt()} Q/day',
                  onChanged: (v) => setState(() => _whatIfQuestionsPerDay = v),
                ),
              ],
            ),
          ),
        ),
        if (calls.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text('Last 20 Calls', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          ...calls.map(
            (c) => Card(
              margin: const EdgeInsets.only(bottom: 6),
              child: ListTile(
                dense: true,
                title: Text('${c.feature} • ${c.model}'),
                subtitle: Text(
                  'in ${c.input} / cached ${c.cached} / out ${c.output}',
                ),
                trailing: Text('\$${c.usd.toStringAsFixed(5)}'),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildHealthTab(BuildContext context) {
    final theme = Theme.of(context);
    final allCalls = widget.callsLog.allNewestFirst();
    final features = {
      'All',
      ...allCalls.map((c) => c.feature),
    }.toList();

    final filtered = _selectedFeature == 'All'
        ? allCalls
        : allCalls.where((c) => c.feature == _selectedFeature).toList();
    final h = computeHealth(filtered);
    final highErr = h.errorRate > 0.05;
    final slowP90 = h.p90Ms > 3000;
    final feedback = widget.callsLog.feedbackNewestFirst();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 8,
          children: features.map((f) {
            return ChoiceChip(
              label: Text(f),
              selected: _selectedFeature == f,
              onSelected: (_) => setState(() => _selectedFeature = f),
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          childAspectRatio: 2.0,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
          children: [
            _miniStatCard(theme, 'Calls', '${h.calls}'),
            _miniStatCard(
              theme,
              'Error Rate',
              '${(h.errorRate * 100).toStringAsFixed(1)}%',
              amber: highErr,
            ),
            _miniStatCard(
              theme,
              'p50 / p90',
              '${h.p50Ms} / ${h.p90Ms} ms',
              amber: slowP90,
            ),
            _miniStatCard(
              theme,
              'Cost',
              '\$${h.usd.toStringAsFixed(4)}',
            ),
          ],
        ),
        if (filtered.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text('Latency Tail (ms)', style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                height: 90,
                width: double.infinity,
                child: CustomPaint(
                  painter: _LatencyBarPainter(
                    calls: filtered.take(25).toList().reversed.toList(),
                    barColor: theme.colorScheme.primary,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text('Recent Calls (${filtered.length})', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          ...filtered.map((c) {
            final ok = c.outcome == CallOutcome.ok;
            return Card(
              margin: const EdgeInsets.only(bottom: 6),
              child: ListTile(
                dense: true,
                title: Text('${c.feature} • ${c.ms} ms'),
                subtitle: Text(
                  '${c.model} • in ${c.inputTokens} / out ${c.outputTokens}'
                  '${c.errorType != null ? " • ${c.errorType}" : ""}',
                ),
                trailing: Chip(
                  backgroundColor: ok
                      ? Colors.green.withValues(alpha: 0.15)
                      : Colors.amber.withValues(alpha: 0.25),
                  label: Text(
                    c.outcome.label,
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
              ),
            );
          }),
        ] else
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: Text('No AI calls recorded yet. Ask a question or run an agent!'),
            ),
          ),
        if (feedback.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('User Feedback (${feedback.length})', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          ...feedback.map(
            (fb) => Card(
              margin: const EdgeInsets.only(bottom: 6),
              child: ListTile(
                dense: true,
                leading: Icon(
                  fb.helpful ? Icons.thumb_up : Icons.thumb_down,
                  color: fb.helpful ? Colors.green : theme.colorScheme.error,
                ),
                title: Text(fb.question),
                subtitle: Text(
                  fb.helpful ? 'Helpful' : 'Reason: ${fb.why ?? "Other"}',
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _miniStatCard(
    ThemeData theme,
    String label,
    String value, {
    bool amber = false,
  }) {
    return Card(
      color: amber ? Colors.amber.withValues(alpha: 0.25) : null,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: theme.textTheme.labelSmall),
            const SizedBox(height: 4),
            Text(
              value,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

class _LatencyBarPainter extends CustomPainter {
  const _LatencyBarPainter({
    required this.calls,
    required this.barColor,
  });

  final List<AiCallRecord> calls;
  final Color barColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (calls.isEmpty) return;
    final maxMs = calls.map((c) => c.ms).reduce((a, b) => a > b ? a : b);
    final safeMax = maxMs <= 0 ? 1 : maxMs;
    final barW = (size.width / calls.length).clamp(4.0, 18.0);

    for (var i = 0; i < calls.length; i++) {
      final c = calls[i];
      final h = (c.ms / safeMax) * (size.height - 6);
      final paint = Paint()
        ..color = c.outcome == CallOutcome.ok ? barColor : Colors.amber[800]!;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(i * barW + 1, size.height - h, barW - 2, h),
          const Radius.circular(3),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _LatencyBarPainter oldDelegate) =>
      oldDelegate.calls != calls;
}
