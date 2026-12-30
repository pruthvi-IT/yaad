import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../services/gemini_vision_service.dart';

/// Day 15 ("AI that sees"): Multimodal photo-to-structured-JSON screen.
class Day15VisionScreen extends StatefulWidget {
  const Day15VisionScreen({
    super.key,
    this.service,
  });

  final GeminiVisionService? service;

  @override
  State<Day15VisionScreen> createState() => _Day15VisionScreenState();
}

class _Day15VisionScreenState extends State<Day15VisionScreen> {
  late final GeminiVisionService _service =
      widget.service ?? GeminiVisionService();
  final ImagePicker _picker = ImagePicker();

  VisionExtractionMode _mode = VisionExtractionMode.scene;
  Uint8List? _imageBytes;
  String _mimeType = 'image/jpeg';
  bool _isLoading = false;
  String? _error;
  VisionAnalysisResult? _result;

  Future<void> _pickImage(ImageSource source) async {
    try {
      final file = await _picker.pickImage(
        source: source,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (file == null) return;

      final bytes = await file.readAsBytes();
      setState(() {
        _imageBytes = bytes;
        _mimeType = GeminiVisionService.inferMimeType(file.path);
        _error = null;
        _result = null;
      });
    } on PlatformException catch (e) {
      setState(() {
        _error = e.message ?? 'Could not access image.';
      });
    }
  }

  Future<void> _analyze() async {
    final bytes = _imageBytes;
    if (bytes == null) return;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final result = await _service.analyzeImage(
        imageBytes: bytes,
        mimeType: _mimeType,
        mode: _mode,
      );
      if (!mounted) return;
      setState(() {
        _result = result;
      });
    } on GeminiApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Unexpected error: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  void _copyJson() {
    final raw = _result?.rawJson;
    if (raw == null) return;
    Clipboard.setData(ClipboardData(text: raw));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Structured JSON copied to clipboard')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Day 15 • AI That Sees'),
        centerTitle: false,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (!_service.hasApiKey) _MissingKeyBanner(colorScheme: colorScheme),
            Text(
              'Extraction Schema',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: VisionExtractionMode.values.map((mode) {
                return ChoiceChip(
                  label: Text(mode.label),
                  selected: _mode == mode,
                  onSelected: _isLoading
                      ? null
                      : (selected) {
                          if (!selected) return;
                          setState(() {
                            _mode = mode;
                            _result = null;
                          });
                        },
                );
              }).toList(),
            ),
            const SizedBox(height: 6),
            Text(
              _mode.description,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            _ImageInputCard(
              imageBytes: _imageBytes,
              isLoading: _isLoading,
              onCameraTap: () => _pickImage(ImageSource.camera),
              onGalleryTap: () => _pickImage(ImageSource.gallery),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: (_imageBytes != null && !_isLoading) ? _analyze : null,
              icon: _isLoading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.auto_awesome),
              label: Text(
                _isLoading ? 'Analyzing photo...' : 'Extract Structured Info',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 16),
              _ErrorBanner(message: _error!),
            ],
            if (_result != null) ...[
              const SizedBox(height: 20),
              _StructuredResultSection(
                result: _result!,
                onCopyJson: _copyJson,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MissingKeyBanner extends StatelessWidget {
  const _MissingKeyBanner({required this.colorScheme});

  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.key_off, color: colorScheme.onTertiaryContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'GEMINI_API_KEY is not set. Launch with:\n'
              'flutter run --dart-define=GEMINI_API_KEY=your_api_key',
              style: TextStyle(
                color: colorScheme.onTertiaryContainer,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ImageInputCard extends StatelessWidget {
  const _ImageInputCard({
    required this.imageBytes,
    required this.isLoading,
    required this.onCameraTap,
    required this.onGalleryTap,
  });

  final Uint8List? imageBytes;
  final bool isLoading;
  final VoidCallback onCameraTap;
  final VoidCallback onGalleryTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          if (imageBytes != null)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: Image.memory(
                imageBytes!,
                width: double.infinity,
                fit: BoxFit.cover,
              ),
            )
          else
            Container(
              height: 180,
              width: double.infinity,
              color: colorScheme.surfaceContainerHighest,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.add_a_photo_outlined,
                    size: 40,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Take a photo or pick one from gallery',
                    style: TextStyle(color: colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: isLoading ? null : onCameraTap,
                    icon: const Icon(Icons.camera_alt_outlined),
                    label: const Text('Camera'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: isLoading ? null : onGalleryTap,
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('Gallery'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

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
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, color: colorScheme.onErrorContainer),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: colorScheme.onErrorContainer),
            ),
          ),
        ],
      ),
    );
  }
}

class _StructuredResultSection extends StatelessWidget {
  const _StructuredResultSection({
    required this.result,
    required this.onCopyJson,
  });

  final VisionAnalysisResult result;
  final VoidCallback onCopyJson;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entries = result.data.entries.toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Structured Output',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (result.promptTokens != null || result.outputTokens != null)
              Text(
                'Tokens: ${result.promptTokens ?? 0} in / ${result.outputTokens ?? 0} out',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        ...entries.map((entry) => _FieldCard(name: entry.key, value: entry.value)),
        const SizedBox(height: 8),
        Card(
          child: ExpansionTile(
            title: const Text('Raw JSON'),
            trailing: IconButton(
              icon: const Icon(Icons.copy_all_outlined),
              tooltip: 'Copy JSON',
              onPressed: onCopyJson,
            ),
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: SelectableText(
                  result.rawJson,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FieldCard extends StatelessWidget {
  const _FieldCard({required this.name, required this.value});

  final String name;
  final dynamic value;

  String _formatLabel(String key) {
    final spaced = key.replaceAllMapped(
      RegExp(r'([a-z])([A-Z])'),
      (m) => '${m[1]} ${m[2]}',
    );
    return spaced[0].toUpperCase() + spaced.substring(1);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _formatLabel(name),
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            _buildValue(context, value),
          ],
        ),
      ),
    );
  }

  Widget _buildValue(BuildContext context, dynamic val) {
    if (val is List) {
      if (val.isEmpty) {
        return const Text('—');
      }
      if (val.first is Map) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: val.map((item) {
            final map = item as Map<String, dynamic>;
            final summary =
                map.entries.map((e) => '${e.key}: ${e.value}').join(' • ');
            return Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text('• $summary'),
            );
          }).toList(),
        );
      }
      return Wrap(
        spacing: 6,
        runSpacing: 6,
        children: val.map((item) => Chip(label: Text('$item'))).toList(),
      );
    }

    final text = val?.toString() ?? '';
    return Text(text.isEmpty ? '—' : text);
  }
}
