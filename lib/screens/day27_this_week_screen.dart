import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../services/generative_ui_service.dart';
import '../services/note_store.dart';
import '../services/task_store.dart';

class Day27ThisWeekScreen extends StatefulWidget {
  const Day27ThisWeekScreen({
    super.key,
    required this.generativeUiService,
    required this.notesRepo,
    required this.tasksRepo,
  });

  final GenerativeUiService generativeUiService;
  final NotesRepository notesRepo;
  final TasksRepository tasksRepo;

  @override
  State<Day27ThisWeekScreen> createState() => _Day27ThisWeekScreenState();
}

class _Day27ThisWeekScreenState extends State<Day27ThisWeekScreen> {
  final TextEditingController _controller = TextEditingController();
  bool _loading = false;
  GeneratedScreen? _screen;
  List<NoteRecord> _notes = const [];
  String? _fallbackReason;
  String? _lastRequest;

  static const List<(String label, String prompt)> _presets = [
    ('This week', 'What do I need to sort out this week?'),
    ('What to buy', 'What should I buy?'),
    ('Plan my Saturday', 'Plan my Saturday'),
  ];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _runRequest(String raw) async {
    final query = raw.trim();
    if (query.isEmpty || _loading) return;
    _controller.text = query;
    setState(() {
      _loading = true;
      _fallbackReason = null;
      _lastRequest = query;
    });

    List<NoteRecord> notes = const [];
    try {
      await widget.notesRepo.ensureSeeded();
      notes = await widget.notesRepo.list();
      final result = await widget.generativeUiService.designScreen(query, notes);
      if (!mounted) return;
      if (result.blocks.isEmpty) {
        setState(() {
          _notes = notes;
          _screen = null;
          _fallbackReason = 'Showing your notes instead';
          _loading = false;
        });
      } else {
        setState(() {
          _notes = notes;
          _screen = result;
          _loading = false;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _notes = notes;
        _screen = null;
        _fallbackReason = 'Showing your notes instead';
        _loading = false;
      });
    }
  }

  NoteRecord? _findNote(int id) {
    for (final n in _notes) {
      if (n.id == id) return n;
    }
    return null;
  }

  void _openNoteSheet(int noteId) {
    final note = _findNote(noteId);
    if (note == null) return;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(note.title, style: Theme.of(ctx).textTheme.titleLarge),
            if (note.createdAt.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                note.createdAt,
                style: Theme.of(ctx).textTheme.labelMedium,
              ),
            ],
            const SizedBox(height: 12),
            Text(note.text),
            if (note.todos.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'To-dos:\n${note.todos}',
                style: Theme.of(ctx).textTheme.bodyMedium,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _handleAction(ActionBlock action) async {
    final note = _findNote(action.noteId);
    final due = note == null ? null : extractDateFromNote(note);
    final isRemind = action.kind == UiActionKind.remindDayBefore;
    final title = isRemind
        ? 'Remind: ${note?.title ?? action.label}'
        : (note?.title ?? action.label);
    final promptText = isRemind
        ? 'Add a reminder for "${note?.title ?? action.label}"${due != null ? ' (due $due)' : ''}?'
        : 'Add task "$title" to your to-do list?';

    final allowed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Allow Yaad to act?'),
        content: Text(promptText),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Deny'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Allow'),
          ),
        ],
      ),
    );

    if (allowed != true || !mounted) return;
    final insertedId = await widget.tasksRepo.insert(
      TaskRecord(title: title, due: due),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          insertedId == -1 ? 'Already in your tasks: $title' : 'Added: $title',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Day 27 • This Week (Generative UI)'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _controller,
                    textInputAction: TextInputAction.send,
                    onSubmitted: _runRequest,
                    decoration: const InputDecoration(
                      hintText: 'What do you need?',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _loading ? null : () => _runRequest(_controller.text),
                  child: const Icon(Icons.auto_awesome),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: _presets.map((preset) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ActionChip(
                    label: Text(preset.$1),
                    onPressed: _loading ? null : () => _runRequest(preset.$2),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _buildBody(theme),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(ThemeData theme) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: const [
          _SkeletonCard(height: 28, widthFactor: 0.55),
          SizedBox(height: 12),
          _SkeletonCard(height: 84, widthFactor: 1.0),
          SizedBox(height: 12),
          _SkeletonCard(height: 84, widthFactor: 1.0),
        ],
      );
    }

    if (_fallbackReason != null) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: theme.colorScheme.surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                _fallbackReason!,
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (_notes.isEmpty)
            const Text('No saved notes yet. Add a note on Day 15 first.')
          else
            ..._notes.map(
              (n) => Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  title: Text(n.title),
                  subtitle: Text(
                    n.text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
        ],
      );
    }

    final screen = _screen;
    if (screen == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Tap a chip above or ask Yaad to design a screen from your notes.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    return AnimatedOpacity(
      opacity: 1.0,
      duration: const Duration(milliseconds: 220),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_lastRequest != null) ...[
            Text(
              _lastRequest!,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
          ],
          ...screen.blocks.map((block) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _renderBlock(theme, block),
              )),
          if (kDebugMode && screen.dropped > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '${screen.dropped} blocks dropped',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _renderBlock(ThemeData theme, UiBlock block) {
    switch (block) {
      case HeadingBlock():
        return Text(block.text, style: theme.textTheme.headlineSmall);
      case LineBlock():
        return Text(block.text, style: theme.textTheme.bodyLarge);
      case BillBlock():
        return Card(
          child: InkWell(
            onTap: () => _openNoteSheet(block.noteId),
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(block.label, style: theme.textTheme.titleMedium),
                        const SizedBox(height: 4),
                        Text(
                          block.due != null ? 'Due ${block.due}' : 'No due date',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  Text(
                    '₹${block.amount.toStringAsFixed(block.amount % 1 == 0 ? 0 : 2)}',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      case ChecklistBlock():
        return _ChecklistCard(block: block);
      case NoteLinkBlock():
        return Align(
          alignment: Alignment.centerLeft,
          child: ActionChip(
            avatar: const Icon(Icons.description_outlined, size: 18),
            label: Text(block.label),
            onPressed: () => _openNoteSheet(block.noteId),
          ),
        );
      case CountdownBlock():
        final badgeText = block.daysLeft < 0
            ? '${-block.daysLeft}d overdue'
            : block.daysLeft == 0
                ? 'Due today'
                : '${block.daysLeft}d left';
        return Card(
          color: theme.colorScheme.secondaryContainer,
          child: ListTile(
            onTap: () => _openNoteSheet(block.noteId),
            leading: const Icon(Icons.timer_outlined),
            title: Text(block.label),
            subtitle: Text('Target: ${block.dueDate}'),
            trailing: Chip(label: Text(badgeText)),
          ),
        );
      case ActionBlock():
        return Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.tonalIcon(
            onPressed: () => _handleAction(block),
            icon: Icon(
              block.kind == UiActionKind.remindDayBefore
                  ? Icons.notifications_active_outlined
                  : Icons.add_task,
            ),
            label: Text(block.label),
          ),
        );
    }
  }
}

class _ChecklistCard extends StatefulWidget {
  const _ChecklistCard({required this.block});
  final ChecklistBlock block;

  @override
  State<_ChecklistCard> createState() => _ChecklistCardState();
}

class _ChecklistCardState extends State<_ChecklistCard> {
  final Set<int> _checked = <int>{};

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.block.title,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            for (var i = 0; i < widget.block.items.length; i++)
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _checked.contains(i),
                title: Text(widget.block.items[i]),
                onChanged: (v) {
                  setState(() {
                    if (v == true) {
                      _checked.add(i);
                    } else {
                      _checked.remove(i);
                    }
                  });
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard({required this.height, required this.widthFactor});
  final double height;
  final double widthFactor;

  @override
  Widget build(BuildContext context) {
    return FractionallySizedBox(
      alignment: Alignment.centerLeft,
      widthFactor: widthFactor,
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
      ),
    );
  }
}
