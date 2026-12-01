import 'package:flutter/material.dart';

import '../services/reminder_service.dart';

class AlarmScreen extends StatelessWidget {
  const AlarmScreen({super.key, required this.alarm});

  final AlarmPayload alarm;

  Future<void> _snooze(BuildContext context) async {
    await ReminderService.instance.snooze(alarm);
    if (context.mounted) Navigator.of(context).pop();
  }

  Future<void> _dismiss(BuildContext context) async {
    await ReminderService.instance.dismiss(alarm.id);
    if (context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: const Color(0xFF101827),
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(28, 36, 28, 28),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 104,
                    height: 104,
                    decoration: BoxDecoration(
                      color: const Color(0xFF263B62),
                      borderRadius: BorderRadius.circular(32),
                    ),
                    child: const Icon(Icons.alarm_rounded, color: Color(0xFF9DBBFF), size: 58),
                  ),
                  const SizedBox(height: 34),
                  const Text('LIFEOS REMINDER', style: TextStyle(color: Color(0xFF9DBBFF), fontSize: 12, letterSpacing: 2.2, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 18),
                  Text(alarm.title, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 30, height: 1.15, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 12),
                  Text(alarm.body, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFB8C3D6), fontSize: 16, height: 1.45)),
                  const SizedBox(height: 54),
                  SizedBox(
                    width: double.infinity,
                    height: 58,
                    child: FilledButton.icon(
                      onPressed: () => _dismiss(context),
                      icon: const Icon(Icons.check_circle_outline_rounded),
                      label: const Text('I’m done — dismiss alarm'),
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF315FE7), foregroundColor: Colors.white, textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17))),
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: OutlinedButton.icon(
                      onPressed: () => _snooze(context),
                      icon: const Icon(Icons.snooze_rounded),
                      label: const Text('Snooze for 5 minutes'),
                      style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Color(0xFF60718D)), textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17))),
                    ),
                  ),
                  const SizedBox(height: 22),
                  const Text('Choose an action to clear this reminder.', style: TextStyle(color: Color(0xFF8391A8), fontSize: 12)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
