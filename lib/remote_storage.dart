import 'dart:convert';

import 'server_api.dart';
import 'workspace_storage.dart';

/// Keeps the workspace on the factory server.
///
/// Every save sends the whole snapshot with the revision it was based on.
/// The server merges it with anything other computers saved meanwhile.
class RemoteWorkspaceStorage extends WorkspaceStorage {
  RemoteWorkspaceStorage._(this.api, this._revision, this._text);

  final ServerApi api;
  int _revision;
  String _text;

  /// Downloads the current workspace. Throws [ServerException].
  static Future<RemoteWorkspaceStorage> connect(ServerApi api) async {
    final current = await api.workspace();
    return RemoteWorkspaceStorage._(api, current.revision, current.text);
  }

  int get revision => _revision;

  @override
  String? get initial => _text == 'null' ? null : _text;

  @override
  int get bytes => utf8.encode(_text).length;

  @override
  bool get isRemote => true;

  @override
  bool get pollsGateway => isLoopbackServer(api.baseUrl);

  @override
  String get location => api.baseUrl.host;

  @override
  Future<String?> write(String snapshot) async {
    try {
      final result = await api.save(_revision, snapshot);
      _revision = result.revision;
      _text = result.merged ?? snapshot;
      problem.value = null;
      return result.merged;
    } on ServerException catch (error) {
      problem.value = error.problem == ServerProblem.conflict
          ? null
          : error.message;
      rethrow;
    }
  }

  /// Unreadable server data is never replaced from here.
  @override
  Future<void> keepUnreadable(String data) async {}

  @override
  Future<PendingChange?> fetchChanges() async {
    final from = _revision;
    try {
      if (await api.revision() == from) {
        problem.value = null;
        return null;
      }
      final latest = await api.workspace();
      problem.value = null;
      return (from: from, revision: latest.revision, text: latest.text);
    } on ServerException catch (error) {
      problem.value = error.message;
      return null;
    }
  }

  @override
  String? adopt(PendingChange change) {
    if (_revision != change.from) return null; // Saved since; fetch again.
    _revision = change.revision;
    _text = change.text;
    return change.text;
  }
}
