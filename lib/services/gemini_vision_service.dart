import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;


/// Preset extraction modes for Day 15 ("AI that sees" - Multimodal to JSON).
enum VisionExtractionMode {
  scene(
    label: 'Scene & Objects',
    description: 'Identify the subject, objects, colors, text, and mood.',
    prompt:
        'Analyze this image and extract structured information about what is visible.',
    responseSchema: {
      'type': 'OBJECT',
      'properties': {
        'title': {'type': 'STRING'},
        'summary': {'type': 'STRING'},
        'category': {'type': 'STRING'},
        'objects': {
          'type': 'ARRAY',
          'items': {'type': 'STRING'},
        },
        'dominantColors': {
          'type': 'ARRAY',
          'items': {'type': 'STRING'},
        },
        'detectedText': {'type': 'STRING'},
        'confidence': {'type': 'STRING'},
      },
      'required': [
        'title',
        'summary',
        'category',
        'objects',
        'dominantColors',
        'confidence',
      ],
    },
  ),
  receipt(
    label: 'Receipt',
    description: 'Extract merchant, date, currency, line items, and total.',
    prompt:
        'Extract structured receipt/expense details from this image. Use empty string or 0 if a field is not visible.',
    responseSchema: {
      'type': 'OBJECT',
      'properties': {
        'merchant': {'type': 'STRING'},
        'date': {'type': 'STRING'},
        'currency': {'type': 'STRING'},
        'subtotal': {'type': 'NUMBER'},
        'tax': {'type': 'NUMBER'},
        'total': {'type': 'NUMBER'},
        'paymentMethod': {'type': 'STRING'},
        'items': {
          'type': 'ARRAY',
          'items': {
            'type': 'OBJECT',
            'properties': {
              'name': {'type': 'STRING'},
              'quantity': {'type': 'INTEGER'},
              'price': {'type': 'NUMBER'},
            },
            'required': ['name', 'price'],
          },
        },
      },
      'required': ['merchant', 'currency', 'total', 'items'],
    },
  ),
  businessCard(
    label: 'Business Card',
    description: 'Extract name, role, company, email, phone, and website.',
    prompt:
        'Extract structured contact details from this business card or profile image. Use empty string if a field is missing.',
    responseSchema: {
      'type': 'OBJECT',
      'properties': {
        'fullName': {'type': 'STRING'},
        'jobTitle': {'type': 'STRING'},
        'company': {'type': 'STRING'},
        'email': {'type': 'STRING'},
        'phone': {'type': 'STRING'},
        'website': {'type': 'STRING'},
        'address': {'type': 'STRING'},
      },
      'required': ['fullName', 'jobTitle', 'company', 'email', 'phone'],
    },
  ),
  food(
    label: 'Food & Nutrition',
    description: 'Identify dish, ingredients, estimated calories, and tags.',
    prompt:
        'Identify the food or drink in this photo and estimate structured nutritional information.',
    responseSchema: {
      'type': 'OBJECT',
      'properties': {
        'dishName': {'type': 'STRING'},
        'cuisine': {'type': 'STRING'},
        'estimatedCalories': {'type': 'INTEGER'},
        'ingredients': {
          'type': 'ARRAY',
          'items': {'type': 'STRING'},
        },
        'dietaryTags': {
          'type': 'ARRAY',
          'items': {'type': 'STRING'},
        },
        'healthNote': {'type': 'STRING'},
      },
      'required': [
        'dishName',
        'estimatedCalories',
        'ingredients',
        'dietaryTags',
      ],
    },
  );

  const VisionExtractionMode({
    required this.label,
    required this.description,
    required this.prompt,
    required this.responseSchema,
  });

  final String label;
  final String description;
  final String prompt;
  final Map<String, dynamic> responseSchema;
}

/// Structured result returned by [GeminiVisionService].
class VisionAnalysisResult {
  const VisionAnalysisResult({
    required this.data,
    required this.rawJson,
    this.promptTokens,
    this.outputTokens,
  });

  final Map<String, dynamic> data;
  final String rawJson;
  final int? promptTokens;
  final int? outputTokens;
}

/// Exception thrown when the Gemini API call fails or is misconfigured.
class GeminiApiException implements Exception {
  const GeminiApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Calls the Gemini REST API with multimodal image input and JSON schema output.
class GeminiVisionService {
  GeminiVisionService({
    String? apiKey,
    http.Client? client,
    this.model = 'gemini-3.5-flash-lite',
  })  : apiKey = apiKey ?? const String.fromEnvironment('GEMINI_API_KEY'),
        _client = client ?? http.Client();

  final String apiKey;
  final http.Client _client;
  final String model;

  bool get hasApiKey => apiKey.trim().isNotEmpty;

  /// Sends [imageBytes] with [mimeType] to Gemini and returns structured JSON.
  Future<VisionAnalysisResult> analyzeImage({
    required Uint8List imageBytes,
    required String mimeType,
    required VisionExtractionMode mode,
  }) async {
    if (!hasApiKey) {
      throw const GeminiApiException(
        'Missing GEMINI_API_KEY. Run the app with '
        '--dart-define=GEMINI_API_KEY=your_key',
      );
    }

    final uri = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent',
    );

    final body = jsonEncode({
      'contents': [
        {
          'parts': [
            {'text': mode.prompt},
            {
              'inline_data': {
                'mime_type': mimeType,
                'data': base64Encode(imageBytes),
              },
            },
          ],
        },
      ],
      'generationConfig': {
        'responseMimeType': 'application/json',
        'responseSchema': mode.responseSchema,
        'temperature': 0.2,
      },
    });

    final response = await _client.post(
      uri,
      headers: {
        'Content-Type': 'application/json',
        'x-goog-api-key': apiKey,
      },
      body: body,
    );

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = decoded['error'] as Map<String, dynamic>?;
      final message = error?['message'] as String? ??
          'Gemini API request failed (${response.statusCode}).';
      throw GeminiApiException(message);
    }

    final candidates = decoded['candidates'] as List<dynamic>?;
    if (candidates == null || candidates.isEmpty) {
      throw const GeminiApiException('No response candidates returned by Gemini.');
    }

    final content =
        (candidates.first as Map<String, dynamic>)['content'] as Map<String, dynamic>?;
    final parts = content?['parts'] as List<dynamic>?;
    final rawText = (parts?.first as Map<String, dynamic>?)?['text'] as String?;

    if (rawText == null || rawText.trim().isEmpty) {
      throw const GeminiApiException('Gemini returned an empty response.');
    }

    final parsedData = jsonDecode(rawText) as Map<String, dynamic>;
    final prettyJson = const JsonEncoder.withIndent('  ').convert(parsedData);

    final usage = decoded['usageMetadata'] as Map<String, dynamic>?;

    return VisionAnalysisResult(
      data: parsedData,
      rawJson: prettyJson,
      promptTokens: usage?['promptTokenCount'] as int?,
      outputTokens: usage?['candidatesTokenCount'] as int?,
    );
  }

  /// Infers a standard image MIME type from a filename extension.
  static String inferMimeType(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.heic') || lower.endsWith('.heif')) return 'image/heic';
    return 'image/jpeg';
  }
}
