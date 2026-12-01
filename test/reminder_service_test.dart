import 'package:flutter_test/flutter_test.dart';
import 'package:lifeos/services/reminder_service.dart';

void main() {
  group('ReminderService.taskAlarmTime', () {
    test('uses the explicit reminder time when supplied', () {
      final due = DateTime(2026, 12, 10);
      final reminder = DateTime(2026, 12, 9, 18, 30);
      expect(ReminderService.taskAlarmTime(dueAt: due, reminderAt: reminder), reminder);
    });

    test('defaults a date-only task deadline to 9 AM', () {
      final due = DateTime(2026, 12, 10);
      expect(ReminderService.taskAlarmTime(dueAt: due), DateTime(2026, 12, 10, 9));
    });

    test('preserves a due date that already has a time', () {
      final due = DateTime(2026, 12, 10, 16, 45);
      expect(ReminderService.taskAlarmTime(dueAt: due), due);
    });

    test('returns null when a task has no due date or reminder', () {
      expect(ReminderService.taskAlarmTime(), isNull);
    });
  });
}
