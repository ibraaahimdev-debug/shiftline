import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'merge.dart';

/// The save was based on a version the server can no longer merge with, or
/// both sides changed the same record.
class SaveConflict implements Exception {
  SaveConflict(this.revision, this.reason);
  final int revision;
  final String reason;
}

class SaveResult {
  SaveResult(this.revision, this.merged);
  final int revision;

  /// The merged workspace when it differs from what the client sent; null
  /// when the client's copy is now exactly the server's.
  final Map<String, dynamic>? merged;
}

/// Holds the workspace on disk as `workspace.json` with a revision number.
///
/// Every save bumps the revision. Recent versions are kept in memory so a
/// client that saves from an older revision is merged instead of rejected.
class WorkspaceStore {
  WorkspaceStore(this.dataDir, {this.historySize = 40, this.keepBackups = 30});

  final Directory dataDir;
  final int historySize;
  final int keepBackups;

  int _revision = 0;
  Map<String, dynamic>? _data;
  String _text = 'null';
  DateTime? _updatedAt;
  final Map<int, Map<String, dynamic>> _history = {};
  Future<void> _lock = Future.value();

  int get revision => _revision;
  DateTime? get updatedAt => _updatedAt;
  bool get isEmpty => _data == null;

  /// The workspace as JSON text (`null` when nothing was saved yet).
  String get dataText => _text;

  File get _file => File('${dataDir.path}/workspace.json');
  Directory get _backups => Directory('${dataDir.path}/backups');

  Future<void> open() async {
    await dataDir.create(recursive: true);
    await _backups.create(recursive: true);
    final file = _file;
    if (!await file.exists()) return;
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map<String, dynamic> ||
        decoded['revision'] is! int ||
        decoded['data'] is! Map<String, dynamic>) {
      throw const FormatException('workspace.json is damaged.');
    }
    _revision = decoded['revision'] as int;
    _data = decoded['data'] as Map<String, dynamic>;
    _text = jsonEncode(_data);
    _updatedAt = DateTime.tryParse(decoded['updatedAt'] as String? ?? '');
    _history[_revision] = _data!;
  }

  /// Saves [data], which the client based on revision [base].
  ///
  /// With [initial], [data] is a computer's own local workspace being copied
  /// to the server for the first time: accepted only while the server is
  /// still empty, so two separate workspaces are never mixed together.
  Future<SaveResult> save(
    int base,
    Map<String, dynamic> data, {
    bool initial = false,
  }) => _locked(() async {
        if (initial && _revision != 0) {
          throw SaveConflict(_revision, 'not_empty');
        }
        Map<String, dynamic>? merged;
        if (base != _revision) {
          // Revision 0 is the empty workspace every computer starts from.
          final baseData = base == 0
              ? const <String, dynamic>{}
              : _history[base];
          final current = _data;
          if (baseData == null || current == null) {
            throw SaveConflict(_revision, 'stale');
          }
          try {
            final result = mergeWorkspace(baseData, current, data);
            if (canonical(result) != canonical(data)) merged = result;
            data = result;
          } on MergeConflict catch (conflict) {
            throw SaveConflict(_revision, conflict.section);
          }
        }
        await _write(_revision + 1, data);
        return SaveResult(_revision, merged);
      });

  Future<void> _write(int revision, Map<String, dynamic> data) async {
    final now = DateTime.now().toUtc();
    final text = jsonEncode(data);
    final temp = File('${_file.path}.tmp');
    await temp.writeAsString(
      '{"revision":$revision,"updatedAt":"${now.toIso8601String()}","data":$text}',
      flush: true,
    );
    await temp.rename(_file.path);
    _revision = revision;
    _data = data;
    _text = text;
    _updatedAt = now;
    _history[revision] = data;
    while (_history.length > historySize) {
      _history.remove(_history.keys.first);
    }
    await _dailyBackup(now.toLocal());
  }

  /// Keeps one copy per day in data/backups, newest [keepBackups] days.
  Future<void> _dailyBackup(DateTime now) async {
    final day =
        '${now.year}-${'${now.month}'.padLeft(2, '0')}-${'${now.day}'.padLeft(2, '0')}';
    final file = File('${_backups.path}/workspace-$day.json');
    try {
      await _file.copy(file.path);
      final old =
          (await _backups.list().toList())
              .whereType<File>()
              .where((f) => RegExp(r'workspace-\d{4}-\d\d-\d\d\.json$').hasMatch(f.path))
              .toList()
            ..sort((a, b) => b.path.compareTo(a.path));
      for (final extra in old.skip(keepBackups)) {
        await extra.delete();
      }
    } on FileSystemException {
      // A failed backup must never fail the save itself.
    }
  }

  Future<T> _locked<T>(Future<T> Function() action) {
    final result = _lock.then((_) => action());
    _lock = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }
}
