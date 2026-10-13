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

Word word(String w, int rarity) => Word(w, rarity, [
      Entry(w, 'שם עצם', '', [Sense('פירוש', [], [])], ['word'])
    ]);

void main() {
  late FakeNotifier notifier;
  late DateTime now;
  final words = [
    for (var i = 0; i < 300; i++) word('נדירה$i', 5),
    for (var i = 0; i < 300; i++) word('נפוצה$i', 1),
  ];

  Future<AppState> create([List<Word>? list]) async => AppState(
      list ?? words, await SharedPreferences.getInstance(), notifier,
      random: Random(1), now: () => now);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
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

  test('rare words are picked more often', () async {
    final s = await create();
    await s.sync();
    final rare = notifier.reminders.where((r) => r.word.rarity == 5).length;
    expect(rare, greaterThan(AppState.daysAhead * 0.75));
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

  test('disabling cancels the notifications', () async {
    final s = await create();
    await s.setEnabled(false);
    expect(notifier.reminders, isEmpty);
    expect(s.todaysWord, isNotNull);
  });
}
