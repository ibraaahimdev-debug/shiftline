/// A backup file in the local backup folder.
class BackupFile {
  const BackupFile(this.path, this.name, this.modified, this.bytes);
  final String path, name;
  final DateTime modified;
  final int bytes;
}

const backupFolderSupported = false;

const keepBackupFiles = 14;

Future<String?> backupFolderPath() async => null;

Future<List<BackupFile>> listBackupFiles() async => const [];

Future<BackupFile?> writeBackupFile(String contents, {required String tag}) =>
    throw UnsupportedError('Backups are saved through the browser here.');

Future<String> readBackupFile(String path) =>
    throw UnsupportedError('There is no local backup folder here.');

Future<void> deleteBackupFile(String path) async {}

Future<void> openBackupFolder({String? select}) =>
    throw UnsupportedError('There is no local backup folder here.');
