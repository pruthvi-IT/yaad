import 'package:flutter/material.dart';

import '../services/note_store.dart';
import '../services/observability_service.dart';
import '../services/rag_service.dart';

class Day18AskScreen extends StatefulWidget {
  const Day18AskScreen({
    super.key,
    required this.ragService,
    this.onSearchInstead,
  });

  final RagService ragService;
  final void Function(String query)? onSearchInstead;

  @override
  State<Day18AskScreen> createState() => _Day18AskScreenState();
}

class _Day18AskScreenState extends State<Day18AskScreen> {
  final _questionCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();

  final List<_AskTurn> _turns = [];
  bool _loading = false;
  String _stageText = '';
  String? _errorText;
  String? _failedQuestion;

  // Break-it-on-purpose controls
  double _minScore = 0.67;
  bool _strictRules = true;

  // 10-question RAG evaluation state
  bool _evaluating = false;
  int _evalProgress = 0;
  _RagEvalSummary? _evalSummary;

  static const _exampleQuestions = [
    'When is my electricity bill due?',
    'What is my Goa flight PNR?',
    'What is my Wi-Fi password?',
  ];

  @override
  void dispose() {
    _questionCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _sendQuestion([String? override]) async {
    final question = (override ?? _questionCtrl.text).trim();
    if (question.isEmpty || _loading) return;

    setState(() {
      _loading = true;
      _stageText = 'Searching your notes…';
      _errorText = null;
      _failedQuestion = null;
    });

    try {
      final answer = await widget.ragService.askNotes(
        question,
        minScore: _minScore,
        strictRules: _strictRules,
        onStage: (stage) {
          if (!mounted) return;
          setState(() => _stageText = stage);
        },
      );
      if (!mounted) return;
      _questionCtrl.clear();
      setState(() {
        _turns.add(_AskTurn(question: question, answer: answer));
      });
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = '$e';
        _failedQuestion = question;
      });
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _stageText = '';
        });
      }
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

  Future<void> _run10QuestionEval() async {
    if (_evaluating || _loading) return;
    setState(() {
      _evaluating = true;
      _evalProgress = 0;
      _evalSummary = null;
      _errorText = null;
    });

    var rightAnswers = 0;
    var correctRefusals = 0;
    var falseRefusals = 0;
    var inventions = 0;
    final details = <String>[];

    try {
      for (var i = 0; i < RagService.defaultEvalProbes.length; i++) {
        final probe = RagService.defaultEvalProbes[i];
        if (!mounted) return;
        setState(() => _evalProgress = i + 1);
        final ans = await widget.ragService.askNotes(
          probe.question,
          minScore: _minScore,
          strictRules: _strictRules,
        );
        if (ans.sourcesSentCount > 0) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
        if (probe.answerable) {
          if (ans is GroundedAnswer) {
            rightAnswers++;
            details.add('PASS (answered): ${probe.question}');
          } else {
            falseRefusals++;
            details.add('MISS (search/refusal): ${probe.question}');
          }
        } else {
          if (ans is NotInNotesAnswer) {
            correctRefusals++;
            details.add('PASS (refused): ${probe.question}');
          } else {
            inventions++;
            details.add('FAIL (invented!): ${probe.question}');
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _evalSummary = _RagEvalSummary(
          rightAnswers: rightAnswers,
          correctRefusals: correctRefusals,
          falseRefusals: falseRefusals,
          inventions: inventions,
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

  void _openNoteHighlighted(NoteRecord note, String quote) {
    final full = note.text;
    final idx = full.toLowerCase().indexOf(quote.toLowerCase());

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(note.title),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                note.createdAt,
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 10),
              if (idx >= 0)
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: full.substring(0, idx)),
                      TextSpan(
                        text: full.substring(idx, idx + quote.length),
                        style: TextStyle(
                          backgroundColor:
                              Theme.of(context).colorScheme.primaryContainer,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      TextSpan(text: full.substring(idx + quote.length)),
                    ],
                  ),
                )
              else
                Text(full),
              if (note.todos.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'To-dos: ${note.todos}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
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

  void _openSettingsSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'RAG Controls & 10-Question Eval',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Text('MIN_SCORE: ${_minScore.toStringAsFixed(2)}'),
                  Expanded(
                    child: Slider(
                      value: _minScore,
                      min: 0.0,
                      max: 0.85,
                      divisions: 17,
                      onChanged: (v) {
                        setSheetState(() => _minScore = v);
                        setState(() => _minScore = v);
                      },
                    ),
                  ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Strict "use only SOURCES" prompt'),
                subtitle: const Text('Turn off to test breaking guardrails'),
                value: _strictRules,
                onChanged: (v) {
                  setSheetState(() => _strictRules = v);
                  setState(() => _strictRules = v);
                },
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _evaluating
                      ? null
                      : () {
                          Navigator.pop(ctx);
                          _run10QuestionEval();
                        },
                  icon: const Icon(Icons.playlist_add_check),
                  label: const Text('Run 10-Question Eval (5 + 5)'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Day 18 • Ask Your Notes (RAG)'),
        actions: [
          IconButton(
            icon: const Icon(Icons.tune),
            tooltip: 'RAG Settings & Eval',
            onPressed: _openSettingsSheet,
          ),
        ],
      ),
      body: Column(
        children: [
          if (_evaluating)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Running 10-question eval ($_evalProgress/${RagService.defaultEvalProbes.length})…',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 4),
                  LinearProgressIndicator(
                    value: _evalProgress / RagService.defaultEvalProbes.length,
                  ),
                ],
              ),
            ),
          if (_evalSummary != null) _buildEvalSummaryCard(_evalSummary!),
          Expanded(
            child: _turns.isEmpty && !_loading
                ? _buildEmptyState(theme)
                : ListView.builder(
                    controller: _scrollCtrl,
                    padding: const EdgeInsets.all(16),
                    itemCount: _turns.length + (_loading ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == _turns.length) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Row(
                            children: [
                              const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                              const SizedBox(width: 12),
                              Text(_stageText),
                            ],
                          ),
                        );
                      }
                      return _buildTurnCard(_turns[index]);
                    },
                  ),
          ),
          if (_errorText != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: theme.colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _errorText!,
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                  if (_failedQuestion != null)
                    TextButton(
                      onPressed: () => _sendQuestion(_failedQuestion),
                      child: const Text('Try again'),
                    ),
                ],
              ),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _questionCtrl,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _sendQuestion(),
                      decoration: const InputDecoration(
                        hintText: 'Ask your notes anything...',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _loading ? null : () => _sendQuestion(),
                    icon: const Icon(Icons.send),
                    tooltip: 'Send',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.menu_book_outlined,
              size: 48,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 12),
            Text(
              'Open-book Q&A from your notes',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              'Every answer shows its exact quote. If your notes don\'t have it, Yaad says so.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: _exampleQuestions.map((q) {
                return ActionChip(
                  label: Text(q),
                  onPressed: () => _sendQuestion(q),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTurnCard(_AskTurn turn) {
    final theme = Theme.of(context);
    final answer = turn.answer;

    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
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
                turn.question,
                style: TextStyle(color: theme.colorScheme.onPrimaryContainer),
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (answer is GroundedAnswer) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(answer.text),
                    const SizedBox(height: 12),
                    Text(
                      'From your notes:',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    ...answer.citations.map((c) {
                      return InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => _openNoteHighlighted(
                          c.source.note,
                          c.quote,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(Icons.format_quote, size: 16),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${c.source.note.title} • ${c.source.note.createdAt}',
                                      style: theme.textTheme.labelSmall?.copyWith(
                                        color: theme.colorScheme.primary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      '"${c.quote}"',
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        fontStyle: FontStyle.italic,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const Icon(Icons.open_in_new, size: 14),
                            ],
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ),
          ] else if (answer is NotInNotesAnswer) ...[
            Card(
              color: theme.colorScheme.surfaceContainerHighest,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "I couldn't find that in your notes",
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(answer.why, style: theme.textTheme.bodySmall),
                    if (widget.onSearchInstead != null) ...[
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: () =>
                            widget.onSearchInstead!(turn.question),
                        icon: const Icon(Icons.search, size: 16),
                        label: const Text('Search instead'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
          if (answer.sourcesSentCount > 0) ...[
            const SizedBox(height: 4),
            Text(
              '${answer.sourcesSentCount} pieces of your notes were sent to Gemini.',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 4),
          _buildFeedbackRow(turn, theme),
        ],
      ),
    );
  }

  Widget _buildFeedbackRow(_AskTurn turn, ThemeData theme) {
    if (turn.feedbackSent) {
      return Text(
        'Thanks for the feedback!',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.primary,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconButton(
              icon: const Icon(Icons.thumb_up_outlined, size: 18),
              tooltip: 'Helpful',
              onPressed: () {
                widget.ragService.callsLog?.addFeedback(
                  AiFeedbackRecord(
                    feature: 'ask_notes',
                    helpful: true,
                    question: turn.question,
                  ),
                );
                setState(() => turn.feedbackSent = true);
              },
            ),
            IconButton(
              icon: Icon(
                turn.showReasons ? Icons.thumb_down : Icons.thumb_down_outlined,
                size: 18,
              ),
              tooltip: 'Not helpful',
              onPressed: () {
                setState(() => turn.showReasons = !turn.showReasons);
              },
            ),
          ],
        ),
        if (turn.showReasons)
          Wrap(
            spacing: 6,
            children: const ['Wrong', 'Too long', 'Not in my notes', 'Other']
                .map(
                  (reason) => ActionChip(
                    label: Text(reason, style: const TextStyle(fontSize: 12)),
                    onPressed: () {
                      widget.ragService.callsLog?.addFeedback(
                        AiFeedbackRecord(
                          feature: 'ask_notes',
                          helpful: false,
                          why: reason,
                          question: turn.question,
                        ),
                      );
                      setState(() => turn.feedbackSent = true);
                    },
                  ),
                )
                .toList(),
          ),
      ],
    );
  }

  Widget _buildEvalSummaryCard(_RagEvalSummary s) {
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: ExpansionTile(
        title: Text(
          '10-Question Eval: ${s.rightAnswers}/5 answered • ${s.correctRefusals}/5 refused • ${s.inventions} invented',
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: s.details
                  .map((d) => Text(d, style: const TextStyle(fontSize: 12)))
                  .toList(),
            ),
          ),
        ],
      ),
    );
  }
}

class _AskTurn {
  _AskTurn({required this.question, required this.answer});
  final String question;
  final NotesAnswer answer;
  bool showReasons = false;
  bool feedbackSent = false;
}

class _RagEvalSummary {
  const _RagEvalSummary({
    required this.rightAnswers,
    required this.correctRefusals,
    required this.falseRefusals,
    required this.inventions,
    required this.details,
  });

  final int rightAnswers;
  final int correctRefusals;
  final int falseRefusals;
  final int inventions;
  final List<String> details;
}
