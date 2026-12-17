import 'dart:io';

/// Settings read from the server's `.env` file.
///
/// Values are taken literally: no quotes are required and no `$` expansion
/// happens, so password hashes can be pasted as they are.
class ServerConfig {
  ServerConfig({
    required this.host,
    required this.port,
    required this.dataDir,
    required this.webRoot,
    required this.adminPasswordHash,
    this.sessionDays = 30,
  });

  final String host;
  final int port;

  /// Folder holding workspace.json, sessions, backups and the audit log.
  final Directory dataDir;

  /// The Flutter web build to serve at `/`, when it exists.
  final Directory webRoot;

  /// `pbkdf2-sha256$iterations$salt$hash`, written by `bin/set_password.dart`.
  final String adminPasswordHash;
  final int sessionDays;

  static ServerConfig load(File envFile) {
    final env = readEnvFile(envFile);
    final base = envFile.parent;
    String value(String key, String fallback) {
      final found = env[key]?.trim();
      return found == null || found.isEmpty ? fallback : found;
    }

    final port = int.tryParse(value('PORT', '8080'));
    if (port == null || port < 1 || port > 65535) {
      throw const FormatException('PORT in .env must be a number 1-65535.');
    }
    return ServerConfig(
      host: value('BIND_HOST', '127.0.0.1'),
      port: port,
      dataDir: Directory(_resolve(base, value('DATA_DIR', 'data'))),
      webRoot: Directory(_resolve(base, value('WEB_ROOT', 'web'))),
      adminPasswordHash: value('ADMIN_PASSWORD_HASH', ''),
      sessionDays: int.tryParse(value('SESSION_DAYS', '30')) ?? 30,
    );
  }

  static String _resolve(Directory base, String path) {
    final isAbsolute =
        path.startsWith('/') ||
        path.startsWith(r'\') ||
        RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path);
    return isAbsolute ? path : '${base.path}${Platform.pathSeparator}$path';
  }
}

/// Parses `KEY=value` lines. Blank lines and lines starting with # are skipped.
Map<String, String> readEnvFile(File file) {
  if (!file.existsSync()) return {};
  final result = <String, String>{};
  for (final raw in file.readAsLinesSync()) {
    final line = raw.replaceFirst('﻿', '').trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final split = line.indexOf('=');
    if (split <= 0) continue;
    var value = line.substring(split + 1).trim();
    if (value.length >= 2 &&
        ((value.startsWith('"') && value.endsWith('"')) ||
            (value.startsWith("'") && value.endsWith("'")))) {
      value = value.substring(1, value.length - 1);
    }
    result[line.substring(0, split).trim()] = value;
  }
  return result;
}

/// Sets [key] in the .env file, keeping every other line as it was.
void writeEnvValue(File file, String key, String value) {
  final lines = file.existsSync() ? file.readAsLinesSync() : <String>[];
  final pattern = RegExp('^\\s*${RegExp.escape(key)}\\s*=');
  final index = lines.indexWhere(pattern.hasMatch);
  if (index >= 0) {
    lines[index] = '$key=$value';
  } else {
    lines.add('$key=$value');
  }
  file.writeAsStringSync('${lines.join('\r\n')}\r\n');
}
