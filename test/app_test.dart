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
    SharedPreferences.setMockInitialValues({});
    final state = AppState(
        words, await SharedPreferences.getInstance(), FakeNotifier(),
        random: Random(3));
    await state.sync();
    await tester.pumpWidget(WordOfTheDayApp(state, LocalNotifier()));
    await tester.pumpAndSettle();
    return state;
  }

  test('every word in the dataset is complete', () {
    expect(words.length, greaterThan(5000));
    expect(words.where((w) => w.register >= 2 && w.rarity >= 2).length,
        greaterThan(400));
    for (final w in words) {
      expect(w.rarity, inInclusiveRange(1, 5), reason: w.word);
      expect(w.entries.any((e) => e.english.isNotEmpty), isTrue, reason: w.word);
      for (final e in w.entries) {
        expect(e.senses, isNotEmpty, reason: w.word);
        expect(e.origin.every((o) => o.trim().isNotEmpty), isTrue, reason: w.word);
        for (final s in e.senses) {
          // a real explanation, not just a translation or a cross-reference
          expect(s.definition.split(' ').length, greaterThan(1), reason: w.word);
          expect(s.examples.any((x) => !x.classical), isTrue, reason: w.word);
        }
      }
    }
  });

  testWidgets('shows today\'s word and replaces it once it is known',
      (tester) async {
    final state = await pumpApp(tester);
    final first = state.todaysWord!;
    expect(find.text(first.head), findsWidgets);
    expect(find.text('פירוש'), findsWidgets);
    expect(find.text('שימוש במשפט'), findsWidgets);
    expect(find.text('תרגום לאנגלית'), findsWidgets);

    final known = find.text('סמן מילה זו כמוכרת');
    await tester.scrollUntilVisible(known, 300,
        scrollable: find.byType(Scrollable).first);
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

  testWidgets('quotes from the sources are folded away', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final word = words.firstWhere((w) => w.word == 'עבד');
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: WordBody(word))));
    expect(find.text('מהמקורות'), findsWidgets);
    expect(find.textContaining('ויקרא כה', findRichText: true), findsNothing);
    await tester.tap(find.text('מהמקורות').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('ויקרא כה', findRichText: true), findsOneWidget);
  });

  testWidgets('shows where the word comes from', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final word = words.firstWhere((w) => w.word == 'טרקטור');
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: WordBody(word))));
    final origin = find.text('מקור המילה');
    await tester.scrollUntilVisible(origin, 300,
        scrollable: find.byType(Scrollable).first);
    expect(origin, findsOneWidget);
    expect(find.textContaining('trahere'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_downward), findsWidgets);
  });

  testWidgets('shows English Wiktionary\'s origin of the word', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final word = words.firstWhere((w) => w.word == 'נהר');
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: WordBody(word))));
    final label = find.text('מוויקימילון האנגלי').first;
    await tester.scrollUntilVisible(label, 300,
        scrollable: find.byType(Scrollable).first);
    expect(label, findsWidgets);
    expect(find.textContaining('Proto-Semitic'), findsWidgets);
  });

  testWidgets('shows the root and words from the same root', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final word = words.firstWhere((w) => w.word == 'הבנה');
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: WordBody(word))));
    final related = find.text('מילים מאותו שורש');
    await tester.scrollUntilVisible(related, 300,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('ב־י־ן'), findsOneWidget);
    expect(find.textContaining('נָבוֹן', findRichText: true), findsOneWidget);
  });

  testWidgets('settings and history open', (tester) async {
    final state = await pumpApp(tester);
    await state.markKnown(state.todaysWord!.word);
    await tester.tap(find.byIcon(Icons.settings));
    await tester.pumpAndSettle();
    expect(find.text('09:00'), findsOneWidget);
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
