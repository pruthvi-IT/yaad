import 'package:flutter/material.dart';

import '../services/agent_tools_service.dart';
import '../services/rag_service.dart';
import '../services/task_store.dart';

class Day19AssistantScreen extends StatefulWidget {
  const Day19AssistantScreen({
    super.key,
    required this.ragService,
    required this.tasksRepo,
    this.agentService,
    this.autoLoadTasks = true,
  });

  final RagService ragService;
  final TasksRepository tasksRepo;
  final AgentService? agentService;
  final bool autoLoadTasks;

  @override
  State<Day19AssistantScreen> createState() => _Day19AssistantScreenState();
}

class _Day19AssistantScreenState extends State<Day19AssistantScreen> {
  late final AgentService _agent = widget.agentService ?? AgentService();
  final ApprovalGate _gate = ApprovalGate();
  late final ToolRunner _runner = ToolRunner(
    tools: [
      SearchNotesTool(widget.ragService),
      CreateTaskTool(widget.tasksRepo),
      SetReminderTool(
        onPermissionDenied: () {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Notification permission denied — reminders won\'t show.',
              ),
            ),
          );
        },
      ),
    ],
    approve: _gate.ask,
  );

  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();

  final List<_AssistantTurn> _turns = [];
  List<TaskRecord> _tasks = [];
  bool _loading = false;
  String? _errorText;

  bool _evaluating = false;
  int _evalProgress = 0;
  _ToolEvalSummary? _evalSummary;

  static const _exampleChips = [
    'What bills do I have?',
    'Add a task to call the plumber',
    'Remind me to pay the rent tomorrow at 9',
  ];

  @override
  void initState() {
    super.initState();
    if (widget.autoLoadTasks) {
      _loadTasks();
    }
  }

  @override
  void dispose() {
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadTasks() async {
    final list = await widget.tasksRepo.listAll();
    if (!mounted) return;
    setState(() => _tasks = list);
  }

  Future<void> _send([String? override]) async {
    final text = (override ?? _inputCtrl.text).trim();
    if (text.isEmpty || _loading) return;

    setState(() {
      _loading = true;
      _errorText = null;
    });

    try {
      final result = await _agent.askOnce(text, _runner);
      if (!mounted) return;
      _inputCtrl.clear();
      setState(() {
        _turns.add(_AssistantTurn(userText: text, result: result));
      });
      await _loadTasks();
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorText = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _run10RequestEval() async {
    if (_evaluating || _loading) return;
    setState(() {
      _evaluating = true;
      _evalProgress = 0;
      _evalSummary = null;
      _errorText = null;
    });

    // Use an isolated in-memory repo for eval so user tasks stay clean.
    final evalRunner = ToolRunner(
      tools: [
        SearchNotesTool(widget.ragService),
        CreateTaskTool(InMemoryTasksRepository()),
        SetReminderTool(),
      ],
      approve: (_) async => true,
    );

    var passed = 0;
    final details = <String>[];

    try {
      for (var i = 0; i < AgentService.default10Requests.length; i++) {
        final probe = AgentService.default10Requests[i];
        if (!mounted) return;
        setState(() => _evalProgress = i + 1);

        final res = await _agent.askOnce(probe.message, evalRunner);
        final picked = res.calledTools.firstOrNull;
        final ok = picked == probe.expectedTool;
        if (ok) passed++;
        details.add(
          '${ok ? "PASS" : "MISS"}: "${probe.message}" → ${picked ?? "no tool"} (expected: ${probe.expectedTool ?? "no tool"})',
        );
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }

      if (!mounted) return;
      setState(() {
        _evalSummary = _ToolEvalSummary(
          passed: passed,
          total: AgentService.default10Requests.length,
          details: details,
        );
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorText = '$e');
    } finally {
      if (mounted) setState(() => _evaluating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Day 19 • AI That Acts'),
          actions: [
            IconButton(
              icon: const Icon(Icons.playlist_add_check),
              tooltip: 'Run 10-Request Tool Eval',
              onPressed: (_evaluating || _loading) ? null : _run10RequestEval,
            ),
          ],
          bottom: TabBar(
            tabs: [
              const Tab(text: 'Assistant'),
              Tab(text: 'Tasks (${_tasks.length})'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _buildAssistantTab(context),
            _buildTasksTab(context),
          ],
        ),
      ),
    );
  }

  Widget _buildAssistantTab(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      children: [
        if (_evaluating)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Evaluating tools ($_evalProgress/${AgentService.default10Requests.length})…',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 4),
                LinearProgressIndicator(
                  value: _evalProgress / AgentService.default10Requests.length,
                ),
              ],
            ),
          ),
        if (_evalSummary != null)
          Card(
            margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            color: theme.colorScheme.secondaryContainer,
            child: ExpansionTile(
              title: Text(
                '10-Request Eval: ${_evalSummary!.passed}/${_evalSummary!.total} picked the right tool',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: _evalSummary!.details
                        .map((d) => Text(d, style: const TextStyle(fontSize: 12)))
                        .toList(),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: _turns.isEmpty && !_loading
              ? _buildEmptyState(theme)
              : ListView.builder(
                  controller: _scrollCtrl,
                  padding: const EdgeInsets.all(16),
                  itemCount: _turns.length + (_loading ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index == _turns.length) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            SizedBox(width: 12),
                            Text('Thinking & checking tools…'),
                          ],
                        ),
                      );
                    }
                    return _buildTurn(_turns[index], theme);
                  },
                ),
        ),
        if (_errorText != null)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: theme.colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              _errorText!,
              style: TextStyle(
                fontSize: 12,
                color: theme.colorScheme.onErrorContainer,
              ),
            ),
          ),
        // Non-dismissible human-in-the-loop approval card
        ValueListenableBuilder<ApprovalRequest?>(
          valueListenable: _gate.pending,
          builder: (context, request, _) {
            if (request == null) return const SizedBox.shrink();
            return Card(
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              color: theme.colorScheme.tertiaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Approval required',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onTertiaryContainer,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      request.text,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.onTertiaryContainer,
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
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _inputCtrl,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    decoration: const InputDecoration(
                      hintText: 'Ask or tell Yaad to do something...',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _loading ? null : () => _send(),
                  icon: const Icon(Icons.send),
                  tooltip: 'Send',
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState(ThemeData theme) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.build_circle_outlined,
              size: 48,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 12),
            Text(
              'The model asks. Your code decides.',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              'Try searching notes, adding a task, or setting a reminder with your approval.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: _exampleChips.map((q) {
                return ActionChip(
                  label: Text(q),
                  onPressed: () => _send(q),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTurn(_AssistantTurn turn, ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                turn.userText,
                style: TextStyle(color: theme.colorScheme.onPrimaryContainer),
              ),
            ),
          ),
          if (turn.result.toolLogs.isNotEmpty) ...[
            const SizedBox(height: 6),
            ...turn.result.toolLogs.map(
              (log) => Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 2),
                child: Text(
                  '• $log',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 6),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(turn.result.replyText),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTasksTab(BuildContext context) {
    final now = DateTime.now();
    if (_tasks.isEmpty) {
      return const Center(
        child: Text('No tasks yet. Ask the Assistant to add one!'),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: _tasks.length,
      itemBuilder: (context, index) {
        final task = _tasks[index];
        final overdue = task.isOverdue(now);
        return Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: CheckboxListTile(
            value: task.done,
            onChanged: task.id == null
                ? null
                : (val) async {
                    if (val == null) return;
                    await widget.tasksRepo.toggleDone(task.id!, val);
                    await _loadTasks();
                  },
            title: Text(
              task.title,
              style: TextStyle(
                decoration: task.done ? TextDecoration.lineThrough : null,
              ),
            ),
            subtitle: task.due != null
                ? Text(
                    'Due: ${task.due}${overdue ? " (Overdue)" : ""}',
                    style: TextStyle(
                      color: overdue
                          ? Theme.of(context).colorScheme.error
                          : null,
                    ),
                  )
                : null,
          ),
        );
      },
    );
  }
}

class _AssistantTurn {
  const _AssistantTurn({required this.userText, required this.result});
  final String userText;
  final AgentTurnResult result;
}

class _ToolEvalSummary {
  const _ToolEvalSummary({
    required this.passed,
    required this.total,
    required this.details,
  });

  final int passed;
  final int total;
  final List<String> details;
}
