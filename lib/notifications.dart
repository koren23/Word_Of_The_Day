import 'dart:async';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'app_state.dart';
import 'models.dart';

String notificationTitle(Word w) => 'המילה היומית היא - "${w.head}"';

class LocalNotifier implements Notifier {
  static const _testId = 100000;
  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'daily_word',
      'המילה היומית',
      channelDescription: 'התראה יומית עם מילה חדשה',
      importance: Importance.high,
      priority: Priority.high,
    ),
  );

  final _plugin = FlutterLocalNotificationsPlugin();
  final _taps = StreamController<String>.broadcast();

  /// Words whose notification was tapped while the app is running.
  Stream<String> get taps => _taps.stream;

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();

  /// Returns the word of the notification that launched the app, if any.
  Future<String?> init() async {
    tzdata.initializeTimeZones();
    try {
      final zone = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(zone.identifier));
    } catch (_) {
      tz.setLocalLocation(tz.getLocation('Asia/Jerusalem'));
    }
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_word'),
      ),
      onDidReceiveNotificationResponse: (r) {
        if (r.payload != null) _taps.add(r.payload!);
      },
    );
    final launch = await _plugin.getNotificationAppLaunchDetails();
    return launch?.didNotificationLaunchApp == true
        ? launch!.notificationResponse?.payload
        : null;
  }

  Future<bool> requestPermission() async =>
      await _android?.requestNotificationsPermission() ?? false;

  Future<bool> get permitted async =>
      await _android?.areNotificationsEnabled() ?? false;

  @override
  Future<void> reschedule(List<Reminder> reminders) async {
    await _plugin.cancelAllPendingNotifications();
    final exact = await _android?.canScheduleExactNotifications() ?? false;
    for (var i = 0; i < reminders.length; i++) {
      final r = reminders[i];
      final w = r.when;
      await _plugin.zonedSchedule(
        id: i,
        scheduledDate:
            tz.TZDateTime(tz.local, w.year, w.month, w.day, w.hour, w.minute),
        title: notificationTitle(r.word),
        body: 'הקישו לפירוש, לדוגמה ולתרגום',
        payload: r.word.word,
        notificationDetails: _details,
        androidScheduleMode: exact
            ? AndroidScheduleMode.exactAllowWhileIdle
            : AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
  }

  Future<void> showNow(Word word) => _plugin.show(
        id: _testId,
        title: notificationTitle(word),
        body: 'הקישו לפירוש, לדוגמה ולתרגום',
        payload: word.word,
        notificationDetails: _details,
      );
}
