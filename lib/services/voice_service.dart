import 'package:flutter/services.dart';

import 'agent_loop_service.dart';

class VoiceException implements Exception {
  const VoiceException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Wraps Android SpeechRecognizer + TextToSpeech via MethodChannel.
class VoiceService {
  VoiceService({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('com.example.yaad/voice');

  final MethodChannel _channel;

  Future<String?> listen() async {
    try {
      return await _channel.invokeMethod<String>('listen');
    } on PlatformException catch (e) {
      throw VoiceException(e.message ?? 'Could not start speech recognition.');
    } on MissingPluginException {
      throw const VoiceException(
        'Voice plugin not loaded yet. Stop the app and run a full `flutter run` rebuild.',
      );
    }
  }

  Future<void> speak(String text) async {
    final clean = cleanForSpeech(text);
    if (clean.isEmpty) return;
    try {
      await _channel.invokeMethod<void>('speak', {'text': clean});
    } on MissingPluginException {
      // Safe no-op in non-Android tests.
    }
  }

  Future<void> stopSpeaking() async {
    try {
      await _channel.invokeMethod<void>('stopSpeaking');
    } on MissingPluginException {
      // Safe no-op in non-Android tests.
    }
  }

  /// Strips markdown symbols so TTS reads answers cleanly.
  static String cleanForSpeech(String text) {
    return text
        .replaceAll(RegExp(r'\*\*|\*|__|_|`'), '')
        .replaceAll(RegExp(r'^\s*[-•#]+\s*', multiLine: true), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String formatStepSpoken(AgentStep step) {
    return switch (step) {
      AnswerStep(:final text) => cleanForSpeech(text),
      StoppedStep(:final why) => 'I stopped. ${cleanForSpeech(why)}',
      _ => '',
    };
  }
}

/// Day 21 system prompt: Day 20 agent rules + voice output rules.
String buildVoiceAgentInstruction(List<String> facts, DateTime now) {
  final base = buildAgentSystemInstruction(facts, now);
  return '''
$base
Voice rules (you are heard, not read):
- Answer in one or two short sentences. No lists, no markdown, no symbols.
- Say dates and amounts the way people say them, like "Friday the eighteenth".
- Never accept a spoken yes for a change; the user must tap Allow on the phone.''';
}
