import 'dart:io';

import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';

import 'brand.dart';

export 'backup_folder_stub.dart' show BackupFile;
import 'backup_folder_stub.dart' show BackupFile;

const backupFolderSupported = true;

/// How many automatic and safety copies the folder keeps.
const keepBackupFiles = 14;

Future<Directory> _folder() async {
  final documents = await getApplicationDocumentsDirectory();
  final folder = Directory(
    '${documents.path}${Platform.pathSeparator}$brandName Backups',
  );
  await folder.create(recursive: true);
  return folder;
}

Future<String?> backupFolderPath() async => (await _folder()).path;

/// Backup files in the folder, newest first.
Future<List<BackupFile>> listBackupFiles() async {
  final folder = await _folder();
  final files = <BackupFile>[];
  await for (final entry in folder.list()) {
    if (entry is! File || !entry.path.toLowerCase().endsWith('.json')) {
      continue;
    }
    final stat = await entry.stat();
    files.add(
      BackupFile(
        entry.path,
        entry.uri.pathSegments.last,
        stat.modified,
        stat.size,
      ),
    );
  }
  return files..sort((a, b) => b.modified.compareTo(a.modified));
}

/// Writes [contents] as a new backup named with [tag], such as `auto` or
/// `before-restore`, and prunes the oldest generated copies.
Future<BackupFile?> writeBackupFile(
  String contents, {
  required String tag,
}) async {
  final folder = await _folder();
  final stamp = DateFormat('yyyy-MM-dd-HHmmss').format(DateTime.now());
  final file = File(
    '${folder.path}${Platform.pathSeparator}$brandFilePrefix-backup-$stamp-$tag.json',
  );
  final temporary = File('${file.path}.part');
  await temporary.writeAsString(contents, flush: true);
  await temporary.rename(file.path);
  final generated = (await listBackupFiles())
      .where((backup) => backup.name.startsWith('$brandFilePrefix-backup-'))
      .toList();
  for (final old in generated.skip(keepBackupFiles)) {
    try {
      await File(old.path).delete();
    } on FileSystemException {
      // A copy that cannot be removed now is retried on the next backup.
    }
  }
  final stat = await file.stat();
  return BackupFile(
    file.path,
    file.uri.pathSegments.last,
    stat.modified,
    stat.size,
  );
}

Future<String> readBackupFile(String path) => File(path).readAsString();

Future<void> deleteBackupFile(String path) => File(path).delete();

/// Opens the backup folder in the system file manager, highlighting [select].
Future<void> openBackupFolder({String? select}) async {
  final folder = await _folder();
  if (Platform.isWindows) {
    // Explorer returns exit code 1 even on success, so it is not checked.
    await Process.run('explorer.exe', [
      if (select != null) '/select,$select' else folder.path,
    ]);
  } else if (Platform.isMacOS) {
    await Process.run('open', [
      if (select != null) ...['-R', select] else folder.path,
    ]);
  } else {
    await Process.run('xdg-open', [folder.path]);
  }
}
