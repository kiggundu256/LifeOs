import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

const _alarmChannelId = 'lifeos_alarm_reminders';

Future<tz.TZDateTime> _scheduledTime(DateTime value) async {
  tz_data.initializeTimeZones();
  try {
    final deviceTimezone = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(deviceTimezone));
    return tz.TZDateTime.from(value, tz.local);
  } catch (_) {
    // Preserve the correct absolute instant if the OS timezone cannot be read.
    return tz.TZDateTime.from(value.toUtc(), tz.getLocation('UTC'));
  }
}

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

Future<void> _scheduleAlarmNotification({
  required FlutterLocalNotificationsPlugin plugin,
  required int id,
  required String title,
  required String body,
  required tz.TZDateTime scheduledAt,
  required String payload,
}) async {
  final details = NotificationDetails(android: _alarmNotificationDetails());
  try {
    await plugin.zonedSchedule(id, title, body, scheduledAt, details,
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle, payload: payload);
  } catch (_) {
    await plugin.zonedSchedule(id, title, body, scheduledAt, details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle, payload: payload);
  }
}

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
    final alarm = AlarmPayload.tryParse(payload);
    // Ignore malformed or mismatched action payloads instead of crashing the
    // background isolate or snoozing a different notification.
    if (alarm == null || alarm.id != id) return;
    final snoozeAt = await _scheduledTime(DateTime.now().add(const Duration(minutes: 5)));
    await plugin.cancel(id);
    await _scheduleAlarmNotification(
      plugin: plugin,
      id: id,
      title: alarm.title,
      body: alarm.body,
      scheduledAt: snoozeAt,
      payload: alarm.toJson(),
    );
  }
}

class AlarmPayload {
  const AlarmPayload({required this.id, required this.title, required this.body});
  final int id;
  final String title;
  final String body;
  String toJson() => jsonEncode({'id': id, 'title': title, 'body': body});
  static AlarmPayload? tryParse(String? payload) {
    if (payload == null || payload.isEmpty) return null;
    try {
      final data = jsonDecode(payload) as Map<String, dynamic>;
      final id = data['id'];
      if (id is! int) return null;
      return AlarmPayload(id: id, title: data['title'] as String? ?? 'LifeOS reminder', body: data['body'] as String? ?? 'Reminder');
    } catch (_) { return null; }
  }
}

class ReminderService {
  ReminderService._();
  static final ReminderService instance = ReminderService._();
  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  bool _notificationPermissionChecked = false;
  bool _exactAlarmPermissionChecked = false;
  void Function(AlarmPayload alarm)? _alarmHandler;

  void setAlarmHandler(void Function(AlarmPayload alarm) handler) { _alarmHandler = handler; }

  Future<AlarmPayload?> getLaunchAlarm() async {
    await initialize();
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details?.didNotificationLaunchApp != true) return null;
    return AlarmPayload.tryParse(details?.notificationResponse?.payload);
  }

  void _handleForegroundResponse(NotificationResponse response) {
    final alarm = AlarmPayload.tryParse(response.payload);
    if (alarm == null) return;
    if (response.actionId == 'dismiss') {
      unawaited(dismiss(alarm.id));
    } else if (response.actionId == 'snooze_5') {
      unawaited(snooze(alarm));
    } else {
      _alarmHandler?.call(alarm);
    }
  }

  Future<void> dismiss(int id) => cancel(id);

  Future<void> snooze(AlarmPayload alarm) async {
    await cancel(alarm.id);
    await schedule(id: alarm.id, title: alarm.title, body: alarm.body, at: DateTime.now().add(const Duration(minutes: 5)));
  }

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
      await _plugin.initialize(settings, onDidReceiveNotificationResponse: _handleForegroundResponse, onDidReceiveBackgroundNotificationResponse: lifeOsAlarmNotificationBackgroundResponse);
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
    final scheduledAt = await _scheduledTime(at);
    await _scheduleAlarmNotification(
      plugin: _plugin,
      id: id,
      title: title,
      body: body,
      scheduledAt: scheduledAt,
      payload: AlarmPayload(id: id, title: title, body: body).toJson(),
    );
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
