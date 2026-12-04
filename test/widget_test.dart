import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:word_of_the_day/app_state.dart';
import 'package:word_of_the_day/models.dart';

class FakeNotifier implements Notifier {
  List<Reminder> reminders = [];

  @override
  Future<void> reschedule(List<Reminder> r) async => reminders = r;
}

Word word(String w, int rarity, [int register = 0]) => Word(w, rarity, [
      Entry(w, 'שם עצם', '', [Sense('פירוש', [], [])], ['word'])
    ], register: register);

void main() {
  late FakeNotifier notifier;
  late DateTime now;
  final words = [
    for (var i = 0; i < 300; i++) word('נדירה$i', 5),
    for (var i = 0; i < 300; i++) word('נפוצה$i', 1),
    for (var i = 0; i < 100; i++) word('גבוהה$i', 3, 2),
    for (var i = 0; i < 100; i++) word('שאולה$i', 5, -1),
  ];

  Future<AppState> create([List<Word>? list]) async => AppState(
      list ?? words, await SharedPreferences.getInstance(), notifier,
      random: Random(1), now: () => now);

  setUp(() {
    SharedPreferences.setMockInitialValues({'offDays': <String>[]});
    notifier = FakeNotifier();
    now = DateTime(2026, 10, 13, 12, 0);
  });

  test('schedules a different word for each of the coming days', () async {
    final s = await create();
    await s.sync();
    expect(s.todaysWord, isNotNull);
    expect(notifier.reminders.length, AppState.daysAhead);
    expect(notifier.reminders.first.when, DateTime(2026, 10, 14, 9, 0));
    final all = {s.todaysWord!.word, ...notifier.reminders.map((r) => r.word.word)};
    expect(all.length, AppState.daysAhead + 1);
  });

  test('before the notification time the word is still yesterday\'s', () async {
    now = DateTime(2026, 10, 13, 8, 0);
    final s = await create();
    await s.sync();
    expect(s.currentDay, DateTime(2026, 10, 12));
    expect(notifier.reminders.first.when, DateTime(2026, 10, 13, 9, 0));
    final upcoming = notifier.reminders.first.word;
    now = DateTime(2026, 10, 13, 9, 0);
    await s.sync();
    expect(s.todaysWord, upcoming);
  });

  test('mostly elevated words are picked, never the most common', () async {
    final s = await create();
    await s.sync();
    final picked = notifier.reminders.map((r) => r.word).toList();
    expect(picked.where((w) => w.register >= 2).length,
        greaterThan(AppState.daysAhead * 0.6));
    expect(picked.where((w) => w.rarity == 1), isEmpty);
  });

  test('common words still come up when nothing else is left', () async {
    final s = await create([word('א', 1), word('ב', 1)]);
    await s.sync();
    expect(s.todaysWord, isNotNull);
  });

  test('days planned under the old picking are planned again', () async {
    final old = {
      for (var i = 0; i <= AppState.daysAhead; i++)
        dateKey(DateTime(2026, 10, 13 + i)): 'נפוצה$i',
    };
    SharedPreferences.setMockInitialValues(
        {'assigned': jsonEncode(old), 'offDays': <String>[]});
    final s = await create();
    await s.sync();
    expect(s.todaysWord!.word, 'נפוצה0');
    expect(notifier.reminders.where((r) => r.word.rarity == 1), isEmpty);
    final planned = notifier.reminders.map((r) => r.word.word).toList();
    final again = await create();
    await again.sync();
    expect(notifier.reminders.map((r) => r.word.word), planned);
  });

  test('a known word is replaced and never picked again', () async {
    final s = await create();
    await s.sync();
    final today = s.todaysWord!.word;
    final planned = notifier.reminders[3].word.word;
    await s.markKnown(today);
    await s.markKnown(planned);
    expect(s.todaysWord!.word, isNot(today));
    expect(notifier.reminders.map((r) => r.word.word), isNot(contains(planned)));
    for (var day = 0; day < 400; day++) {
      now = now.add(const Duration(days: 1));
      await s.sync();
      expect(s.todaysWord!.word, isNot(anyOf(today, planned)));
    }
  });

  test('unknown words come back once the others were used', () async {
    final s = await create([word('א', 3), word('ב', 3), word('ג', 3)]);
    await s.sync();
    await s.markKnown('א');
    final seen = <String>{};
    for (var day = 0; day < 10; day++) {
      now = now.add(const Duration(days: 1));
      await s.sync();
      seen.add(s.todaysWord!.word);
    }
    expect(seen, {'ב', 'ג'});
  });

  test('state survives a restart', () async {
    final s = await create();
    await s.sync();
    await s.setTime(7, 30);
    await s.markKnown('נדירה1');
    final today = s.todaysWord;
    final again = await create();
    expect(again.todaysWord, today);
    expect(again.known, {'נדירה1'});
    expect((again.hour, again.minute), (7, 30));
  });

  test('by default there are no words on Friday and Saturday', () async {
    SharedPreferences.setMockInitialValues({});
    now = DateTime(2026, 10, 16, 12, 0); // a Friday
    final s = await create();
    await s.sync();
    expect(s.isOffDay, isTrue);
    expect(s.todaysWord, isNull);
    expect(s.history, isEmpty);
    expect(notifier.reminders.first.when, DateTime(2026, 10, 18, 9, 0));
    expect(
        notifier.reminders.map((r) => r.when.weekday),
        isNot(anyOf(
            contains(DateTime.friday), contains(DateTime.saturday))));
  });

  test('the days off can be changed and are remembered', () async {
    SharedPreferences.setMockInitialValues({});
    final s = await create(); // a Tuesday
    await s.sync();
    expect(s.todaysWord, isNotNull);
    await s.setOffDay(DateTime.tuesday, true);
    await s.setOffDay(DateTime.friday, false);
    expect(s.todaysWord, isNull);
    final days = notifier.reminders.map((r) => r.when.weekday).toSet();
    expect(days, contains(DateTime.friday));
    expect(days, isNot(contains(DateTime.tuesday)));
    expect((await create()).offDays, {DateTime.tuesday, DateTime.saturday});
    await s.setOffDay(DateTime.tuesday, false);
    expect(s.todaysWord, isNotNull);
  });

  test('disabling cancels the notifications', () async {
    final s = await create();
    await s.setEnabled(false);
    expect(notifier.reminders, isEmpty);
    expect(s.todaysWord, isNotNull);
  });
}
