import 'package:flutter_test/flutter_test.dart';
import 'package:lifeos/services/lifeos_backup_service.dart';

void main() {
  group('LifeOS backup archive path validation', () {
    test('accepts safe relative attachment paths', () {
      expect(isSafeLifeOsBackupEntryPath('attachments/0_report.pdf'), isTrue);
      expect(isSafeLifeOsBackupEntryPath('attachments/nested/photo.jpg'), isTrue);
    });

    test('rejects absolute, traversal and malformed paths', () {
      expect(isSafeLifeOsBackupEntryPath('../outside.txt'), isFalse);
      expect(isSafeLifeOsBackupEntryPath('attachments/../../outside.txt'), isFalse);
      expect(isSafeLifeOsBackupEntryPath('/storage/private.db'), isFalse);
      expect(isSafeLifeOsBackupEntryPath(r'C:\\private\\secret.db'), isFalse);
      expect(isSafeLifeOsBackupEntryPath('attachments//empty.pdf'), isFalse);
      expect(isSafeLifeOsBackupEntryPath('attachments/./file.pdf'), isFalse);
      expect(isSafeLifeOsBackupEntryPath(''), isFalse);
    });
  });
}
