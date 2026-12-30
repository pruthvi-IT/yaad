import 'dart:async';

import 'package:flutter/material.dart';

import '../services/embedding_service.dart';
import '../services/note_index_service.dart';
import '../services/note_store.dart';

class Day17SearchScreen extends StatefulWidget {
  const Day17SearchScreen({
    super.key,
    this.indexService,
    this.autoInitialize = true,
    this.externalQueryNotifier,
  });

  final NoteIndexService? indexService;
  final bool autoInitialize;
  final ValueNotifier<String?>? externalQueryNotifier;

  @override
  State<Day17SearchScreen> createState() => _Day17SearchScreenState();
}

class _Day17SearchScreenState extends State<Day17SearchScreen> {
  late final NoteIndexService _index = widget.indexService ??
      NoteIndexService(
        notesRepo: SqliteNotesRepository(),
        chunksRepo: SqliteChunksRepository(),
        embedder: EmbeddingService(),
      );

  final _searchController = TextEditingController();
  Timer? _debounce;
  int _searchGeneration = 0;

  SearchMode _mode = SearchMode.both;
  bool _indexing = false;
  int _indexDone = 0;
  int _indexTotal = 0;
  String? _statusError;

  List<NoteRecord> _notes = [];
  Map<int, NoteRecord> _notesById = {};
  int _chunkCount = 0;
  int _chunkSize = 600;

  bool _searching = false;
  List<SearchHit> _hits = [];

  // Test My Search (Recall@5) state
  final List<Probe> _probes = List.of(NoteIndexService.defaultProbes);
  bool _evaluating = false;
  List<EvalResult> _evalResults = [];

  @override
  void initState() {
    super.initState();
    widget.externalQueryNotifier?.addListener(_onExternalQuery);
    if (widget.autoInitialize) {
      _initAndCatchUp();
    }
  }

  void _onExternalQuery() {
    final q = widget.externalQueryNotifier?.value;
    if (q != null && q.trim().isNotEmpty) {
      _searchController.text = q;
      _runSearch(q);
    }
  }

  @override
  void dispose() {
    widget.externalQueryNotifier?.removeListener(_onExternalQuery);
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _initAndCatchUp() async {
    setState(() {
      _indexing = true;
      _statusError = null;
    });
    try {
      await _index.notesRepo.ensureSeeded();
      await _loadNotesMetadata();
      await _index.catchUp(
        maxChars: _chunkSize,
        overlap: _chunkSize ~/ 6,
        onProgress: (done, total) {
          if (!mounted) return;
          setState(() {
            _indexDone = done;
            _indexTotal = total;
          });
        },
      );
      await _loadNotesMetadata();
    } catch (e) {
      if (!mounted) return;
      setState(() => _statusError = '$e');
    } finally {
      if (mounted) {
        setState(() => _indexing = false);
      }
    }
  }

  Future<void> _loadNotesMetadata() async {
    final notes = await _index.notesRepo.list();
    final chunks = await _index.chunksRepo.all();
    if (!mounted) return;
    setState(() {
      _notes = notes;
      _notesById = {
        for (final n in notes)
          if (n.id != null) n.id!: n,
      };
      _chunkCount = chunks.length;
    });
  }

  Future<void> _rebuildIndex() async {
    setState(() {
      _indexing = true;
      _indexDone = 0;
      _indexTotal = _notes.length;
      _statusError = null;
    });
    try {
      await _index.rebuildAll(
        maxChars: _chunkSize,
        overlap: _chunkSize ~/ 6,
        onProgress: (done, total) {
          if (!mounted) return;
          setState(() {
            _indexDone = done;
            _indexTotal = total;
          });
        },
      );
      await _loadNotesMetadata();
      if (_searchController.text.trim().isNotEmpty) {
        await _runSearch(_searchController.text);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _statusError = '$e');
    } finally {
      if (mounted) setState(() => _indexing = false);
    }
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      _runSearch(value);
    });
  }

  Future<void> _runSearch(String rawQuery) async {
    final query = rawQuery.trim();
    final gen = ++_searchGeneration;

    if (query.isEmpty) {
      setState(() {
        _searching = false;
        _hits = [];
      });
      return;
    }

    setState(() {
      _searching = true;
      _statusError = null;
    });

    try {
      final hits = await _index.runSearch(query, _mode, k: 5);
      if (!mounted || gen != _searchGeneration) return;
      setState(() => _hits = hits);
    } catch (e) {
      if (!mounted || gen != _searchGeneration) return;
      setState(() => _statusError = '$e');
    } finally {
      if (mounted && gen == _searchGeneration) {
        setState(() => _searching = false);
      }
    }
  }

  Future<void> _runEvaluation() async {
    setState(() {
      _evaluating = true;
      _statusError = null;
    });
    try {
      final results = <EvalResult>[];
      for (final mode in SearchMode.values) {
        results.add(await _index.evaluateProbes(_probes, mode));
      }
      if (!mounted) return;
      setState(() => _evalResults = results);
    } catch (e) {
      if (!mounted) return;
      setState(() => _statusError = '$e');
    } finally {
      if (mounted) setState(() => _evaluating = false);
    }
  }

  Future<void> _showAddNoteDialog() async {
    final titleCtrl = TextEditingController();
    final textCtrl = TextEditingController();
    final todosCtrl = TextEditingController();

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Note'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtrl,
                decoration: const InputDecoration(labelText: 'Title'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: textCtrl,
                decoration: const InputDecoration(labelText: 'Note text'),
                minLines: 2,
                maxLines: 4,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: todosCtrl,
                decoration: const InputDecoration(labelText: 'To-dos (optional)'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save & Index'),
          ),
        ],
      ),
    );

    if (saved == true && titleCtrl.text.trim().isNotEmpty) {
      final today = DateTime.now().toIso8601String().substring(0, 10);
      final id = await _index.notesRepo.insert(
        NoteRecord(
          title: titleCtrl.text.trim(),
          text: textCtrl.text.trim(),
          todos: todosCtrl.text.trim(),
          createdAt: today,
        ),
      );
      final inserted = await _index.notesRepo.byId(id);
      if (inserted != null) {
        setState(() => _indexing = true);
        try {
          await _index.addNote(
            inserted,
            maxChars: _chunkSize,
            overlap: _chunkSize ~/ 6,
          );
          await _loadNotesMetadata();
        } finally {
          if (mounted) setState(() => _indexing = false);
        }
      }
    }

    titleCtrl.dispose();
    textCtrl.dispose();
    todosCtrl.dispose();
  }

  Future<void> _showAddProbeDialog() async {
    if (_notes.isEmpty) return;
    final questionCtrl = TextEditingController();
    var selectedNoteId = _notes.first.id ?? 1;

    final added = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Add Test Question'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: questionCtrl,
                decoration: const InputDecoration(
                  labelText: 'Question',
                  hintText: 'e.g. when is my eye checkup?',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                initialValue: selectedNoteId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Expected Note'),
                items: _notes
                    .where((n) => n.id != null)
                    .map(
                      (n) => DropdownMenuItem(
                        value: n.id!,
                        child: Text(n.title, overflow: TextOverflow.ellipsis),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) setLocal(() => selectedNoteId = v);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );

    if (added == true && questionCtrl.text.trim().isNotEmpty) {
      setState(() {
        _probes.add(
          Probe(question: questionCtrl.text.trim(), noteId: selectedNoteId),
        );
      });
    }
    questionCtrl.dispose();
  }

  void _openNoteDetail(NoteRecord note) {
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
              const SizedBox(height: 8),
              Text(note.text),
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

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Day 17 • Search by Meaning'),
          actions: [
            IconButton(
              icon: const Icon(Icons.note_add_outlined),
              tooltip: 'Add Note',
              onPressed: _showAddNoteDialog,
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Search'),
              Tab(text: 'Test My Search'),
            ],
          ),
        ),
        body: Column(
          children: [
            if (_indexing)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _indexTotal > 0
                          ? 'Indexing your notes… ($_indexDone/$_indexTotal)'
                          : 'Indexing your notes…',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 4),
                    LinearProgressIndicator(
                      value: _indexTotal > 0 ? _indexDone / _indexTotal : null,
                    ),
                  ],
                ),
              ),
            if (_statusError != null)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _statusError!,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onErrorContainer,
                  ),
                ),
              ),
            Expanded(
              child: TabBarView(
                children: [
                  _buildSearchTab(context),
                  _buildTestTab(context),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchTab(BuildContext context) {
    final query = _searchController.text.trim();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          controller: _searchController,
          onChanged: _onQueryChanged,
          decoration: InputDecoration(
            hintText: 'Search notes by meaning or words...',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: query.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      _searchController.clear();
                      _runSearch('');
                    },
                  )
                : null,
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Wrap(
              spacing: 8,
              children: SearchMode.values.map((m) {
                return ChoiceChip(
                  label: Text(m.label),
                  selected: _mode == m,
                  onSelected: (selected) {
                    if (!selected) return;
                    setState(() => _mode = m);
                    if (query.isNotEmpty) _runSearch(query);
                  },
                );
              }).toList(),
            ),
            const Spacer(),
            Text(
              '${_notes.length} notes · $_chunkCount chunks',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_searching) const LinearProgressIndicator(),
        if (query.isEmpty) ...[
          const SizedBox(height: 8),
          Text(
            'Try searching:',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              'doctor visit',
              'BESCOM 4471',
              'that power bill',
              'medicine for mom',
              'flight PNR',
            ].map((sample) {
              return ActionChip(
                label: Text(sample),
                onPressed: () {
                  _searchController.text = sample;
                  _runSearch(sample);
                },
              );
            }).toList(),
          ),
        ] else if (!_searching && _hits.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: Text('Nothing close to that. Try other words.'),
            ),
          )
        else
          ..._hits.map((hit) {
            final note = _notesById[hit.noteId];
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: note != null ? () => _openNoteDetail(note) : null,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              note?.title ?? 'Note #${hit.noteId}',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                          if (note != null)
                            Text(
                              note.createdAt,
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        hit.text,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'meaning ${hit.cosine.toStringAsFixed(2)} · ${hit.words} words',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: Theme.of(context).colorScheme.primary,
                            ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildTestTab(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Chunk Size Experiment',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Wrap(
                      spacing: 8,
                      children: [200, 600, 1500].map((size) {
                        return ChoiceChip(
                          label: Text('$size'),
                          selected: _chunkSize == size,
                          onSelected: _indexing
                              ? null
                              : (s) {
                                  if (s) setState(() => _chunkSize = size);
                                },
                        );
                      }).toList(),
                    ),
                    const Spacer(),
                    OutlinedButton(
                      onPressed: _indexing ? null : _rebuildIndex,
                      child: const Text('Rebuild Index'),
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
              child: FilledButton.icon(
                onPressed: (_evaluating || _indexing) ? null : _runEvaluation,
                icon: _evaluating
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.assessment_outlined),
                label: Text(
                  _evaluating
                      ? 'Running Recall@5...'
                      : 'Run Recall@5 (${_probes.length} questions)',
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.outlined(
              icon: const Icon(Icons.add),
              tooltip: 'Add test question',
              onPressed: _showAddProbeDialog,
            ),
          ],
        ),
        if (_evalResults.isNotEmpty) ...[
          const SizedBox(height: 16),
          Card(
            child: DataTable(
              columnSpacing: 18,
              columns: const [
                DataColumn(label: Text('Mode')),
                DataColumn(label: Text('Recall@5')),
                DataColumn(label: Text('Avg ms')),
              ],
              rows: _evalResults.map((r) {
                return DataRow(
                  cells: [
                    DataCell(Text(r.mode.label)),
                    DataCell(
                      Text(
                        '${r.foundCount}/${r.totalCount} (${r.recallAt5.toStringAsFixed(2)})',
                      ),
                    ),
                    DataCell(Text('${r.avgMs.toStringAsFixed(0)} ms')),
                  ],
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 12),
          ..._evalResults.where((r) => r.failedProbes.isNotEmpty).map(
                (r) => Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Missed by ${r.mode.label}:',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        const SizedBox(height: 6),
                        ...r.failedProbes.map(
                          (p) => Text(
                            '• "${p.question}" → expected: ${_notesById[p.noteId]?.title ?? '#${p.noteId}'}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
        ],
        const SizedBox(height: 12),
        Text(
          'Test Questions (${_probes.length})',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 6),
        ..._probes.map(
          (p) => ListTile(
            dense: true,
            title: Text(p.question),
            subtitle: Text(
              'Expected: ${_notesById[p.noteId]?.title ?? 'Note #${p.noteId}'}',
            ),
          ),
        ),
      ],
    );
  }
}
