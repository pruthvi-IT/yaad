import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'embedding_math.dart';

enum EmbeddingBackend {
  auto('Auto'),
  onDevice('On-Device (Offline)'),
  cloud('Gemini Cloud');

  const EmbeddingBackend(this.label);
  final String label;
}

enum EmbedTaskType {
  similarity,
  query,
  document,
}

class DeviceModelStatus {
  const DeviceModelStatus({
    required this.available,
    this.modelPath,
    this.expectedDir,
  });

  final bool available;
  final String? modelPath;
  final String? expectedDir;
}

class EmbeddingResult {
  const EmbeddingResult({
    required this.vector,
    required this.modelId,
    required this.usedOnDevice,
  });

  final List<double> vector;
  final String modelId;
  final bool usedOnDevice;
}

class EmbeddingException implements Exception {
  const EmbeddingException(this.message);
  final String message;

  @override
  String toString() => message;
}

class TestPair {
  const TestPair({
    required this.a,
    required this.b,
    required this.same,
  });

  final String a;
  final String b;
  final bool same;
}

class ScoredPair {
  const ScoredPair({
    required this.pair,
    required this.score,
  });

  final TestPair pair;
  final double score;
}

class NoteItem {
  const NoteItem({
    required this.id,
    required this.title,
    required this.text,
  });

  final String id;
  final String title;
  final String text;

  String get shortText {
    final combined = '$title. $text'.trim();
    return combined.length > 1000 ? combined.substring(0, 1000) : combined;
  }
}

class SimilarNoteMatch {
  const SimilarNoteMatch({
    required this.note,
    required this.score,
  });

  final NoteItem note;
  final double score;
}

/// Hybrid embedding service: uses on-device LiteRT-LM (EmbeddingGemma 2) when
/// available, with optional fallback to the Gemini Embeddings REST API.
class EmbeddingService {
  EmbeddingService({
    String? apiKey,
    http.Client? client,
    MethodChannel? channel,
    this.cloudModel = 'gemini-embedding-001',
  })  : apiKey = apiKey ?? const String.fromEnvironment('GEMINI_API_KEY'),
        _client = client ?? http.Client(),
        _channel = channel ?? const MethodChannel('com.example.yaad/embedder');

  final String apiKey;
  final http.Client _client;
  final MethodChannel _channel;
  final String cloudModel;

  bool get hasApiKey => apiKey.trim().isNotEmpty;

  Future<DeviceModelStatus> checkDeviceModel() async {
    try {
      final raw =
          await _channel.invokeMapMethod<String, dynamic>('isModelAvailable');
      if (raw == null) {
        return const DeviceModelStatus(available: false);
      }
      return DeviceModelStatus(
        available: raw['available'] == true,
        modelPath: raw['modelPath'] as String?,
        expectedDir: raw['expectedDir'] as String?,
      );
    } on MissingPluginException {
      return const DeviceModelStatus(available: false);
    } on PlatformException {
      return const DeviceModelStatus(available: false);
    }
  }

  Future<EmbeddingResult> forSimilarity(
    String text, {
    EmbeddingBackend backend = EmbeddingBackend.auto,
  }) =>
      embed(text, task: EmbedTaskType.similarity, backend: backend);

  Future<EmbeddingResult> forQuery(
    String text, {
    EmbeddingBackend backend = EmbeddingBackend.auto,
  }) =>
      embed(text, task: EmbedTaskType.query, backend: backend);

  Future<EmbeddingResult> forDocument(
    String title,
    String text, {
    EmbeddingBackend backend = EmbeddingBackend.auto,
  }) =>
      embed(
        text,
        title: title,
        task: EmbedTaskType.document,
        backend: backend,
      );

  Future<EmbeddingResult> embed(
    String text, {
    EmbedTaskType task = EmbedTaskType.similarity,
    String title = '',
    EmbeddingBackend backend = EmbeddingBackend.auto,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw const EmbeddingException('Enter some text to embed.');
    }

    if (backend == EmbeddingBackend.onDevice) {
      return _embedOnDevice(trimmed, task: task, title: title);
    }

    if (backend == EmbeddingBackend.auto) {
      final status = await checkDeviceModel();
      if (status.available) {
        return _embedOnDevice(trimmed, task: task, title: title);
      }
    }

    return _embedCloud(trimmed, task: task, title: title);
  }

  Future<EmbeddingResult> _embedOnDevice(
    String text, {
    required EmbedTaskType task,
    required String title,
  }) async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('embed', {
        'mode': task.name,
        'text': text,
        'title': title,
      });
      final rawVec = (res?['vector'] as List<dynamic>?) ?? const [];
      final vec = rawVec.map((e) => (e as num).toDouble()).toList();
      final modelId = res?['modelId'] as String? ?? 'litertlm-local';
      return EmbeddingResult(
        vector: normalize(vec),
        modelId: modelId,
        usedOnDevice: true,
      );
    } on PlatformException catch (e) {
      throw EmbeddingException(
        e.message ?? 'On-device embedding failed (${e.code}).',
      );
    } on MissingPluginException {
      throw const EmbeddingException(
        'On-device LiteRT-LM is only available on Android.',
      );
    }
  }

  Future<EmbeddingResult> _embedCloud(
    String text, {
    required EmbedTaskType task,
    required String title,
  }) async {
    if (!hasApiKey) {
      throw const EmbeddingException(
        'No on-device .litertlm model found and GEMINI_API_KEY is not set. '
        'Push the model via adb or pass --dart-define=GEMINI_API_KEY=your_key.',
      );
    }

    final uri = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/$cloudModel:embedContent',
    );

    final taskType = switch (task) {
      EmbedTaskType.similarity => 'SEMANTIC_SIMILARITY',
      EmbedTaskType.query => 'RETRIEVAL_QUERY',
      EmbedTaskType.document => 'RETRIEVAL_DOCUMENT',
    };

    final payload = <String, dynamic>{
      'model': 'models/$cloudModel',
      'content': {
        'parts': [
          {'text': text},
        ],
      },
      'taskType': taskType,
      if (task == EmbedTaskType.document && title.trim().isNotEmpty)
        'title': title.trim(),
    };

    final response = await _client.post(
      uri,
      headers: {
        'Content-Type': 'application/json',
        'x-goog-api-key': apiKey,
      },
      body: jsonEncode(payload),
    );

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = decoded['error'] as Map<String, dynamic>?;
      throw EmbeddingException(
        error?['message'] as String? ??
            'Gemini Embeddings API failed (${response.statusCode}).',
      );
    }

    final embedding = decoded['embedding'] as Map<String, dynamic>?;
    final values = embedding?['values'] as List<dynamic>?;
    if (values == null || values.isEmpty) {
      throw const EmbeddingException('Gemini returned an empty embedding.');
    }

    final vec = values.map((e) => (e as num).toDouble()).toList();
    return EmbeddingResult(
      vector: normalize(vec),
      modelId: cloudModel,
      usedOnDevice: false,
    );
  }

  Future<List<ScoredPair>> scorePairs(
    List<TestPair> pairs, {
    EmbeddingBackend backend = EmbeddingBackend.auto,
  }) async {
    final results = <ScoredPair>[];
    for (final pair in pairs) {
      final a = await forSimilarity(pair.a, backend: backend);
      final b = await forSimilarity(pair.b, backend: backend);
      results.add(ScoredPair(pair: pair, score: dot(a.vector, b.vector)));
    }
    results.sort((x, y) => y.score.compareTo(x.score));
    return results;
  }

  Future<List<SimilarNoteMatch>> similarNotes(
    NoteItem target,
    List<NoteItem> all, {
    EmbeddingBackend backend = EmbeddingBackend.auto,
    int limitCount = 3,
  }) async {
    final targetVec = await forSimilarity(target.shortText, backend: backend);
    final matches = <SimilarNoteMatch>[];
    for (final note in all) {
      if (note.id == target.id) continue;
      final vec = await forSimilarity(note.shortText, backend: backend);
      matches.add(
        SimilarNoteMatch(
          note: note,
          score: dot(targetVec.vector, vec.vector),
        ),
      );
    }
    matches.sort((a, b) => b.score.compareTo(a.score));
    return matches.take(limitCount).toList();
  }

  static const List<TestPair> defaultTestPairs = [
    TestPair(
      a: 'Dentist at 5 on Friday',
      b: 'Doctor visit this week',
      same: true,
    ),
    TestPair(
      a: 'Electricity bill due on the 18th',
      b: 'Pay for the power before Friday',
      same: true,
    ),
    TestPair(
      a: 'Buy milk and eggs',
      b: 'Grocery list',
      same: true,
    ),
    TestPair(
      a: 'Mummy ki dawai laani hai',
      b: "Buy Mom's medicine",
      same: true,
    ),
    TestPair(
      a: 'Dentist at 5 on Friday',
      b: 'Grocery list',
      same: false,
    ),
    TestPair(
      a: 'Electricity bill due on the 18th',
      b: "Riya's wedding is on Friday",
      same: false,
    ),
    TestPair(
      a: 'Buy milk and eggs',
      b: 'Fix the login crash',
      same: false,
    ),
    TestPair(
      a: 'Mummy ki dawai laani hai',
      b: 'Electricity bill due on the 18th',
      same: false,
    ),
    TestPair(
      a: 'Pay the rent',
      b: "Don't pay the rent",
      same: false,
    ),
  ];

  static const List<NoteItem> sampleNotes = [
    NoteItem(
      id: '1',
      title: 'Dentist appointment',
      text: 'Dentist at 5 on Friday at Smile Care Clinic.',
    ),
    NoteItem(
      id: '2',
      title: 'Doctor checkup',
      text: 'Annual health visit with Dr. Mehta this week.',
    ),
    NoteItem(
      id: '3',
      title: 'Power bill',
      text: 'Electricity bill due on the 18th, pay before Friday.',
    ),
    NoteItem(
      id: '4',
      title: 'Weekly groceries',
      text: 'Buy milk, eggs, bread, and fresh vegetables.',
    ),
    NoteItem(
      id: '5',
      title: "Mom's pharmacy",
      text: 'Mummy ki dawai laani hai from Apollo Pharmacy.',
    ),
    NoteItem(
      id: '6',
      title: 'App bug',
      text: 'Fix the login crash when OAuth token expires.',
    ),
  ];
}
