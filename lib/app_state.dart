import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

/// A notification to schedule: [word] is announced at [when].
typedef Reminder = ({DateTime when, Word word});

abstract class Notifier {
  /// Replaces every pending notification with [reminders].
  Future<void> reschedule(List<Reminder> reminders);
}

String dateKey(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime parseDateKey(String k) {
  final p = k.split('-').map(int.parse).toList();
  return DateTime(p[0], p[1], p[2]);
}

List<Word> _decodeWords(String raw) => (jsonDecode(raw) as List)
    .map((e) => Word.fromJson(e as Map<String, dynamic>))
    .toList();

Future<List<Word>> loadWords() async =>
    compute(_decodeWords, await rootBundle.loadString('assets/words.json'));

class AppState extends ChangeNotifier {
  /// How many days of notifications are scheduled ahead of time.
  static const daysAhead = 60;

  /// A word that was shown does not come back for this many days.
  static const repeatGapDays = 120;

  /// Chance of a word being picked, by rarity 1..5: the most common words
  /// never come up, rare words come up more.
  static const rarityWeights = [0, 0, 1, 3, 5, 7];

  /// Chance of a word being picked, by register -1..3: mostly archaic and
  /// elevated words, hardly ever loanwords.
  static const registerWeights = [1, 5, 10, 150, 200];

  /// Raised when the way words are picked changes, to re-pick planned days.
  static const pickVersion = 2;

  static const _kKnown = 'known';
  static const _kAssigned = 'assigned';
  static const _kHour = 'hour';
  static const _kMinute = 'minute';
  static const _kEnabled = 'enabled';
  static const _kPickVersion = 'pickVersion';
  static const _kOffDays = 'offDays';

  final List<Word> words;
  final SharedPreferences prefs;
  final Notifier notifier;
  final Random random;
  final DateTime Function() now;
  final Map<String, Word> _byWord;

  late Set<String> known;

  /// Date key -> word of that day; holds past days (history) and planned ones.
  late Map<String, String> assigned;
  late int hour;
  late int minute;
  late bool enabled;

  /// Weekdays without a word, as [DateTime.weekday] numbers.
  late Set<int> offDays;

  AppState(this.words, this.prefs, this.notifier,
      {Random? random, DateTime Function()? now})
      : random = random ?? Random(),
        now = now ?? DateTime.now,
        _byWord = {for (final w in words) w.word: w} {
    known = (prefs.getStringList(_kKnown) ?? []).toSet();
    assigned = (jsonDecode(prefs.getString(_kAssigned) ?? '{}') as Map)
        .cast<String, String>();
    hour = prefs.getInt(_kHour) ?? 9;
    minute = prefs.getInt(_kMinute) ?? 0;
    enabled = prefs.getBool(_kEnabled) ?? true;
    offDays = prefs.getStringList(_kOffDays)?.map(int.parse).toSet() ??
        {DateTime.friday, DateTime.saturday};
  }

  Word? lookup(String word) => _byWord[word];

  /// The day whose notification time was the last one to pass.
  DateTime get currentDay {
    final n = now();
    final today = DateTime(n.year, n.month, n.day);
    final passed = n.hour > hour || (n.hour == hour && n.minute >= minute);
    return passed ? today : DateTime(n.year, n.month, n.day - 1);
  }

  bool get isOffDay => offDays.contains(currentDay.weekday);

  Word? get todaysWord => _byWord[assigned[dateKey(currentDay)]];

  /// Past words, newest first.
  List<({DateTime day, Word word})> get history {
    final current = dateKey(currentDay);
    final keys = assigned.keys.where((k) => k.compareTo(current) <= 0).toList()
      ..sort((a, b) => b.compareTo(a));
    return [
      for (final k in keys)
        if (_byWord[assigned[k]] != null)
          (day: parseDateKey(k), word: _byWord[assigned[k]]!)
    ];
  }

  List<String> get knownSorted => known.toList()..sort();

  Word? _pick() {
    final used = assigned.values.toSet();
    var pool = words
        .where((w) => !known.contains(w.word) && !used.contains(w.word))
        .toList();
    if (pool.isEmpty) {
      pool = words.where((w) => !known.contains(w.word)).toList();
    }
    if (pool.isEmpty) return null;
    final total = pool.fold<int>(0, (s, w) => s + _weight(w));
    if (total == 0) return pool[random.nextInt(pool.length)];
    var r = random.nextInt(total);
    for (final w in pool) {
      r -= _weight(w);
      if (r < 0) return w;
    }
    return pool.last;
  }

  int _weight(Word w) =>
      rarityWeights[w.rarity] * registerWeights[w.register + 1];

  /// Fills in words for today and the days ahead, and schedules notifications.
  Future<void> sync() async {
    final day = currentDay;
    final oldest =
        dateKey(DateTime(day.year, day.month, day.day - repeatGapDays));
    assigned.removeWhere((k, w) => k.compareTo(oldest) < 0);
    if ((prefs.getInt(_kPickVersion) ?? 1) < pickVersion) {
      final current = dateKey(day);
      assigned.removeWhere((k, w) => k.compareTo(current) > 0);
      await prefs.setInt(_kPickVersion, pickVersion);
    }
    final reminders = <Reminder>[];
    for (var i = 0; i <= daysAhead; i++) {
      final d = DateTime(day.year, day.month, day.day + i);
      final key = dateKey(d);
      if (offDays.contains(d.weekday)) {
        assigned.remove(key);
        continue;
      }
      var word = _byWord[assigned[key]];
      if (word == null || (i > 0 && known.contains(word.word))) {
        assigned.remove(key);
        word = _pick();
        if (word == null) continue;
        assigned[key] = word.word;
      }
      if (i > 0) {
        reminders
            .add((when: DateTime(d.year, d.month, d.day, hour, minute), word: word));
      }
    }
    await prefs.setString(_kAssigned, jsonEncode(assigned));
    await notifier.reschedule(enabled ? reminders : const []);
    notifyListeners();
  }

  /// Blocks [word] from ever being picked again. If it is today's word,
  /// another one takes its place.
  Future<void> markKnown(String word) async {
    known.add(word);
    final today = dateKey(currentDay);
    if (assigned[today] == word) assigned.remove(today);
    await prefs.setStringList(_kKnown, known.toList());
    await sync();
  }

  Future<void> unmarkKnown(String word, {bool restoreToday = false}) async {
    known.remove(word);
    if (restoreToday && !isOffDay) assigned[dateKey(currentDay)] = word;
    await prefs.setStringList(_kKnown, known.toList());
    await sync();
  }

  Future<void> setTime(int h, int m) async {
    hour = h;
    minute = m;
    await prefs.setInt(_kHour, h);
    await prefs.setInt(_kMinute, m);
    await sync();
  }

  Future<void> setOffDay(int weekday, bool off) async {
    off ? offDays.add(weekday) : offDays.remove(weekday);
    await prefs.setStringList(_kOffDays, [for (final d in offDays) '$d']);
    await sync();
  }

  Future<void> setEnabled(bool value) async {
    enabled = value;
    await prefs.setBool(_kEnabled, value);
    await sync();
  }
}
