import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:word_of_the_day/app_state.dart';
import 'package:word_of_the_day/main.dart';
import 'package:word_of_the_day/models.dart';
import 'package:word_of_the_day/notifications.dart';

class FakeNotifier implements Notifier {
  @override
  Future<void> reschedule(List<Reminder> r) async {}
}

void main() {
  final words = (jsonDecode(File('assets/words.json').readAsStringSync()) as List)
      .map((e) => Word.fromJson(e as Map<String, dynamic>))
      .toList();

  Future<AppState> pumpApp(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'offDays': <String>[]});
    final state = AppState(
        words, await SharedPreferences.getInstance(), FakeNotifier(),
        random: Random(3));
    await state.sync();
    await tester.pumpWidget(WordOfTheDayApp(state, LocalNotifier()));
    await tester.pumpAndSettle();
    return state;
  }

  test('every word in the dataset is complete', () {
    expect(words.length, greaterThan(500));
    expect(words.map((w) => w.word).toSet().length, words.length);
    for (final w in words) {
      expect(w.instead.trim(), isNotEmpty, reason: w.word);
      final s = w.entries.single.senses.single;
      expect(s.definition.trim(), isNotEmpty, reason: w.word);
      expect(s.examples, isNotEmpty, reason: w.word);
    }
  });

  testWidgets('shows today\'s word and replaces it once it is known',
      (tester) async {
    final state = await pumpApp(tester);
    final first = state.todaysWord!;
    expect(find.text(first.head), findsWidgets);
    expect(find.text('פירוש'), findsWidgets);
    expect(find.text('במקום: ${first.instead}'), findsOneWidget);

    // the button sits above the word, in view without scrolling
    final known = find.text('סמן מילה זו כמוכרת');
    expect(tester.getTopLeft(known).dy,
        lessThan(tester.getTopLeft(find.text(first.head).first).dy));
    await tester.tap(known);
    await tester.pumpAndSettle();
    expect(state.known, {first.word});
    expect(state.todaysWord!.word, isNot(first.word));
    expect(find.text(state.todaysWord!.head), findsWidgets);

    await tester.tap(find.text('ביטול'));
    await tester.pumpAndSettle();
    expect(state.known, isEmpty);
    expect(state.todaysWord!.word, first.word);
  });

  const sample = Word(
      'דוגמה',
      3,
      [
        Entry(
          'דֻּגְמָה',
          'שם עצם',
          '',
          [
            Sense('פירוש לדוגמה', [], [
              Example('משפט <b>דוגמה</b> רגיל', ''),
              Example('ציטוט <b>דוגמה</b> עתיק', 'ויקרא כה', classical: true),
            ])
          ],
          ['example'],
          path: ['trahere', 'דוגמה'],
          originEn: 'From Proto-Semitic.',
          root: 'ד־ג־ם',
          related: [('דֶּגֶם', 'תבנית')],
        )
      ],
      instead: 'משל');

  Future<void> pumpSample(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: WordBody(sample))));
  }

  testWidgets('quotes from the sources are folded away', (tester) async {
    await pumpSample(tester);
    expect(find.textContaining('ויקרא כה', findRichText: true), findsNothing);
    await tester.tap(find.text('מהמקורות'));
    await tester.pumpAndSettle();
    expect(find.textContaining('ויקרא כה', findRichText: true), findsOneWidget);
  });

  testWidgets('shows what it replaces, its origin and root', (tester) async {
    await pumpSample(tester);
    expect(find.text('במקום: משל'), findsOneWidget);
    expect(find.text('trahere'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_downward), findsOneWidget);
    expect(find.textContaining('Proto-Semitic'), findsOneWidget);
    expect(find.text('ד־ג־ם'), findsOneWidget);
    expect(find.textContaining('דֶּגֶם', findRichText: true), findsOneWidget);
  });

  testWidgets('settings and history open', (tester) async {
    final state = await pumpApp(tester);
    await state.markKnown(state.todaysWord!.word);
    await tester.tap(find.byIcon(Icons.settings));
    await tester.pumpAndSettle();
    expect(find.text('09:00'), findsOneWidget);
    await tester.tap(find.text('שבת'));
    await tester.pumpAndSettle();
    expect(state.offDays, {DateTime.saturday});
    expect(find.text('מילים מוכרות (1)'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(state.known, isEmpty);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.history));
    await tester.pumpAndSettle();
    expect(find.text(state.todaysWord!.head), findsWidgets);
  });

  // Renders real screens to PNG for a visual check: flutter test --update-goldens --dart-define=SHOTS=dir
  const shots = String.fromEnvironment('SHOTS');
  testWidgets('screenshots', skip: shots.isEmpty, (tester) async {
    for (final f in ['NotoSansHebrew-Regular.ttf', 'NotoSansHebrew-Bold.ttf']) {
      final loader = FontLoader('Roboto')
        ..addFont(Future.value(
            ByteData.view(File('$shots/$f').readAsBytesSync().buffer)));
      await tester.runAsync(loader.load);
    }
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await pumpApp(tester);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('$shots/home.png'));
    await tester.tap(find.byIcon(Icons.settings));
    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('$shots/settings.png'));
  });
}
