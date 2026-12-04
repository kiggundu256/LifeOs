import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../data/app_database.dart';

class BackupSummary {
  const BackupSummary({
    required this.createdAt,
    required this.databaseVersion,
    required this.attachmentCount,
    required this.totalBytes,
  });

  final DateTime createdAt;
  final int databaseVersion;
  final int attachmentCount;
  final int totalBytes;
}

class LifeOsBackupService {
  LifeOsBackupService._();
  static final instance = LifeOsBackupService._();

  static const _formatVersion = 1;
  static const _databaseVersion = 7;
  static const _maxBackupBytes = 512 * 1024 * 1024;
  static const _manifestName = 'manifest.json';
  static const _databaseName = 'lifeos.sqlite';

  Future<String?> exportBackup() async {
    final bytes = await createBackupArchive();
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').replaceAll('.', '-');
    return FilePicker.platform.saveFile(
      dialogTitle: 'Save LifeOS backup',
      fileName: 'LifeOS-backup-$stamp.lifeosbackup',
      bytes: bytes,
    );
  }

  Future<Uint8List> createBackupArchive() async {
    final db = await AppDatabase.instance.database;
    final temp = await getTemporaryDirectory();
    final work = await Directory(p.join(temp.path, 'lifeos-backup-${DateTime.now().microsecondsSinceEpoch}')).create(recursive: true);
    final snapshot = File(p.join(work.path, _databaseName));
    try {
      final escaped = snapshot.path.replaceAll("'", "''");
      // VACUUM INTO creates a transactionally consistent SQLite snapshot,
      // including committed WAL content, without closing the live database.
      await db.execute("VACUUM INTO '$escaped'");
      final snapshotBytes = await snapshot.readAsBytes();
      final archive = Archive();
      archive.addFile(ArchiveFile(_databaseName, snapshotBytes.length, snapshotBytes));

      final attachments = await _readAttachmentRows(db);
      final attachmentManifest = <Map<String, Object?>>[];
      var totalBytes = snapshotBytes.length;
      for (var index = 0; index < attachments.length; index++) {
        final row = attachments[index];
        final sourcePath = row['stored_path'] as String;
        final file = File(sourcePath);
        if (!await file.exists()) {
          throw StateError('Backup stopped because an attachment is missing: ${p.basename(sourcePath)}');
        }
        final data = await file.readAsBytes();
        final archivePath = 'attachments/${index}_${sha256.convert(utf8.encode(sourcePath)).toString().substring(0, 16)}_${p.basename(sourcePath)}';
        archive.addFile(ArchiveFile(archivePath, data.length, data));
        totalBytes += data.length;
        attachmentManifest.add({
          'table': row['table'],
          'id': row['id'],
          'archivePath': archivePath,
          'sha256': sha256.convert(data).toString(),
          'size': data.length,
        });
      }
      final manifest = <String, Object?>{
        'format': 'lifeos-backup',
        'formatVersion': _formatVersion,
        'databaseVersion': await db.getVersion(),
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'databaseSha256': sha256.convert(snapshotBytes).toString(),
        'databaseSize': snapshotBytes.length,
        'attachments': attachmentManifest,
        'totalPayloadBytes': totalBytes,
        // AI provider settings and secure-storage values are intentionally excluded.
      };
      final manifestBytes = utf8.encode(jsonEncode(manifest));
      archive.addFile(ArchiveFile(_manifestName, manifestBytes.length, manifestBytes));
      final encoded = ZipEncoder().encode(archive);
      if (encoded.length > _maxBackupBytes) {
        throw StateError('This backup is larger than the supported 512 MB limit.');
      }
      return Uint8List.fromList(encoded);
    } finally {
      if (await work.exists()) await work.delete(recursive: true);
    }
  }

  Future<BackupSummary> validateBackup(Uint8List bytes) async {
    final parsed = _parseArchive(bytes);
    final manifest = parsed.manifest;
    final dbBytes = parsed.files[_databaseName]!;
    final staging = await _writeTempDatabase(dbBytes);
    try {
      final version = manifest['databaseVersion'];
      if (version is! int || version != _databaseVersion) {
        throw StateError('This backup uses an unsupported LifeOS database version.');
      }
      await _validateDatabase(staging.path, version);
      final attachments = (manifest['attachments'] as List).cast<Map<String, dynamic>>();
      await _validateAttachmentManifest(staging.path, attachments);
      return BackupSummary(
        createdAt: DateTime.parse(manifest['createdAt'] as String).toLocal(),
        databaseVersion: version,
        attachmentCount: attachments.length,
        totalBytes: bytes.length,
      );
    } finally {
      if (await staging.exists()) await staging.delete();
    }
  }

  Future<void> restoreBackup(Uint8List bytes) async {
    final parsed = _parseArchive(bytes);
    final manifest = parsed.manifest;
    final databaseBytes = parsed.files[_databaseName]!;
    final version = manifest['databaseVersion'];
    if (version is! int || version != _databaseVersion) {
      throw StateError('This backup uses an unsupported LifeOS database version.');
    }

    final temp = await getTemporaryDirectory();
    final work = await Directory(p.join(temp.path, 'lifeos-restore-${DateTime.now().microsecondsSinceEpoch}')).create(recursive: true);
    final stagedDatabase = File(p.join(work.path, _databaseName));
    final stagedAttachments = Directory(p.join(work.path, 'attachments'));
    final attachmentRows = (manifest['attachments'] as List).cast<Map<String, dynamic>>();
    final dbPath = p.join(await getDatabasesPath(), 'lifeos.db');
    final support = await getApplicationSupportDirectory();
    final liveAttachments = Directory(p.join(support.path, 'second_brain', 'attachments'));
    final rollbackDatabase = File(p.join(work.path, 'rollback.sqlite'));
    final rollbackAttachments = Directory(p.join(work.path, 'rollback-attachments'));
    var databaseMoved = false;
    var attachmentsMoved = false;
    var newAttachmentsInstalled = false;

    try {
      await stagedDatabase.writeAsBytes(databaseBytes, flush: true);
      await _validateDatabase(stagedDatabase.path, version);
      await _validateAttachmentManifest(stagedDatabase.path, attachmentRows);
      await stagedAttachments.create(recursive: true);

      final db = await openDatabase(stagedDatabase.path, readOnly: false);
      try {
        await db.transaction((txn) async {
          for (final item in attachmentRows) {
            final archivePath = item['archivePath'] as String;
            final bytesForFile = parsed.files[archivePath];
            if (bytesForFile == null) throw StateError('Backup is missing an attachment payload.');
            final relative = archivePath.substring('attachments/'.length);
            final target = File(p.join(stagedAttachments.path, relative));
            await target.parent.create(recursive: true);
            await target.writeAsBytes(bytesForFile, flush: true);
            final table = item['table'] as String;
            final id = item['id'] as int;
            final newPath = p.join(liveAttachments.path, relative);
            final changed = await txn.update(table, {'stored_path': newPath}, where: 'id = ?', whereArgs: [id]);
            if (changed != 1) throw StateError('An attachment record could not be restored.');
          }
        });
      } finally {
        await db.close();
      }
      await _validateDatabase(stagedDatabase.path, version);

      // Keep a complete pre-restore copy until both replacements succeed.
      final currentDb = await AppDatabase.instance.database;
      final currentSnapshotPath = p.join(work.path, 'current.sqlite');
      final escapedCurrent = currentSnapshotPath.replaceAll("'", "''");
      await currentDb.execute("VACUUM INTO '$escapedCurrent'");
      await File(currentSnapshotPath).copy(rollbackDatabase.path);
      await AppDatabase.instance.closeForMaintenance();
      final liveDbFile = File(dbPath);
      if (await liveAttachments.exists()) {
        await liveAttachments.rename(rollbackAttachments.path);
        attachmentsMoved = true;
      }
      if (await liveDbFile.exists()) {
        await liveDbFile.rename('${rollbackDatabase.path}.live');
        databaseMoved = true;
      }
      // Do not touch SQLite sidecars until the original database has been
      // safely moved aside. A failure before this point must leave it intact.
      if (databaseMoved) {
        for (final suffix in ['-wal', '-shm']) {
          final sidecar = File('$dbPath$suffix');
          if (await sidecar.exists()) await sidecar.delete();
        }
      }
      await liveAttachments.parent.create(recursive: true);
      await stagedAttachments.rename(liveAttachments.path);
      newAttachmentsInstalled = true;
      await stagedDatabase.copy(dbPath);

      // Re-open and verify the installed database before deleting rollback files.
      final installed = await AppDatabase.instance.database;
      final check = await installed.rawQuery('PRAGMA integrity_check');
      if (check.isEmpty || check.first.values.first != 'ok') {
        throw StateError('The restored database failed its final integrity check.');
      }
      await AppDatabase.instance.closeForMaintenance();
      if (await File('${rollbackDatabase.path}.live').exists()) {
        await File('${rollbackDatabase.path}.live').delete();
      }
      if (await rollbackDatabase.exists()) await rollbackDatabase.delete();
      if (await rollbackAttachments.exists()) await rollbackAttachments.delete(recursive: true);
    } catch (error) {
      // Recovery must also handle a partially copied new database. A failed
      // File.copy can leave dbPath present before the success flag is set.
      try {
        await AppDatabase.instance.closeForMaintenance();
      } catch (_) {
        // Continue restoring the on-disk rollback files even if close fails.
      }
      final liveDbFile = File(dbPath);
      final liveRollback = File('${rollbackDatabase.path}.live');
      if (await liveRollback.exists()) {
        // The original database was moved aside; remove any partial restored
        // copy and put the exact original file back.
        if (await liveDbFile.exists()) await liveDbFile.delete();
        await liveRollback.rename(dbPath);
      } else if (databaseMoved && await rollbackDatabase.exists()) {
        // Fallback only after we know the original database was moved.
        if (await liveDbFile.exists()) await liveDbFile.delete();
        await rollbackDatabase.copy(dbPath);
      }
      // If databaseMoved is false, failure happened before replacement.
      // Leave the original live database completely untouched.

      // Remove any newly installed/partial attachment directory before
      // putting the original directory back.
      if ((newAttachmentsInstalled || attachmentsMoved) && await liveAttachments.exists()) {
        await liveAttachments.delete(recursive: true);
      }
      if (attachmentsMoved && await rollbackAttachments.exists()) {
        await rollbackAttachments.rename(liveAttachments.path);
      }

      // Only remove sidecars after the original database has been moved
      // aside. Before that point they belong to the untouched live database.
      if (databaseMoved || await liveRollback.exists()) {
        for (final suffix in ['-wal', '-shm']) {
          final sidecar = File('$dbPath$suffix');
          if (await sidecar.exists()) await sidecar.delete();
        }
      }
      rethrow;
    } finally {
      if (await work.exists()) await work.delete(recursive: true);
    }
  }

  Future<void> pickAndRestoreBackup() async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: 'Choose a LifeOS backup',
      type: FileType.custom,
      allowedExtensions: const ['lifeosbackup', 'zip'],
      withData: true,
      allowMultiple: false,
    );
    if (result == null || result.files.isEmpty) return;
    final bytes = result.files.single.bytes;
    if (bytes == null) throw StateError('LifeOS could not read the selected backup file.');
    await restoreBackup(bytes);
  }

  _ParsedBackup _parseArchive(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > _maxBackupBytes) {
      throw StateError('The backup file is empty or exceeds the 512 MB limit.');
    }
    final archive = ZipDecoder().decodeBytes(bytes, verify: true);
    final files = <String, Uint8List>{};
    var expandedBytes = 0;
    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      final name = entry.name.replaceAll('\\', '/');
      if (!isSafeLifeOsBackupEntryPath(name)) {
        throw StateError('The backup contains an unsafe file path.');
      }
      if (files.containsKey(name)) throw StateError('The backup contains duplicate file entries.');
      final content = entry.content as List<int>;
      expandedBytes += content.length;
      if (content.length > _maxBackupBytes || expandedBytes > _maxBackupBytes) {
        throw StateError('The expanded backup exceeds the 512 MB safety limit.');
      }
      files[name] = Uint8List.fromList(content);
    }
    final manifestBytes = files[_manifestName];
    final databaseBytes = files[_databaseName];
    if (manifestBytes == null || databaseBytes == null) {
      throw StateError('This is not a valid LifeOS backup.');
    }
    final manifest = jsonDecode(utf8.decode(manifestBytes)) as Map<String, dynamic>;
    if (manifest['format'] != 'lifeos-backup' || manifest['formatVersion'] != _formatVersion) {
      throw StateError('This LifeOS backup format is not supported.');
    }
    if (manifest['databaseSha256'] != sha256.convert(databaseBytes).toString() ||
        manifest['databaseSize'] != databaseBytes.length) {
      throw StateError('The backup database failed its integrity check.');
    }
    final records = (manifest['attachments'] as List?)?.cast<Map<String, dynamic>>();
    if (records == null) throw StateError('The backup manifest is incomplete.');
    final allowed = <String>{_manifestName, _databaseName};
    for (final record in records) {
      final table = record['table'];
      final id = record['id'];
      final path = record['archivePath'];
      if ((table != 'idea_attachments' && table != 'project_attachments') ||
          id is! int || path is! String || !path.startsWith('attachments/')) {
        throw StateError('The backup manifest contains an invalid attachment reference.');
      }
      if (!allowed.add(path)) throw StateError('The backup manifest contains duplicate attachment paths.');
      final data = files[path];
      if (data == null || record['size'] != data.length ||
          record['sha256'] != sha256.convert(data).toString()) {
        throw StateError('An attachment in this backup is missing or corrupted.');
      }
    }
    if (files.keys.any((name) => !allowed.contains(name))) {
      throw StateError('The backup contains unexpected files.');
    }
    return _ParsedBackup(manifest, files);
  }

  Future<File> _writeTempDatabase(Uint8List bytes) async {
    final temp = await getTemporaryDirectory();
    final file = File(p.join(temp.path, 'lifeos-validate-${DateTime.now().microsecondsSinceEpoch}.sqlite'));
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  Future<void> _validateDatabase(String path, int expectedVersion) async {
    final db = await openDatabase(path, readOnly: true);
    try {
      final version = await db.getVersion();
      if (version != expectedVersion) throw StateError('The backup database version does not match its manifest.');
      final integrity = await db.rawQuery('PRAGMA integrity_check');
      if (integrity.isEmpty || integrity.first.values.first != 'ok') {
        throw StateError('The backup database is damaged.');
      }
      final foreignKeys = await db.rawQuery('PRAGMA foreign_key_check');
      if (foreignKeys.isNotEmpty) throw StateError('The backup database contains broken data references.');
      final tables = await db.rawQuery("SELECT name FROM sqlite_master WHERE type='table'");
      final names = tables.map((row) => row['name']).whereType<String>().toSet();
      const required = {
        'projects', 'tasks', 'brain_folders', 'ideas', 'events', 'project_milestones',
        'project_notes', 'project_attachments', 'brain_tags', 'idea_tags',
        'idea_attachments', 'task_completion_history', 'quick_captures', 'focus_sessions',
      };
      if (!names.containsAll(required)) throw StateError('The backup is missing required LifeOS data tables.');
    } finally {
      await db.close();
    }
  }


  Future<void> _validateAttachmentManifest(
    String databasePath,
    List<Map<String, dynamic>> records,
  ) async {
    final db = await openDatabase(databasePath, readOnly: true);
    try {
      final expected = <String>{};
      for (final record in records) {
        final table = record['table'] as String;
        final id = record['id'] as int;
        final key = '$table:$id';
        if (!expected.add(key)) throw StateError('The backup repeats an attachment record.');
        final rows = await db.query(table, columns: ['id'], where: 'id = ?', whereArgs: [id], limit: 1);
        if (rows.isEmpty) throw StateError('The backup manifest refers to a missing attachment record.');
      }
      final actualRows = await db.rawQuery('''
        SELECT 'idea_attachments' AS table_name, id FROM idea_attachments
        UNION ALL
        SELECT 'project_attachments' AS table_name, id FROM project_attachments
      ''');
      if (actualRows.length != records.length) {
        throw StateError('The backup attachment inventory does not match its database.');
      }
      for (final row in actualRows) {
        if (!expected.contains('${row['table_name']}:${row['id']}')) {
          throw StateError('The backup database contains an attachment missing from its manifest.');
        }
      }
    } finally {
      await db.close();
    }
  }

  Future<List<Map<String, Object?>>> _readAttachmentRows(Database db) async {
    final rows = await db.rawQuery('''
      SELECT 'idea_attachments' AS table_name, id, stored_path FROM idea_attachments
      UNION ALL
      SELECT 'project_attachments' AS table_name, id, stored_path FROM project_attachments
      ORDER BY table_name, id
    ''');
    return rows.map((row) => {
      'table': row['table_name'],
      'id': row['id'],
      'stored_path': row['stored_path'],
    }).toList(growable: false);
  }


}

class _ParsedBackup {
  const _ParsedBackup(this.manifest, this.files);
  final Map<String, dynamic> manifest;
  final Map<String, Uint8List> files;
}

/// Returns false for archive paths that could escape the backup's own namespace.
bool isSafeLifeOsBackupEntryPath(String path) {
  final normalized = path.replaceAll('\\', '/');
  if (normalized.isEmpty || normalized.startsWith('/') || RegExp(r'^[A-Za-z]:').hasMatch(normalized)) return false;
  return !normalized.split('/').any((part) => part.isEmpty || part == '.' || part == '..');
}
