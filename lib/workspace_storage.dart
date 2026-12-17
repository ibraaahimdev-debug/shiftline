import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Newer data fetched from the server, applied later inside the write queue.
typedef PendingChange = ({int from, int revision, String text});

/// Where the workspace snapshot is kept: on this computer, or on the
/// factory server.
abstract class WorkspaceStorage {
  /// The saved workspace as JSON text when the app starts, or null.
  String? get initial;

  /// Size of the saved workspace in bytes.
  int get bytes;

  /// True when the data lives on the factory server.
  bool get isRemote => false;

  /// Whether this app should poll the punch gateway. Only the computer that
  /// holds the data (or the factory PC itself) polls, so two computers do not
  /// both pull the same punches.
  bool get pollsGateway => true;

  /// A short description of where data is kept, for the About panel.
  String get location;

  /// The latest connection problem, or null while everything works.
  final ValueNotifier<String?> problem = ValueNotifier(null);

  /// Saves [snapshot]. Returns the combined workspace text when the server
  /// merged it with changes from another computer, otherwise null.
  Future<String?> write(String snapshot);

  /// Keeps an unreadable copy of saved data before it can be overwritten.
  Future<void> keepUnreadable(String data);

  /// Fetches data another computer saved since the last read, or null.
  Future<PendingChange?> fetchChanges() async => null;

  /// Accepts [change] when nothing was saved since it was fetched; returns
  /// the text to load (`null` text means empty), or null when outdated.
  String? adopt(PendingChange change) => null;
}

/// The original behaviour: everything in this Windows user's preferences.
class LocalWorkspaceStorage extends WorkspaceStorage {
  LocalWorkspaceStorage(this._preferences);

  static const storageKey = 'shiftline-workforce-v1';
  final SharedPreferences _preferences;

  @override
  String? get initial => _preferences.getString(storageKey);

  @override
  int get bytes => utf8.encode(_preferences.getString(storageKey) ?? '').length;

  @override
  String get location => 'this computer';

  @override
  Future<String?> write(String snapshot) async {
    if (!await _preferences.setString(storageKey, snapshot)) {
      throw StateError('Could not save workspace data.');
    }
    return null;
  }

  @override
  Future<void> keepUnreadable(String data) => _preferences.setString(
    '$storageKey-unreadable-${DateTime.now().millisecondsSinceEpoch}',
    data,
  );
}
