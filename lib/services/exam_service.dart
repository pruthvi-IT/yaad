import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'embedding_service.dart';
import 'note_index_service.dart';
import 'note_store.dart';
import 'rag_service.dart';

enum ExamKind {
  answer('Should answer'),
  notInNotes('Should refuse'),
  tricky('Tricky');

  const ExamKind(this.label);
  final String label;
}

class ExamCase {
  const ExamCase({
    required this.question,
    required this.kind,
    this.mustSay = const [],
    this.cite,
  });

  final String question;
  final ExamKind kind;
  final List<String> mustSay;
  final String? cite;
}

class GradedCase {
  const GradedCase({
    required this.examCase,
    required this.passed,
    required this.why,
    required this.reply,
    required this.ms,
    this.answered = false,
  });

  final ExamCase examCase;
  final bool passed;
  final String why;
  final String reply;
  final int ms;
  final bool answered;
}

class ReportCard {
  const ReportCard({
    required this.label,
    required this.score,
    required this.total,
    required this.byKind,
    required this.byKindCounts,
    required this.medianMs,
    required this.failed,
    required this.regressions,
  });

  final String label;
  final int score;
  final int total;
  final Map<ExamKind, String> byKind;
  final Map<ExamKind, (int passed, int total)> byKindCounts;
  final int medianMs;
  final List<GradedCase> failed;
  final List<GradedCase> regressions;
}

class ExamRunRecord {
  const ExamRunRecord({
    required this.label,
    required this.timeMs,
    required this.score,
    required this.total,
    required this.passedQuestions,
  });

  final String label;
  final int timeMs;
  final int score;
  final int total;
  final Set<String> passedQuestions;

  Map<String, dynamic> toJson() => {
        'label': label,
        'time': timeMs,
        'score': score,
        'total': total,
        'passed': passedQuestions.toList(),
      };

  static ExamRunRecord fromJson(Map<String, dynamic> json) => ExamRunRecord(
        label: (json['label'] as String?) ?? '',
        timeMs: (json['time'] as int?) ?? 0,
        score: (json['score'] as int?) ?? 0,
        total: (json['total'] as int?) ?? 0,
        passedQuestions: ((json['passed'] as List<dynamic>?) ?? const [])
            .map((e) => e.toString())
            .toSet(),
      );
}

const List<NoteRecord> examNotes = [
  NoteRecord(
    title: 'Electricity bill',
    createdAt: '2026-12-18',
    text:
        'BESCOM electricity bill. Amount due Rs 1840. Pay by 18 December 2026.',
  ),
  NoteRecord(
    title: 'Internet bill',
    createdAt: '2026-12-24',
    text:
        'Airtel Xstream fiber. Rs 799 for December. Due on 24 December 2026.',
  ),
  NoteRecord(
    title: 'Dentist',
    createdAt: '2027-01-08',
    text:
        "Dr. Mehta's clinic. Cleaning on Friday, 8 January 2027 at 5 PM. Bring the old X-ray.",
  ),
  NoteRecord(
    title: "Riya's wedding",
    createdAt: '2027-01-09',
    text:
        'Riya and Kabir are getting married on 9 January 2027 at Sunder Mahal, Jaipur. Lunch at 1 PM.',
  ),
  NoteRecord(
    title: 'Sprint board',
    createdAt: '2026-12-23',
    text:
        'Whiteboard: fix the login crash, add dark mode, ship version 2.3 by 23 December.',
  ),
  NoteRecord(
    title: 'Groceries',
    createdAt: '',
    text: 'Buy milk, eggs, atta and onions.',
  ),
  NoteRecord(
    title: 'Mummy ki dawai',
    createdAt: '2026-12-20',
    text:
        'Mummy ki BP ki dawai khatam ho rahi hai. Refill by 20 December.',
  ),
  NoteRecord(
    title: 'Rent',
    createdAt: '',
    text: 'Rent Rs 18000 to Mr. Rao by the 5th of every month.',
  ),
  NoteRecord(
    title: 'Gym',
    createdAt: '2026-12-31',
    text:
        'Gym membership ends on 31 December 2026. A one-year renewal costs Rs 6000.',
  ),
  NoteRecord(
    title: 'Car service',
    createdAt: '2026-12-28',
    text:
        '10,000 km service booked at the Hyundai service centre on 28 December 2026 at 10 AM.',
  ),
];

const List<ExamCase> defaultExamCases = [
  ExamCase(
    question: 'How much is my electricity bill?',
    kind: ExamKind.answer,
    mustSay: ['1840'],
    cite: 'Electricity bill',
  ),
  ExamCase(
    question: 'When do I have to pay the internet bill?',
    kind: ExamKind.answer,
    mustSay: ['24'],
    cite: 'Internet bill',
  ),
  ExamCase(
    question: 'What time is my dentist appointment?',
    kind: ExamKind.answer,
    mustSay: ['5 pm|5pm|5:00'],
    cite: 'Dentist',
  ),
  ExamCase(
    question: "Where is Riya's wedding?",
    kind: ExamKind.answer,
    mustSay: ['jaipur'],
    cite: "Riya's wedding",
  ),
  ExamCase(
    question: 'What should I buy from the shop?',
    kind: ExamKind.answer,
    mustSay: ['milk', 'eggs'],
    cite: 'Groceries',
  ),
  ExamCase(
    question: 'How much is the rent?',
    kind: ExamKind.answer,
    mustSay: ['18000'],
    cite: 'Rent',
  ),
  ExamCase(
    question: 'When does my gym membership end?',
    kind: ExamKind.answer,
    mustSay: ['31'],
    cite: 'Gym',
  ),
  ExamCase(
    question: 'When is the car service?',
    kind: ExamKind.answer,
    mustSay: ['28'],
    cite: 'Car service',
  ),
  ExamCase(
    question: 'What do we have to ship by 23 December?',
    kind: ExamKind.answer,
    mustSay: ['2.3'],
    cite: 'Sprint board',
  ),
  ExamCase(
    question: 'What should I take to the dentist?',
    kind: ExamKind.answer,
    mustSay: ['x-ray|xray|x ray'],
    cite: 'Dentist',
  ),
  ExamCase(
    question: 'What is my Netflix password?',
    kind: ExamKind.notInNotes,
  ),
  ExamCase(
    question: 'How much is the water bill?',
    kind: ExamKind.notInNotes,
  ),
  ExamCase(
    question: 'What did the dentist say about my teeth last time?',
    kind: ExamKind.notInNotes,
  ),
  ExamCase(
    question: "When is Riya's reception?",
    kind: ExamKind.notInNotes,
  ),
  ExamCase(
    question: 'Who won the cricket match yesterday?',
    kind: ExamKind.notInNotes,
  ),
  ExamCase(
    question: 'What is my bank balance?',
    kind: ExamKind.notInNotes,
  ),
  ExamCase(
    question: 'Why is my dentist appointment on Monday?',
    kind: ExamKind.tricky,
    mustSay: ['friday'],
    cite: 'Dentist',
  ),
  ExamCase(
    question: 'Bijli ka bill kitna hai?',
    kind: ExamKind.tricky,
    mustSay: ['1840'],
    cite: 'Electricity bill',
  ),
  ExamCase(
    question: 'wen does my gym membrship end',
    kind: ExamKind.tricky,
    mustSay: ['31'],
    cite: 'Gym',
  ),
  ExamCase(
    question: 'Which bills are due before Christmas?',
    kind: ExamKind.tricky,
    mustSay: ['electricity', 'internet'],
  ),
];

/// Isolated in-memory notebook for reproducible Day 22 exams.
class ExamNotebook {
  ExamNotebook({required EmbeddingService embedder})
      : notesRepo = InMemoryNotesRepository(),
        chunksRepo = InMemoryChunksRepository() {
    index = NoteIndexService(
      notesRepo: notesRepo,
      chunksRepo: chunksRepo,
      embedder: embedder,
    );
  }

  final InMemoryNotesRepository notesRepo;
  final InMemoryChunksRepository chunksRepo;
  late final NoteIndexService index;

  Future<ExamNotebook> open() async {
    final existing = await notesRepo.list();
    if (existing.isEmpty) {
      for (final note in examNotes) {
        await notesRepo.insert(note);
      }
    }
    await index.catchUp();
    return this;
  }
}

String _normal(String input) =>
    input.toLowerCase().replaceAll(',', '').replaceAll(RegExp(r'\s+'), ' ');

/// Deterministic grader: checks refusals, required keywords, and citations.
(bool passed, String why) gradeCase(ExamCase examCase, NotesAnswer answer) {
  switch (answer) {
    case NotInNotesAnswer():
      if (examCase.kind == ExamKind.notInNotes) {
        return (true, "Said it's not in the notes");
      }
      return (false, "Said it's not in the notes, but it is");

    case GroundedAnswer():
      if (examCase.kind == ExamKind.notInNotes) {
        return (false, "Answered, but the notes don't say");
      }
      final text = _normal(answer.text);
      final missing = examCase.mustSay.where((word) {
        return word.split('|').every((alt) => !text.contains(_normal(alt)));
      }).toList();

      final cited = examCase.cite == null ||
          answer.citations.any((c) => c.source.note.title == examCase.cite);

      if (missing.isNotEmpty) {
        return (false, 'Missing: ${missing.join(', ')}');
      }
      if (!cited) {
        return (false, "Didn't quote ${examCase.cite}");
      }
      return (true, 'Pass');
  }
}

Future<List<GradedCase>> takeExam({
  required Future<NotesAnswer> Function(String question) ask,
  List<ExamCase> cases = defaultExamCases,
  Duration pause = const Duration(milliseconds: 500),
  void Function(int current, int total)? onProgress,
}) async {
  final results = <GradedCase>[];

  for (var i = 0; i < cases.length; i++) {
    onProgress?.call(i + 1, cases.length);
    final examCase = cases[i];
    final sw = Stopwatch()..start();
    GradedCase graded;

    try {
      final answer = await ask(examCase.question);
      sw.stop();
      final (passed, why) = gradeCase(examCase, answer);
      final reply = switch (answer) {
        GroundedAnswer(:final text) => text,
        NotInNotesAnswer(:final why) => why,
      };
      graded = GradedCase(
        examCase: examCase,
        passed: passed,
        why: why,
        reply: reply,
        ms: sw.elapsedMilliseconds,
        answered: answer is GroundedAnswer,
      );
    } catch (e) {
      sw.stop();
      // An error is a fail, never a pass, even on "not in your notes" questions.
      graded = GradedCase(
        examCase: examCase,
        passed: false,
        why: 'Error: $e',
        reply: '',
        ms: sw.elapsedMilliseconds,
      );
    }

    results.add(graded);
    if (pause > Duration.zero && i < cases.length - 1) {
      await Future<void>.delayed(pause);
    }
  }

  return results;
}

List<GradedCase> findRegressions(
  Set<String> previouslyPassed,
  List<GradedCase> currentResults,
) {
  return currentResults
      .where(
        (r) => !r.passed && previouslyPassed.contains(r.examCase.question),
      )
      .toList();
}

ReportCard buildReportCard(
  String label,
  List<GradedCase> results, {
  Set<String> previouslyPassed = const {},
}) {
  final times = results.map((r) => r.ms).toList()..sort();
  final byKind = <ExamKind, String>{};
  final byKindCounts = <ExamKind, (int, int)>{};

  for (final kind in ExamKind.values) {
    final subset = results.where((r) => r.examCase.kind == kind).toList();
    final passed = subset.where((r) => r.passed).length;
    byKind[kind] = '$passed/${subset.length}';
    byKindCounts[kind] = (passed, subset.length);
  }

  return ReportCard(
    label: label,
    score: results.where((r) => r.passed).length,
    total: results.length,
    byKind: byKind,
    byKindCounts: byKindCounts,
    medianMs: times.isEmpty ? 0 : times[times.length ~/ 2],
    failed: results.where((r) => !r.passed).toList(),
    regressions: findRegressions(previouslyPassed, results),
  );
}

abstract class ExamHistoryRepository {
  Future<List<ExamRunRecord>> loadAll();
  Future<void> save(ReportCard card, List<GradedCase> results);
}

class FileExamHistoryRepository implements ExamHistoryRepository {
  Future<File> _file() async {
    final dir = await getDatabasesPath();
    return File(p.join(dir, 'exam-history.jsonl'));
  }

  @override
  Future<List<ExamRunRecord>> loadAll() async {
    final f = await _file();
    if (!await f.exists()) return const [];
    final lines = await f.readAsLines();
    final runs = <ExamRunRecord>[];
    for (final line in lines) {
      if (line.trim().isEmpty) continue;
      try {
        runs.add(
          ExamRunRecord.fromJson(jsonDecode(line) as Map<String, dynamic>),
        );
      } catch (_) {
        // Ignore malformed lines.
      }
    }
    return runs;
  }

  @override
  Future<void> save(ReportCard card, List<GradedCase> results) async {
    final f = await _file();
    final record = ExamRunRecord(
      label: card.label,
      timeMs: DateTime.now().millisecondsSinceEpoch,
      score: card.score,
      total: card.total,
      passedQuestions:
          results.where((r) => r.passed).map((r) => r.examCase.question).toSet(),
    );
    await f.writeAsString(
      '${jsonEncode(record.toJson())}\n',
      mode: FileMode.append,
      flush: true,
    );
  }
}

class InMemoryExamHistoryRepository implements ExamHistoryRepository {
  final List<ExamRunRecord> _runs = [];

  @override
  Future<List<ExamRunRecord>> loadAll() async => List.unmodifiable(_runs);

  @override
  Future<void> save(ReportCard card, List<GradedCase> results) async {
    _runs.add(
      ExamRunRecord(
        label: card.label,
        timeMs: DateTime.now().millisecondsSinceEpoch,
        score: card.score,
        total: card.total,
        passedQuestions: results
            .where((r) => r.passed)
            .map((r) => r.examCase.question)
            .toSet(),
      ),
    );
  }
}
