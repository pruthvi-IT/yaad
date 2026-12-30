import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaad/services/generative_ui_service.dart';
import 'package:yaad/services/note_store.dart';

void main() {
  const sampleNotes = [
    NoteRecord(
      id: 1,
      title: 'Electricity bill',
      text: 'BESCOM electricity bill. Amount due Rs 1,840. Pay by 2026-12-30.',
      createdAt: '2026-12-18',
    ),
    NoteRecord(
      id: 2,
      title: 'Groceries',
      text: 'Buy milk, eggs, atta and onions.',
      createdAt: '2026-12-20',
    ),
  ];

  test('bad JSON returns parseFailed without throwing', () {
    final screen = parseScreen('{not valid json', sampleNotes);
    expect(screen.parseFailed, isTrue);
    expect(screen.blocks, isEmpty);
    expect(screen.dropped, 1);
  });

  test('bill amount and title come from DB, never from model', () {
    final raw = jsonEncode({
      'blocks': [
        {
          'type': 'bill',
          'text': 'Fake Title',
          'noteId': 1,
          'amount': 99999,
          'due': '2099-01-01',
        },
      ],
    });
    final screen = parseScreen(raw, sampleNotes);
    expect(screen.dropped, 0);
    expect(screen.blocks, hasLength(1));
    final bill = screen.blocks.single as BillBlock;
    expect(bill.label, 'Electricity bill');
    expect(bill.amount, 1840.0);
    expect(bill.due, '2026-12-30');
  });

  test('unknown noteId and unknown type are dropped', () {
    final raw = jsonEncode({
      'blocks': [
        {'type': 'heading', 'text': 'This week'},
        {'type': 'bill', 'text': 'Ghost bill', 'noteId': 77, 'amount': 500},
        {'type': 'video', 'text': 'Watch this'},
      ],
    });
    final screen = parseScreen(raw, sampleNotes);
    expect(screen.blocks, hasLength(1));
    expect(screen.blocks.single, isA<HeadingBlock>());
    expect(screen.dropped, 2);
  });

  test('disallowed action and >3 actions / >10 blocks are dropped', () {
    final raw = jsonEncode({
      'blocks': [
        {'type': 'action', 'text': 'Wipe', 'noteId': 1, 'action': 'DELETE_ALL'},
        {'type': 'action', 'text': 'A1', 'noteId': 1, 'action': 'ADD_TASK'},
        {'type': 'action', 'text': 'A2', 'noteId': 1, 'action': 'REMIND_DAY_BEFORE'},
        {'type': 'action', 'text': 'A3', 'noteId': 2, 'action': 'ADD_TASK'},
        {'type': 'action', 'text': 'A4', 'noteId': 2, 'action': 'ADD_TASK'},
        for (var i = 0; i < 10; i++) {'type': 'line', 'text': 'Line $i'},
      ],
    });
    final screen = parseScreen(raw, sampleNotes);
    expect(screen.blocks, hasLength(10));
    expect(screen.blocks.whereType<ActionBlock>(), hasLength(3));
    expect(screen.dropped, 5); // 1 DELETE_ALL + 1 extra action + 3 overflow lines
  });

  test('custom countdown block computes daysLeft from DB date', () {
    final raw = jsonEncode({
      'blocks': [
        {'type': 'countdown', 'text': 'Pay soon', 'noteId': 1},
      ],
    });
    final screen = parseScreen(
      raw,
      sampleNotes,
      now: DateTime(2026, 12, 27),
    );
    expect(screen.dropped, 0);
    final countdown = screen.blocks.single as CountdownBlock;
    expect(countdown.dueDate, '2026-12-30');
    expect(countdown.daysLeft, 3);
  });
}
