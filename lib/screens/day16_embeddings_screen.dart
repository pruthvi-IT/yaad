import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/embedding_math.dart';
import '../services/embedding_service.dart';

class Day16EmbeddingsScreen extends StatefulWidget {
  const Day16EmbeddingsScreen({
    super.key,
    this.service,
  });

  final EmbeddingService? service;

  @override
  State<Day16EmbeddingsScreen> createState() => _Day16EmbeddingsScreenState();
}

class _Day16EmbeddingsScreenState extends State<Day16EmbeddingsScreen> {
  late final EmbeddingService _service = widget.service ?? EmbeddingService();

  EmbeddingBackend _backend = EmbeddingBackend.auto;
  DeviceModelStatus _deviceStatus = const DeviceModelStatus(available: false);

  // Meaning Lab state
  final _textAController = TextEditingController(text: 'Dentist at 5 on Friday');
  final _textBController = TextEditingController(text: 'Doctor visit this week');
  bool _comparing = false;
  double? _lastScore;
  bool? _lastUsedOnDevice;
  String? _labError;
  final List<_LabHistoryItem> _history = [];

  // Test Pairs state
  bool _runningPairs = false;
  List<ScoredPair> _scoredPairs = [];
  String? _pairsError;

  // Similar Notes state
  NoteItem _selectedNote = EmbeddingService.sampleNotes.first;
  double _limit = 0.65;
  bool _loadingSimilar = false;
  List<SimilarNoteMatch> _similarMatches = [];
  String? _notesError;

  @override
  void initState() {
    super.initState();
    _refreshDeviceStatus();
  }

  @override
  void dispose() {
    _textAController.dispose();
    _textBController.dispose();
    super.dispose();
  }

  Future<void> _refreshDeviceStatus() async {
    final status = await _service.checkDeviceModel();
    if (!mounted) return;
    setState(() {
      _deviceStatus = status;
    });
  }

  Future<void> _compareTexts() async {
    setState(() {
      _comparing = true;
      _labError = null;
    });

    try {
      final resA = await _service.forSimilarity(
        _textAController.text,
        backend: _backend,
      );
      final resB = await _service.forSimilarity(
        _textBController.text,
        backend: _backend,
      );
      final score = dot(resA.vector, resB.vector);
      if (!mounted) return;
      setState(() {
        _lastScore = score;
        _lastUsedOnDevice = resA.usedOnDevice;
        _history.add(
          _LabHistoryItem(
            a: _textAController.text.trim(),
            b: _textBController.text.trim(),
            score: score,
            sameMeaning: score >= _limit,
          ),
        );
        _history.sort((x, y) => y.score.compareTo(x.score));
      });
    } on EmbeddingException catch (e) {
      if (!mounted) return;
      setState(() => _labError = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _labError = 'Error: $e');
    } finally {
      if (mounted) setState(() => _comparing = false);
    }
  }

  Future<void> _runTestPairs() async {
    setState(() {
      _runningPairs = true;
      _pairsError = null;
    });
    try {
      final scored = await _service.scorePairs(
        EmbeddingService.defaultTestPairs,
        backend: _backend,
      );
      if (!mounted) return;
      setState(() => _scoredPairs = scored);
    } on EmbeddingException catch (e) {
      if (!mounted) return;
      setState(() => _pairsError = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _pairsError = 'Error: $e');
    } finally {
      if (mounted) setState(() => _runningPairs = false);
    }
  }

  Future<void> _findSimilarNotes(NoteItem note) async {
    setState(() {
      _selectedNote = note;
      _loadingSimilar = true;
      _notesError = null;
    });
    try {
      final matches = await _service.similarNotes(
        note,
        EmbeddingService.sampleNotes,
        backend: _backend,
      );
      if (!mounted) return;
      setState(() => _similarMatches = matches);
    } on EmbeddingException catch (e) {
      if (!mounted) return;
      setState(() => _notesError = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _notesError = 'Error: $e');
    } finally {
      if (mounted) setState(() => _loadingSimilar = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Day 16 • Meaning as Numbers'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Meaning Lab'),
              Tab(text: 'Test Pairs'),
              Tab(text: 'Similar Notes'),
            ],
          ),
        ),
        body: Column(
          children: [
            _BackendStatusBar(
              backend: _backend,
              deviceStatus: _deviceStatus,
              hasApiKey: _service.hasApiKey,
              onBackendChanged: (b) => setState(() => _backend = b),
              onRefresh: _refreshDeviceStatus,
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _buildMeaningLabTab(context),
                  _buildTestPairsTab(context),
                  _buildSimilarNotesTab(context),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMeaningLabTab(BuildContext context) {
    final sameScores =
        _history.where((h) => h.sameMeaning).map((h) => h.score).toList();
    final diffScores =
        _history.where((h) => !h.sameMeaning).map((h) => h.score).toList();
    final lowestSame =
        sameScores.isEmpty ? null : sameScores.reduce((a, b) => a < b ? a : b);
    final highestDiff =
        diffScores.isEmpty ? null : diffScores.reduce((a, b) => a > b ? a : b);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          controller: _textAController,
          decoration: const InputDecoration(
            labelText: 'Sentence A',
            border: OutlineInputBorder(),
          ),
          minLines: 1,
          maxLines: 3,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _textBController,
          decoration: const InputDecoration(
            labelText: 'Sentence B',
            border: OutlineInputBorder(),
          ),
          minLines: 1,
          maxLines: 3,
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _comparing ? null : _compareTexts,
          icon: _comparing
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.compare_arrows),
          label: Text(_comparing ? 'Computing embeddings...' : 'Compare'),
        ),
        if (_labError != null) ...[
          const SizedBox(height: 12),
          _ErrorBox(message: _labError!),
        ],
        if (_lastScore != null) ...[
          const SizedBox(height: 16),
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
                        'Cosine Similarity',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Text(
                        _lastScore!.toStringAsFixed(2),
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: _lastScore!.clamp(0.0, 1.0),
                      minHeight: 10,
                    ),
                  ),
                  if (_lastUsedOnDevice != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _lastUsedOnDevice!
                          ? 'Computed offline via LiteRT-LM'
                          : 'Computed via Gemini Cloud Embeddings',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
        if (_history.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Compared Pairs (highest first)',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          ..._history.map(
            (item) => Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                title: Text('${item.a}\n↔ ${item.b}'),
                subtitle: Text('Score: ${item.score.toStringAsFixed(2)}'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Same', style: TextStyle(fontSize: 12)),
                    const SizedBox(width: 4),
                    Switch(
                      value: item.sameMeaning,
                      onChanged: (v) => setState(() => item.sameMeaning = v),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Card(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _StatColumn(
                    label: 'Lowest SAME',
                    value: lowestSame?.toStringAsFixed(2) ?? '—',
                  ),
                  _StatColumn(
                    label: 'Highest diff',
                    value: highestDiff?.toStringAsFixed(2) ?? '—',
                  ),
                  _StatColumn(
                    label: 'Midpoint',
                    value: (lowestSame != null && highestDiff != null)
                        ? ((lowestSame + highestDiff) / 2).toStringAsFixed(2)
                        : '—',
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildTestPairsTab(BuildContext context) {
    final sameScores = _scoredPairs
        .where((s) => s.pair.same)
        .map((s) => s.score)
        .toList();
    final diffScores = _scoredPairs
        .where((s) => !s.pair.same)
        .map((s) => s.score)
        .toList();
    final lowestSame =
        sameScores.isEmpty ? null : sameScores.reduce((a, b) => a < b ? a : b);
    final highestDiff =
        diffScores.isEmpty ? null : diffScores.reduce((a, b) => a > b ? a : b);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        FilledButton.icon(
          onPressed: _runningPairs ? null : _runTestPairs,
          icon: _runningPairs
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.play_arrow),
          label: Text(
            _runningPairs
                ? 'Scoring ${EmbeddingService.defaultTestPairs.length} pairs...'
                : 'Run scorePairs (${EmbeddingService.defaultTestPairs.length} pairs)',
          ),
        ),
        if (_pairsError != null) ...[
          const SizedBox(height: 12),
          _ErrorBox(message: _pairsError!),
        ],
        if (_scoredPairs.isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _StatColumn(
                    label: 'Lowest SAME',
                    value: lowestSame?.toStringAsFixed(2) ?? '—',
                  ),
                  _StatColumn(
                    label: 'Highest diff',
                    value: highestDiff?.toStringAsFixed(2) ?? '—',
                  ),
                  _StatColumn(
                    label: 'Gap',
                    value: (lowestSame != null && highestDiff != null)
                        ? (lowestSame - highestDiff).toStringAsFixed(2)
                        : '—',
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          ..._scoredPairs.map(
            (item) => Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: CircleAvatar(
                  child: Text(
                    item.score.toStringAsFixed(2),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                title: Text(item.pair.a),
                subtitle: Text(item.pair.b),
                trailing: Chip(
                  label: Text(item.pair.same ? 'SAME' : 'diff'),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSimilarNotesTab(BuildContext context) {
    final visibleMatches =
        _similarMatches.where((m) => m.score >= _limit).toList();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Text('Threshold LIMIT: ${_limit.toStringAsFixed(2)}'),
            Expanded(
              child: Slider(
                value: _limit,
                min: 0.3,
                max: 0.95,
                divisions: 13,
                onChanged: (v) => setState(() => _limit = v),
              ),
            ),
          ],
        ),
        Text(
          'Tap a note to find its top 3 similar notes:',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        ...EmbeddingService.sampleNotes.map(
          (note) => Card(
            color: _selectedNote.id == note.id
                ? Theme.of(context).colorScheme.primaryContainer
                : null,
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              title: Text(note.title),
              subtitle: Text(note.text),
              trailing: const Icon(Icons.chevron_right),
              onTap: _loadingSimilar ? null : () => _findSimilarNotes(note),
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (_loadingSimilar)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Row(
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 12),
                Text('Embedding notes... (first call loads the model)'),
              ],
            ),
          ),
        if (_notesError != null) _ErrorBox(message: _notesError!),
        if (!_loadingSimilar && _similarMatches.isNotEmpty) ...[
          Text(
            'Similar to "${_selectedNote.title}" (>= ${_limit.toStringAsFixed(2)})',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          if (visibleMatches.isEmpty)
            const Text('No notes scored above your LIMIT.'),
          ...visibleMatches.map(
            (m) => Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                title: Text(m.note.title),
                subtitle: Text(m.note.text),
                trailing: Chip(
                  label: Text(m.score.toStringAsFixed(2)),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _BackendStatusBar extends StatelessWidget {
  const _BackendStatusBar({
    required this.backend,
    required this.deviceStatus,
    required this.hasApiKey,
    required this.onBackendChanged,
    required this.onRefresh,
  });

  final EmbeddingBackend backend;
  final DeviceModelStatus deviceStatus;
  final bool hasApiKey;
  final ValueChanged<EmbeddingBackend> onBackendChanged;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final adbCmd =
        'adb push embeddinggemma-2-text-270m.litertlm /sdcard/Android/data/com.example.yaad/files/';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      color: colorScheme.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: EmbeddingBackend.values.map((b) {
              return ChoiceChip(
                label: Text(b.label, style: const TextStyle(fontSize: 12)),
                selected: backend == b,
                onSelected: (selected) {
                  if (selected) onBackendChanged(b);
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 6),
          if (deviceStatus.available)
            Row(
              children: [
                Icon(Icons.offline_pin, size: 16, color: colorScheme.primary),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text(
                    'On-device .litertlm model ready (offline)',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ],
            )
          else
            Row(
              children: [
                Icon(
                  hasApiKey ? Icons.cloud_done_outlined : Icons.info_outline,
                  size: 16,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    hasApiKey
                        ? 'No .litertlm on device — using Gemini Cloud fallback.'
                        : 'Push model via adb or pass --dart-define=GEMINI_API_KEY.',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.copy, size: 16),
                  tooltip: 'Copy adb push command',
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: adbCmd));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Copied adb push command'),
                      ),
                    );
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.refresh, size: 16),
                  tooltip: 'Re-check model file',
                  onPressed: onRefresh,
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _StatColumn extends StatelessWidget {
  const _StatColumn({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(label, style: Theme.of(context).textTheme.labelSmall),
        const SizedBox(height: 4),
        Text(
          value,
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(fontWeight: FontWeight.bold),
        ),
      ],
    );
  }
}

class _ErrorBox extends StatelessWidget {
  const _ErrorBox({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        message,
        style: TextStyle(color: colorScheme.onErrorContainer),
      ),
    );
  }
}

class _LabHistoryItem {
  _LabHistoryItem({
    required this.a,
    required this.b,
    required this.score,
    required this.sameMeaning,
  });

  final String a;
  final String b;
  final double score;
  bool sameMeaning;
}
