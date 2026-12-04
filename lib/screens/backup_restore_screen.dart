import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../services/lifeos_backup_service.dart';

class BackupRestoreScreen extends StatefulWidget {
  const BackupRestoreScreen({super.key});

  @override
  State<BackupRestoreScreen> createState() => _BackupRestoreScreenState();
}

class _BackupRestoreScreenState extends State<BackupRestoreScreen> {
  final _backup = LifeOsBackupService.instance;
  bool _working = false;

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> _createBackup() async {
    setState(() => _working = true);
    try {
      final path = await _backup.exportBackup();
      if (!mounted) return;
      _message(path == null ? 'Backup export was cancelled.' : 'LifeOS backup saved successfully.');
    } catch (error) {
      _message('Backup could not be created: $error');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _restoreBackup() async {
    try {
      final selected = await FilePicker.platform.pickFiles(
        dialogTitle: 'Choose a LifeOS backup',
        type: FileType.custom,
        allowedExtensions: const ['lifeosbackup', 'zip'],
        withData: true,
        allowMultiple: false,
      );
      if (selected == null || selected.files.isEmpty) return;
      final raw = selected.files.single.bytes;
      if (raw == null) throw StateError('LifeOS could not read the selected backup file.');
      final bytes = Uint8List.fromList(raw);
      setState(() => _working = true);
      final summary = await _backup.validateBackup(bytes);
      if (!mounted) return;
      final date = MaterialLocalizations.of(context).formatMediumDate(summary.createdAt);
      final restore = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Restore this LifeOS backup?'),
          content: Text(
            'Backup date: $date\n'
            'Database version: \${summary.databaseVersion}\n'
            'Attachments: \${summary.attachmentCount}\n'
            'File size: \${(summary.totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB\n\n'
            'Restoring replaces the data currently in this LifeOS installation. '
            'A recoverable copy of the current database and attachments is kept until the restore is verified. '
            'Your AI provider key is not included in the backup and will not be changed.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Restore backup')),
          ],
        ),
      );
      if (restore != true || !mounted) return;
      await _backup.restoreBackup(bytes);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Restore completed'),
          content: const Text(
            'Your LifeOS data and attachments have been restored. Close LifeOS completely and open it again so every screen and reminder reloads the restored data.',
          ),
          actions: [FilledButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Got it'))],
        ),
      );
    } catch (error) {
      _message('Restore was not completed. Your existing data was protected: $error');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Backup & Restore')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: const Color(0xFFEAF0FF),
              borderRadius: BorderRadius.circular(18),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.shield_outlined, color: Color(0xFF315FE7), size: 26),
                SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Keep your LifeOS data safe', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                      SizedBox(height: 6),
                      Text(
                        'Back up tasks, Planner events, projects, Second Brain notes, focus history and their attachments in one file.',
                        style: TextStyle(height: 1.45, color: Color(0xFF536176)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Card(
            child: ListTile(
              contentPadding: const EdgeInsets.all(16),
              leading: const CircleAvatar(child: Icon(Icons.backup_outlined)),
              title: const Text('Create a backup', style: TextStyle(fontWeight: FontWeight.w800)),
              subtitle: const Text('Export a verified LifeOS backup file to a location you choose.'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _working ? null : _createBackup,
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              contentPadding: const EdgeInsets.all(16),
              leading: const CircleAvatar(child: Icon(Icons.settings_backup_restore_outlined)),
              title: const Text('Restore a backup', style: TextStyle(fontWeight: FontWeight.w800)),
              subtitle: const Text('Validate a backup before replacing the data in this installation.'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _working ? null : _restoreBackup,
            ),
          ),
          if (_working) ...[
            const SizedBox(height: 24),
            const Center(child: CircularProgressIndicator()),
            const SizedBox(height: 8),
            const Center(child: Text('Working safely with your LifeOS data…')),
          ],
          const SizedBox(height: 20),
          const Text('Important', style: TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          const Text(
            'Store backup files somewhere safe, such as your computer or cloud drive. '
            'A restore replaces the data in the LifeOS installation where you perform it. '
            'AI provider credentials remain stored separately and are never exported.',
            style: TextStyle(color: Color(0xFF68758A), height: 1.5),
          ),
        ],
      ),
    );
  }
}
