import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_state.dart';
import 'models.dart';
import 'notifications.dart';
import 'word_view.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final notifier = LocalNotifier();
  final launchWord = await notifier.init();
  final state = AppState(
      await loadWords(), await SharedPreferences.getInstance(), notifier);
  await notifier.requestPermission();
  await state.sync();
  runApp(WordOfTheDayApp(state, notifier, launchWord: launchWord));
}

class WordOfTheDayApp extends StatelessWidget {
  final AppState state;
  final LocalNotifier notifier;
  final String? launchWord;

  const WordOfTheDayApp(this.state, this.notifier,
      {super.key, this.launchWord});

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness b) => ThemeData(
          colorScheme:
              ColorScheme.fromSeed(seedColor: Colors.indigo, brightness: b),
        );
    return MaterialApp(
      title: 'המילה היומית',
      debugShowCheckedModeBanner: false,
      locale: const Locale('he'),
      supportedLocales: const [Locale('he')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      home: HomeScreen(state, notifier, launchWord: launchWord),
    );
  }
}

String formatDay(DateTime d) => '${d.day}.${d.month}.${d.year}';

/// The days of the week in Hebrew order, Sunday first.
const _weekdays = [
  (DateTime.sunday, 'ראשון'),
  (DateTime.monday, 'שני'),
  (DateTime.tuesday, 'שלישי'),
  (DateTime.wednesday, 'רביעי'),
  (DateTime.thursday, 'חמישי'),
  (DateTime.friday, 'שישי'),
  (DateTime.saturday, 'שבת'),
];

class HomeScreen extends StatefulWidget {
  final AppState state;
  final LocalNotifier notifier;
  final String? launchWord;

  const HomeScreen(this.state, this.notifier, {super.key, this.launchWord});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  StreamSubscription<String>? _taps;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _taps = widget.notifier.taps.listen(_showTapped);
    final launch = widget.launchWord;
    if (launch != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showTapped(launch));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _taps?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // A new day's word may have arrived while the app was in the background.
    if (s == AppLifecycleState.resumed) state.sync();
  }

  /// A tapped notification opens its own word, unless it is already on screen.
  Future<void> _showTapped(String word) async {
    await state.sync();
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    final w = state.lookup(word);
    if (w != null && word != state.todaysWord?.word) _openWord(w);
  }

  void _openWord(Word w) => Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => WordScreen(state, w, onKnown: _markKnown)));

  Future<void> _markKnown(Word w) async {
    final wasToday = state.todaysWord?.word == w.word;
    await state.markKnown(w.word);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('"${w.word}" לא תופיע שוב'),
        action: SnackBarAction(
          label: 'ביטול',
          onPressed: () => state.unmarkKnown(w.word, restoreToday: wasToday),
        ),
      ));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final word = state.todaysWord;
        return Scaffold(
          appBar: AppBar(
            title: const Text('המילה היומית'),
            actions: [
              IconButton(
                tooltip: 'מילים קודמות',
                icon: const Icon(Icons.history),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => HistoryScreen(state, onOpen: _openWord))),
              ),
              IconButton(
                tooltip: 'הגדרות',
                icon: const Icon(Icons.settings),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => SettingsScreen(state, widget.notifier))),
              ),
            ],
          ),
          body: word == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      state.isOffDay
                          ? 'היום אין מילה חדשה.\nאפשר לשנות את הימים דרך ההגדרות.'
                          : 'כל המילים במאגר כבר מוכרות לך.\nאפשר להחזיר מילים דרך ההגדרות.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : WordBody(word, onKnown: () => _markKnown(word)),
        );
      },
    );
  }
}

class WordBody extends StatelessWidget {
  final Word word;
  final VoidCallback? onKnown;

  const WordBody(this.word, {super.key, this.onKnown});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListView(
        key: ValueKey(word.word),
        padding: const EdgeInsets.all(16),
        children: [
          if (onKnown != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: FilledButton.tonalIcon(
                icon: const Icon(Icons.check),
                label: const Text('סמן מילה זו כמוכרת'),
                onPressed: onKnown,
              ),
            ),
          WordView(word),
        ],
      ),
    );
  }
}

/// A single word opened from a notification or from the history.
class WordScreen extends StatelessWidget {
  final AppState state;
  final Word word;
  final Future<void> Function(Word) onKnown;

  const WordScreen(this.state, this.word, {super.key, required this.onKnown});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(word.word)),
      body: WordBody(
        word,
        onKnown: state.known.contains(word.word)
            ? null
            : () {
                Navigator.of(context).pop();
                onKnown(word);
              },
      ),
    );
  }
}

class HistoryScreen extends StatelessWidget {
  final AppState state;
  final void Function(Word) onOpen;

  const HistoryScreen(this.state, {super.key, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('מילים קודמות')),
      body: ListenableBuilder(
        listenable: state,
        builder: (context, _) {
          final items = state.history;
          return ListView.builder(
            itemCount: items.length,
            itemBuilder: (context, i) {
              final item = items[i];
              final sense = item.word.entries.first.senses.first;
              return ListTile(
                title: Text(item.word.head),
                subtitle: Text(sense.definition,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                leading: state.known.contains(item.word.word)
                    ? const Icon(Icons.check)
                    : const Icon(Icons.menu_book_outlined),
                trailing: Text(formatDay(item.day)),
                onTap: () => onOpen(item.word),
              );
            },
          );
        },
      ),
    );
  }
}

class SettingsScreen extends StatelessWidget {
  final AppState state;
  final LocalNotifier notifier;

  const SettingsScreen(this.state, this.notifier, {super.key});

  Future<void> _pickTime(BuildContext context) async {
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: state.hour, minute: state.minute),
      helpText: 'שעת ההתראה היומית',
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (t != null) await state.setTime(t.hour, t.minute);
  }

  Future<void> _setEnabled(BuildContext context, bool value) async {
    final messenger = ScaffoldMessenger.of(context);
    if (value && !await notifier.requestPermission()) {
      messenger.showSnackBar(const SnackBar(
          content: Text('יש לאשר התראות לאפליקציה בהגדרות המכשיר')));
    }
    await state.setEnabled(value);
  }

  Future<void> _test(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    // on a day without a word, the last one serves as the example
    final word = state.todaysWord ?? state.history.firstOrNull?.word;
    if (word == null) return;
    if (!await notifier.requestPermission()) {
      messenger.showSnackBar(const SnackBar(
          content: Text('יש לאשר התראות לאפליקציה בהגדרות המכשיר')));
      return;
    }
    await notifier.showNow(word);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('הגדרות')),
      body: ListenableBuilder(
        listenable: state,
        builder: (context, _) {
          final time =
              '${state.hour.toString().padLeft(2, '0')}:${state.minute.toString().padLeft(2, '0')}';
          final known = state.knownSorted;
          return ListView(
            children: [
              SwitchListTile(
                secondary: const Icon(Icons.notifications_outlined),
                title: const Text('התראה יומית'),
                value: state.enabled,
                onChanged: (v) => _setEnabled(context, v),
              ),
              ListTile(
                leading: const Icon(Icons.schedule),
                title: const Text('שעת ההתראה'),
                trailing:
                    Text(time, style: Theme.of(context).textTheme.titleMedium),
                enabled: state.enabled,
                onTap: () => _pickTime(context),
              ),
              ListTile(
                leading: const Icon(Icons.notifications_active_outlined),
                title: const Text('שליחת התראה לדוגמה'),
                onTap: () => _test(context),
              ),
              const Divider(),
              const ListTile(
                leading: Icon(Icons.event_busy_outlined),
                title: Text('ימים בלי מילה'),
                subtitle: Text('בימים המסומנים לא תוצע מילה ולא תישלח התראה'),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final (day, label) in _weekdays)
                      FilterChip(
                        label: Text(label),
                        selected: state.offDays.contains(day),
                        onSelected: (off) => state.setOffDay(day, off),
                      ),
                  ],
                ),
              ),
              const Divider(),
              ListTile(
                title: Text('מילים מוכרות (${known.length})'),
                subtitle: Text(known.isEmpty
                    ? 'מילים שיסומנו כמוכרות לא יופיעו שוב'
                    : 'הקשה על ה־✕ מחזירה מילה למאגר'),
              ),
              for (final w in known)
                ListTile(
                  dense: true,
                  title: Text(state.lookup(w)?.head ?? w),
                  trailing: IconButton(
                    tooltip: 'החזרה למאגר',
                    icon: const Icon(Icons.close),
                    onPressed: () => state.unmarkKnown(w),
                  ),
                ),
              const Divider(),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  '${state.words.length} מילים במאגר. רוב ההגדרות, הדוגמאות והתרגומים '
                  'לקוחים מוויקימילון (רישיון CC BY-SA).',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
