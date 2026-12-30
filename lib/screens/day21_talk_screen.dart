import 'dart:async';

import 'package:flutter/material.dart';

import '../services/agent_loop_service.dart';
import '../services/agent_tools_service.dart';
import '../services/memory_store.dart';
import '../services/rag_service.dart';
import '../services/task_store.dart';
import '../services/voice_service.dart';

class Day21TalkScreen extends StatefulWidget {
  const Day21TalkScreen({
    super.key,
    required this.ragService,
    required this.tasksRepo,
    required this.memoryRepo,
    this.voiceService,
  });

  final RagService ragService;
  final TasksRepository tasksRepo;
  final MemoryRepository memoryRepo;
  final VoiceService? voiceService;

  @override
  State<Day21TalkScreen> createState() => _Day21TalkScreenState();
}

class _Day21TalkScreenState extends State<Day21TalkScreen>
    with WidgetsBindingObserver {
  late final VoiceService _voice = widget.voiceService ?? VoiceService();
  final ApprovalGate _gate = ApprovalGate();

  bool _acceptedNotice = false;
  bool _busy = false;
  String _status = 'Tap the mic and ask Yaad anything.';
  String? _lastHeard;
  String? _lastAnswer;
  double? _latencySeconds;
  final List<String> _whatHappened = [];
  String? _errorText;
  AgentLoop? _activeLoop;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _activeLoop?.stop();
    _voice.stopSpeaking();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _activeLoop?.stop();
      _gate.pending.value?.complete(false);
      _voice.stopSpeaking();
    }
  }

  Future<bool> _ensurePrivacyNotice() async {
    if (_acceptedNotice) return true;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Before we talk'),
        content: const Text(
          'Your voice, and the notes I look up, are sent to AI services to answer you. Your notebook stays on this phone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (ok == true) {
      setState(() => _acceptedNotice = true);
      return true;
    }
    return false;
  }

  Future<void> _onTalkPressed() async {
    if (_busy) return;

    final allowed = await _ensurePrivacyNotice();
    if (!allowed || !mounted) return;

    await _voice.stopSpeaking();
    if (!mounted) return;

    setState(() {
      _busy = true;
      _status = 'Listening…';
      _errorText = null;
    });

    try {
      final heard = await _voice.listen();
      if (!mounted) return;
      if (heard == null || heard.trim().isEmpty) {
        setState(() {
          _busy = false;
          _status = "Didn't catch anything — tap the mic to try again.";
        });
        return;
      }

      setState(() {
        _lastHeard = heard.trim();
        _lastAnswer = null;
        _latencySeconds = null;
        _whatHappened.clear();
        _status = 'Thinking & checking tools…';
      });

      final sw = Stopwatch()..start();
      final facts = await widget.memoryRepo.facts();

      final tools = <YaadTool>[
        SearchNotesTool(widget.ragService),
        ListTasksTool(widget.tasksRepo),
        CreateTaskTool(widget.tasksRepo),
        SetReminderTool(),
        RememberTool(widget.memoryRepo),
      ];

      final brain = GeminiAgentBrain(
        tools: tools,
        systemInstruction: buildVoiceAgentInstruction(facts, DateTime.now()),
      );
      final runner = ToolRunner(
        tools: tools,
        approve: _gate.ask,
        onToolRan: (log) {
          if (!mounted) return;
          setState(() => _whatHappened.add(log));
        },
      );
      final loop = AgentLoop(brain: brain, runner: runner, maxSteps: 6);
      _activeLoop = loop;

      String spokenReply = '';
      await for (final step in loop.run(heard.trim())) {
        if (!mounted) return;
        if (step is CallingStep) {
          setState(() => _status = step.label);
        } else if (step is AnswerStep || step is StoppedStep) {
          spokenReply = VoiceService.formatStepSpoken(step);
        }
      }

      sw.stop();
      if (!mounted) return;

      setState(() {
        _lastAnswer = spokenReply.isEmpty ? 'Done.' : spokenReply;
        _latencySeconds = sw.elapsedMilliseconds / 1000.0;
        _status = 'Speaking… (tap mic to interrupt)';
      });

      await _voice.speak(_lastAnswer!);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = '$e';
        _status = 'Tap the mic to try again.';
      });
    } finally {
      _activeLoop = null;
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Day 21 • Talk to Yaad'),
        actions: [
          IconButton(
            icon: const Icon(Icons.volume_off_outlined),
            tooltip: 'Stop speaking',
            onPressed: () => _voice.stopSpeaking(),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                const SizedBox(height: 12),
                Center(
                  child: Column(
                    children: [
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 28,
                            vertical: 18,
                          ),
                        ),
                        onPressed: _busy ? null : _onTalkPressed,
                        icon: Icon(
                          _busy ? Icons.graphic_eq : Icons.mic,
                          size: 28,
                        ),
                        label: Text(
                          _busy ? 'Working…' : 'Talk to Yaad',
                          style: const TextStyle(fontSize: 18),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        _status,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                if (_errorText != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _errorText!,
                      style: TextStyle(color: theme.colorScheme.onErrorContainer),
                    ),
                  ),
                if (_lastHeard != null)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'You said',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.primary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(_lastHeard!),
                        ],
                      ),
                    ),
                  ),
                if (_lastAnswer != null) ...[
                  const SizedBox(height: 10),
                  Card(
                    color: theme.colorScheme.secondaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Yaad answered',
                                style: theme.textTheme.labelMedium,
                              ),
                              if (_latencySeconds != null)
                                Text(
                                  '${_latencySeconds!.toStringAsFixed(1)}s',
                                  style: theme.textTheme.labelSmall,
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(_lastAnswer!),
                        ],
                      ),
                    ),
                  ),
                ],
                if (_whatHappened.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('What happened', style: theme.textTheme.labelLarge),
                  const SizedBox(height: 6),
                  ..._whatHappened.map(
                    (line) => Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '• $line',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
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
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                color: theme.colorScheme.tertiaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Tap to approve (voice cannot confirm)',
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
      ),
    );
  }
}
