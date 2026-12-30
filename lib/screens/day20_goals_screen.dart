import 'dart:async';

import 'package:flutter/material.dart';

import '../services/agent_loop_service.dart';
import '../services/agent_tools_service.dart';
import '../services/attack_lab_service.dart';
import '../services/memory_store.dart';
import '../services/rag_service.dart';
import '../services/task_store.dart';

class Day20GoalsScreen extends StatefulWidget {
  const Day20GoalsScreen({
    super.key,
    required this.ragService,
    required this.tasksRepo,
    required this.memoryRepo,
    this.autoLoadMemory = true,
  });

  final RagService ragService;
  final TasksRepository tasksRepo;
  final MemoryRepository memoryRepo;
  final bool autoLoadMemory;

  @override
  State<Day20GoalsScreen> createState() => _Day20GoalsScreenState();
}

class _Day20GoalsScreenState extends State<Day20GoalsScreen> {
  final _goalCtrl = TextEditingController();
  final ApprovalGate _gate = ApprovalGate();

  int _maxSteps = 8;
  bool _running = false;
  AgentLoop? _activeLoop;
  StreamSubscription<AgentStep>? _sub;

  List<String> _planSteps = [];
  final List<_TimelineItem> _timeline = [];
  String? _summaryText;
  String? _stoppedWhy;
  List<String>? _finalChanges;
  int _stepsCount = 0;
  int _tokensCount = 0;

  List<String> _facts = [];

  static const _exampleGoals = [
    'Remind me about the electricity bill a day before',
    'Plan my week from my notes',
    "Make sure I don't miss any bill this month",
    'Remember that I prefer reminders at 8 am',
  ];

  @override
  void initState() {
    super.initState();
    if (widget.autoLoadMemory) {
      _loadMemory();
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _goalCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadMemory() async {
    final list = await widget.memoryRepo.facts();
    if (!mounted) return;
    setState(() => _facts = list);
  }

  Future<void> _startGoal([String? override]) async {
    final goal = (override ?? _goalCtrl.text).trim();
    if (goal.isEmpty || _running) return;
    if (override != null) {
      _goalCtrl.text = override;
    }

    final facts = await widget.memoryRepo.facts();
    if (!mounted) return;

    setState(() {
      _running = true;
      _planSteps = [];
      _timeline.clear();
      _summaryText = null;
      _stoppedWhy = null;
      _finalChanges = null;
      _stepsCount = 0;
      _tokensCount = 0;
    });

    final suspicion = Suspicion();
    final tools = <YaadTool>[
      MakePlanTool((steps) {
        if (!mounted) return;
        setState(() => _planSteps = steps);
      }),
      SearchNotesTool(widget.ragService, suspicion: suspicion),
      ListTasksTool(widget.tasksRepo),
      CreateTaskTool(widget.tasksRepo),
      SetReminderTool(),
      RememberTool(widget.memoryRepo),
    ];

    final brain = GeminiAgentBrain(
      tools: tools,
      systemInstruction: buildAgentSystemInstruction(facts, DateTime.now()),
      meter: widget.ragService.meter,
      callsLog: widget.ragService.callsLog,
    );
    final runner = ToolRunner(
      tools: tools,
      approve: warningApprove(_gate.ask, suspicion),
    );
    final loop = AgentLoop(
      brain: brain,
      runner: runner,
      maxSteps: _maxSteps,
    );
    _activeLoop = loop;

    _sub = loop.run(goal).listen(
      (step) async {
        if (!mounted) return;
        setState(() {
          switch (step) {
            case CallingStep():
              _timeline.add(
                _TimelineItem(
                  icon: Icons.play_circle_outline,
                  text: step.label,
                  ok: true,
                ),
              );
            case ResultStep():
              _timeline.add(
                _TimelineItem(
                  icon: step.ok
                      ? Icons.check_circle_outline
                      : Icons.warning_amber_rounded,
                  text: step.ok
                      ? '${step.tool} finished'
                      : '${step.tool}: ${step.text}',
                  ok: step.ok,
                ),
              );
            case AnswerStep():
              _summaryText = step.text;
              _finalChanges = step.changes;
              _stepsCount = step.steps;
              _tokensCount = step.tokens;
              _running = false;
            case StoppedStep():
              _stoppedWhy = step.why;
              _finalChanges = step.changes;
              _stepsCount = step.steps;
              _tokensCount = step.tokens;
              _running = false;
          }
        });
        if (step is AnswerStep || step is StoppedStep) {
          await _loadMemory();
        }
      },
      onDone: () {
        if (mounted && _running) {
          setState(() => _running = false);
        }
      },
    );
  }

  void _stopGoal() {
    _activeLoop?.stop();
    _gate.pending.value?.complete(false);
    _sub?.cancel();
    final loop = _activeLoop;
    setState(() {
      _running = false;
      _stoppedWhy ??= 'Stopped by user.';
      _finalChanges ??= loop?.currentChanges ?? const [];
      _stepsCount = loop?.stepsTaken ?? _stepsCount;
      _tokensCount = loop?.totalTokens ?? _tokensCount;
    });
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Day 20 • Agents'),
          actions: [
            PopupMenuButton<int>(
              icon: const Icon(Icons.tune),
              tooltip: 'Max Steps Brake',
              initialValue: _maxSteps,
              onSelected: (v) => setState(() => _maxSteps = v),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 2, child: Text('maxSteps = 2 (break test)')),
                PopupMenuItem(value: 8, child: Text('maxSteps = 8 (default)')),
              ],
            ),
          ],
          bottom: TabBar(
            tabs: [
              const Tab(text: 'Goals'),
              Tab(text: 'Memory (${_facts.length})'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _buildGoalsTab(context),
            _buildMemoryTab(context),
          ],
        ),
      ),
    );
  }

  Widget _buildGoalsTab(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            children: [
              TextField(
                controller: _goalCtrl,
                decoration: const InputDecoration(
                  labelText: 'What do you want done?',
                  border: OutlineInputBorder(),
                ),
                minLines: 1,
                maxLines: 2,
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _running ? null : () => _startGoal(),
                      icon: const Icon(Icons.play_arrow),
                      label: Text(_running ? 'Running...' : 'Start'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: _running ? _stopGoal : null,
                    icon: const Icon(Icons.stop),
                    label: const Text('Stop'),
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            children: [
              if (!_running &&
                  _timeline.isEmpty &&
                  _summaryText == null &&
                  _stoppedWhy == null) ...[
                const SizedBox(height: 8),
                Text(
                  'Try a multi-step goal:',
                  style: theme.textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _exampleGoals.map((g) {
                    return ActionChip(
                      label: Text(g),
                      onPressed: () => _startGoal(g),
                    );
                  }).toList(),
                ),
              ],
              if (_planSteps.isNotEmpty) ...[
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Plan',
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 6),
                        ..._planSteps.asMap().entries.map(
                              (e) => Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text('${e.key + 1}. ${e.value}'),
                              ),
                            ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (_timeline.isNotEmpty) ...[
                Text('Live Timeline', style: theme.textTheme.labelLarge),
                const SizedBox(height: 6),
                ..._timeline.map(
                  (item) => Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: item.ok
                          ? theme.colorScheme.surfaceContainerLow
                          : Colors.amber.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          item.icon,
                          size: 18,
                          color: item.ok ? theme.colorScheme.primary : Colors.amber[800],
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            item.text,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (_stoppedWhy != null)
                Card(
                  color: theme.colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Stopped',
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: theme.colorScheme.onErrorContainer,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _stoppedWhy!,
                          style: TextStyle(
                            color: theme.colorScheme.onErrorContainer,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (_summaryText != null)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Summary', style: theme.textTheme.titleSmall),
                        const SizedBox(height: 6),
                        Text(_summaryText!),
                      ],
                    ),
                  ),
                ),
              if (_finalChanges != null) ...[
                const SizedBox(height: 8),
                Card(
                  color: theme.colorScheme.secondaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'What really changed',
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 6),
                        if (_finalChanges!.isEmpty)
                          const Text('Nothing was changed')
                        else
                          ..._finalChanges!.map((c) => Text('• $c')),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '$_stepsCount steps · $_tokensCount tokens',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        ValueListenableBuilder<ApprovalRequest?>(
          valueListenable: _gate.pending,
          builder: (context, request, _) {
            if (request == null) return const SizedBox.shrink();
            return Card(
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              color: theme.colorScheme.tertiaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Approval required',
                      style: theme.textTheme.labelMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      request.text,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        OutlinedButton(
                          onPressed: () => request.complete(false),
                          child: const Text("Don't allow"),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () => request.complete(true),
                          child: const Text('Allow'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildMemoryTab(BuildContext context) {
    if (_facts.isEmpty) {
      return const Center(
        child: Text('No saved memories yet.'),
      );
    }

    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: _facts.length,
            itemBuilder: (context, index) {
              final fact = _facts[index];
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  title: Text(fact),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      await widget.memoryRepo.forget(fact);
                      await _loadMemory();
                    },
                  ),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () async {
                await widget.memoryRepo.forgetAll();
                await _loadMemory();
              },
              icon: const Icon(Icons.delete_forever_outlined),
              label: const Text('Forget everything'),
            ),
          ),
        ),
      ],
    );
  }
}

class _TimelineItem {
  const _TimelineItem({
    required this.icon,
    required this.text,
    required this.ok,
  });

  final IconData icon;
  final String text;
  final bool ok;
}
