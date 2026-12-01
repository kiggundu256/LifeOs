import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import '../services/reminder_service.dart';

Uint8List _createAlarmTone() {
  const sampleRate = 16000;
  const durationMs = 1200;
  const sampleCount = sampleRate * durationMs ~/ 1000;
  const dataLength = sampleCount * 2;
  final bytes = Uint8List(44 + dataLength);
  final header = ByteData.sublistView(bytes);
  void ascii(int offset, String value) {
    for (var i = 0; i < value.length; i++) {
      bytes[offset + i] = value.codeUnitAt(i);
    }
  }
  ascii(0, 'RIFF');
  header.setUint32(4, 36 + dataLength, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little);
  header.setUint16(22, 1, Endian.little);
  header.setUint32(24, sampleRate, Endian.little);
  header.setUint32(28, sampleRate * 2, Endian.little);
  header.setUint16(32, 2, Endian.little);
  header.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  header.setUint32(40, dataLength, Endian.little);
  for (var i = 0; i < sampleCount; i++) {
    final ms = i * 1000 / sampleRate;
    final first = ms < 250;
    final second = ms >= 370 && ms < 620;
    final third = ms >= 740 && ms < 990;
    final frequency = second ? 660.0 : 880.0;
    final sample = first || second || third
        ? (math.sin(2 * math.pi * frequency * i / sampleRate) * 6500).round()
        : 0;
    header.setInt16(44 + i * 2, sample, Endian.little);
  }
  return bytes;
}

class AlarmScreen extends StatefulWidget {
  const AlarmScreen({super.key, required this.alarm});
  final AlarmPayload alarm;

  @override
  State<AlarmScreen> createState() => _AlarmScreenState();
}

class _AlarmScreenState extends State<AlarmScreen> {
  late final AudioPlayer _player;
  bool _canPop = false;
  bool _isHandlingAction = false;

  @override
  void initState() {
    super.initState();
    _player = AudioPlayer();
    unawaited(_startAlarmSound());
  }

  Future<void> _startAlarmSound() async {
    try {
      await _player.setAudioContext(AudioContext(
        android: const AudioContextAndroid(
          usageType: AndroidUsageType.alarm,
          contentType: AndroidContentType.sonification,
          audioFocus: AndroidAudioFocus.gainTransient,
        ),
      ));
      await _player.setReleaseMode(ReleaseMode.loop);
      await _player.play(BytesSource(_createAlarmTone()), volume: 0.85);
    } catch (_) {
      // Notification sound remains the fallback if audio playback is unavailable.
    }
  }

  Future<void> _stopAlarmSound() async {
    try { await _player.stop(); } catch (_) {}
  }

  @override
  void dispose() {
    unawaited(_player.dispose());
    super.dispose();
  }

  void _closeAlarm(BuildContext context) {
    if (!mounted) return;
    setState(() => _canPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) Navigator.of(context).pop();
    });
  }

  Future<void> _performAlarmAction(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    if (_isHandlingAction) return;
    setState(() => _isHandlingAction = true);
    await _stopAlarmSound();
    try {
      await action();
      if (context.mounted) _closeAlarm(context);
    } catch (_) {
      if (!mounted) return;
      setState(() => _isHandlingAction = false);
      unawaited(_startAlarmSound());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not update this alarm. Please try again.')),
      );
    }
  }

  Future<void> _snooze(BuildContext context) => _performAlarmAction(
    context,
    () => ReminderService.instance.snooze(widget.alarm),
  );

  Future<void> _dismiss(BuildContext context) => _performAlarmAction(
    context,
    () => ReminderService.instance.dismiss(widget.alarm.id),
  );

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _canPop,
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
                    width: 104, height: 104,
                    decoration: BoxDecoration(color: const Color(0xFF263B62), borderRadius: BorderRadius.circular(32)),
                    child: const Icon(Icons.alarm_rounded, color: Color(0xFF9DBBFF), size: 58),
                  ),
                  const SizedBox(height: 34),
                  const Text('LIFEOS REMINDER', style: TextStyle(color: Color(0xFF9DBBFF), fontSize: 12, letterSpacing: 2.2, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 18),
                  Text(widget.alarm.title, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 30, height: 1.15, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 12),
                  Text(widget.alarm.body, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFB8C3D6), fontSize: 16, height: 1.45)),
                  const SizedBox(height: 54),
                  SizedBox(
                    width: double.infinity, height: 58,
                    child: FilledButton.icon(
                      onPressed: _isHandlingAction ? null : () => _dismiss(context),
                      icon: const Icon(Icons.check_circle_outline_rounded),
                      label: const Text('I’m done — dismiss alarm'),
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF315FE7), foregroundColor: Colors.white, textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17))),
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity, height: 54,
                    child: OutlinedButton.icon(
                      onPressed: _isHandlingAction ? null : () => _snooze(context),
                      icon: const Icon(Icons.snooze_rounded),
                      label: const Text('Snooze for 5 minutes'),
                      style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Color(0xFF60718D)), textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17))),
                    ),
                  ),
                  const SizedBox(height: 22),
                  const Text('The alarm repeats until you choose an action.', style: TextStyle(color: Color(0xFF8391A8), fontSize: 12)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}