import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

const _alarmChannelId = 'lifeos_alarm_reminders';

AndroidNotificationDetails _alarmNotificationDetails() => AndroidNotificationDetails(
  _alarmChannelId,
  'LifeOS alarm reminders',
  channelDescription: 'Audible alarms for task deadlines and Planner events',
  importance: Importance.max,
  priority: Priority.max,
  category: AndroidNotificationCategory.alarm,
  audioAttributesUsage: AudioAttributesUsage.alarm,
  playSound: true,
  enableVibration: true,
  vibrationPattern: Int64List.fromList([0, 700, 350, 700, 350, 1000]),
  fullScreenIntent: true,
  ongoing: true,
  autoCancel: false,
  visibility: NotificationVisibility.public,
  actions: const <AndroidNotificationAction>[
    AndroidNotificationAction('snooze_5', 'Snooze 5 min'),
    AndroidNotificationAction('dismiss', 'Dismiss', cancelNotification: true),
  ],
);

@pragma('vm:entry-point')
void lifeOsAlarmNotificationBackgroundResponse(NotificationResponse response) async {
  final id = response.id;
  if (id == null) return;
  final plugin = FlutterLocalNotificationsPlugin();
  await plugin.initialize(const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')));
  if (response.actionId == 'dismiss') {
    await plugin.cancel(id);
    return;
  }
  if (response.actionId == 'snooze_5') {
    final payload = response.payload;
    if (payload == null) return;
    final data = jsonDecode(payload) as Map<String, dynamic>;
    tz_data.initializeTimeZones();
    await plugin.cancel(id);
    await plugin.zonedSchedule(
      id,
      data['title'] as String? ?? 'LifeOS reminder',
      data['body'] as String? ?? 'Reminder',
      tz.TZDateTime.now(tz.local).add(const Duration(minutes: 5)),
      NotificationDetails(android: _alarmNotificationDetails()),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: payload,
    );
  }
}

class ReminderService {
  ReminderService._();
  static final ReminderService instance = ReminderService._();
  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  bool _notificationPermissionChecked = false;
  bool _exactAlarmPermissionChecked = false;

  static DateTime? taskAlarmTime({DateTime? dueAt, DateTime? reminderAt}) {
    if (reminderAt != null) return reminderAt;
    if (dueAt == null) return null;
    // Existing task due dates are date-only; default their alarm to 9:00 AM.
    if (dueAt.hour == 0 && dueAt.minute == 0) {
      return DateTime(dueAt.year, dueAt.month, dueAt.day, 9);
    }
    return dueAt;
  }

  Future<void> initialize({bool requestPermission = false}) async {
    if (!_ready) {
      tz_data.initializeTimeZones();
      const settings = InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher'));
      await _plugin.initialize(settings, onDidReceiveBackgroundNotificationResponse: lifeOsAlarmNotificationBackgroundResponse);
      _ready = true;
    }
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (requestPermission && !_notificationPermissionChecked) {
      await android?.requestNotificationsPermission();
      _notificationPermissionChecked = true;
    }
    if (requestPermission && !_exactAlarmPermissionChecked) {
      try {
        await android?.requestExactAlarmsPermission();
      } catch (_) {
        // Exact-alarm access can be unavailable or denied on some Android devices.
      }
      _exactAlarmPermissionChecked = true;
    }
  }

  Future<void> schedule({required int id, required String title, required String body, required DateTime at}) async {
    if (!at.isAfter(DateTime.now())) {
      await cancel(id);
      return;
    }
    await initialize(requestPermission: true);
    final details = NotificationDetails(android: _alarmNotificationDetails());
    final scheduledAt = tz.TZDateTime.from(at, tz.local);
    try {
      await _plugin.zonedSchedule(id, title, body, scheduledAt, details,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle, payload: 'lifeos:$id');
    } catch (_) {
      await _plugin.zonedSchedule(id, title, body, scheduledAt, details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle, payload: 'lifeos:$id');
    }
  }

  Future<void> cancel(int id) async {
    await initialize();
    await _plugin.cancel(id);
  }

  Future<void> cancelEventRange(int eventId) async {
    await initialize();
    for (var index = 0; index < 100; index++) {
      await _plugin.cancel(eventId * 100 + index + 1);
    }
  }

  Future<void> cancelTask(int taskId) async => cancel(1000000000 + taskId);
}
