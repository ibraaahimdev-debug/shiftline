import 'dart:io';

import 'package:ms_laboratories_server/api.dart';
import 'package:ms_laboratories_server/auth.dart';
import 'package:ms_laboratories_server/config.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

/// Usage:
///   ms_server.exe                 start the server
///   ms_server.exe set-password    set the admin password (signs everyone out)
///   --env PATH                    use another .env file
Future<void> main(List<String> args) async {
  final envFile = _findEnv(args);
  if (args.contains('set-password')) {
    exitCode = await _setPassword(envFile);
    return;
  }

  ServerConfig config;
  try {
    config = ServerConfig.load(envFile);
  } on FormatException catch (error) {
    return _stop('Configuration error in ${envFile.absolute.path}: ${error.message}');
  }
  if (config.adminPasswordHash.isEmpty) {
    if (!_interactive) {
      // Running as a service: nobody can type, so explain in the log.
      return _stop(
        'No admin password is set. Run:  ms_server.exe set-password\n'
        '(.env file: ${envFile.absolute.path})',
      );
    }
    // Started by hand (for example double-clicked): set it up right here
    // instead of closing the window.
    final example = File('${envFile.parent.path}/.env.example');
    if (!envFile.existsSync() && example.existsSync()) {
      example.copySync(envFile.path);
    }
    stdout.writeln('First start: choose the admin password for this server.');
    if (await _setPassword(envFile) != 0) {
      return _stop('The password was not set.');
    }
    config = ServerConfig.load(envFile);
  }

  final ServerContext context;
  final HttpServer server;
  try {
    context = await ServerContext.open(config);
    server = await shelf_io.serve(
      buildHandler(context),
      config.host,
      config.port,
    );
  } on SocketException catch (error) {
    return _stop(
      'Cannot listen on ${config.host}:${config.port} (${error.osError?.message ?? error.message}).\n'
      'The server is probably already running as the MSLabServer service. '
      'Check http://127.0.0.1:${config.port}/health in a browser.',
    );
  } on FormatException catch (error) {
    return _stop('Cannot read the data folder: ${error.message}');
  }
  server.autoCompress = true;
  stdout.writeln(
    'MS Laboratories server $serverVersion listening on '
    'http://${config.host}:${config.port} '
    '(data: ${config.dataDir.absolute.path}, revision ${context.store.revision})',
  );
  if (!config.webRoot.existsSync()) {
    stdout.writeln('No web app folder at ${config.webRoot.path}; API only.');
  }
  if (_interactive) {
    stdout.writeln(
      'Keep this window open while testing; closing it stops the server.\n'
      'For everyday use install the service with INSTALL.cmd instead.',
    );
  }
}

/// Prints [message]; when a person started the exe, waits for Enter so the
/// window does not vanish before it can be read.
void _stop(String message) {
  stderr.writeln(message);
  exitCode = 78;
  if (_interactive) {
    stdout.write('\nPress Enter to close this window.');
    stdin.readLineSync();
  }
}

File _findEnv(List<String> args) {
  final flag = args.indexOf('--env');
  if (flag >= 0 && flag + 1 < args.length) return File(args[flag + 1]);
  final local = File('.env');
  if (local.existsSync()) return local;
  // Next to the compiled exe, for when the service starts elsewhere.
  final beside = File('${File(Platform.resolvedExecutable).parent.path}/.env');
  return beside.existsSync() ? beside : local;
}

Future<int> _setPassword(File envFile) async {
  String ask(String prompt) {
    stdout.write(prompt);
    try {
      stdin.echoMode = false;
    } catch (_) {}
    // PowerShell may put a byte-order mark before piped text.
    String line;
    try {
      line = stdin.readLineSync() ?? '';
    } on StdinException {
      line = ''; // No keyboard to read from.
    }
    final value = line
        .replaceFirst(RegExp('^(ï»¿|﻿)'), '')
        .replaceAll('\r', '');
    try {
      stdin.echoMode = true;
    } catch (_) {}
    stdout.writeln();
    return value;
  }

  final password = ask('New admin password (at least 10 characters): ');
  if (password.length < 10) {
    stderr.writeln('Too short. Nothing was changed.');
    return 1;
  }
  if (ask('Type it again: ') != password) {
    stderr.writeln('The two passwords are different. Nothing was changed.');
    return 1;
  }
  writeEnvValue(envFile, 'ADMIN_PASSWORD_HASH', hashPassword(password));
  // A new password signs every computer out.
  final config = ServerConfig.load(envFile);
  final sessions = File('${config.dataDir.path}/sessions.json');
  if (sessions.existsSync()) sessions.deleteSync();
  stdout.writeln(
    'Password saved in ${envFile.absolute.path}.\n'
    'All computers must sign in again. Restart the server to apply it.',
  );
  return 0;
}

/// True when a person started the exe in a console window. A Windows service
/// has no console and its output goes to a log file.
bool get _interactive {
  try {
    return stdin.hasTerminal && stdout.hasTerminal;
  } catch (_) {
    return false;
  }
}
