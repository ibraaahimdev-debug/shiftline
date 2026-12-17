import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:biometric_attendance/remote_storage.dart';
import 'package:biometric_attendance/server_api.dart';
import 'package:biometric_attendance/workforce.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

Employee _employee(String id, {String? name}) => Employee(
  id: id,
  name: name ?? 'Worker $id',
  email: '$id@example.org',
  phone: '03001234567',
  cnic: '12345-1234567-1',
  designation: 'Operator',
  department: 'Operations',
  basis: PayBasis.hourly,
  rate: 100,
  dailyHours: 8,
  shiftStart: 9 * 60,
  startDate: DateTime(2026, 1, 1),
);

/// The real dart.exe (on Windows `dart` on PATH is a .bat file).
String _dart() {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root != null) {
    final exe = File(
      '$root/bin/cache/dart-sdk/bin/dart${Platform.isWindows ? '.exe' : ''}',
    );
    if (exe.existsSync()) return exe.path;
  }
  final found = Process.runSync(Platform.isWindows ? 'where' : 'which', [
    'flutter',
  ], runInShell: true).stdout.toString().split(RegExp(r'\r?\n')).first.trim();
  return '${File(found).parent.path}/cache/dart-sdk/bin/dart${Platform.isWindows ? '.exe' : ''}';
}

/// Runs the real factory server (server/bin/server.dart) on a free port.
class _Server {
  _Server._(this.process, this.url, this.folder);
  final Process process;
  final String url;
  final Directory folder;

  static const password = 'factory-password-1';

  static Future<_Server> start() async {
    final folder = await Directory.systemTemp.createTemp('ms_server_e2e');
    final probe = await ServerSocket.bind('127.0.0.1', 0);
    final port = probe.port;
    await probe.close();
    final env = File('${folder.path}/.env')
      ..writeAsStringSync('PORT=$port\nDATA_DIR=data\n');
    final script = File('server/bin/server.dart').absolute.path;
    final setup = await Process.start(_dart(), [
      'run',
      script,
      'set-password',
      '--env',
      env.path,
    ], workingDirectory: 'server');
    setup.stdin.writeln(password);
    setup.stdin.writeln(password);
    await setup.stdin.close();
    final setupDone = setup.exitCode;
    unawaited(setup.stdout.drain<void>());
    unawaited(setup.stderr.drain<void>());
    expect(await setupDone, 0, reason: 'set-password failed');

    final process = await Process.start(_dart(), [
      'run',
      script,
      '--env',
      env.path,
    ], workingDirectory: 'server');
    final ready = Completer<void>();
    process.stdout.transform(utf8.decoder).listen((text) {
      if (text.contains('listening') && !ready.isCompleted) ready.complete();
    });
    process.stderr.transform(utf8.decoder).listen((text) {
      if (!ready.isCompleted) ready.completeError(text);
    });
    await ready.future.timeout(const Duration(seconds: 90));
    return _Server._(process, 'http://127.0.0.1:$port', folder);
  }

  Future<void> stop() async {
    process.kill();
    await process.exitCode;
    await folder.delete(recursive: true);
  }

  /// Signs in like a computer would and opens the workspace.
  Future<Workforce> open() async {
    final api = ServerApi(url);
    await api.login(password, 'test');
    return Workforce.withStorage(await RemoteWorkspaceStorage.connect(api));
  }
}

void main() {
  late _Server server;

  setUpAll(() async => server = await _Server.start());
  tearDownAll(() => server.stop());

  test('two computers share one workspace and their edits combine', () async {
    final factory = await server.open();
    final laptop = await server.open();
    expect(factory.employees, isEmpty);

    await factory.saveEmployee(_employee('E1'));
    // The laptop has not refreshed yet: it saves from the older revision,
    // and the server merges instead of overwriting.
    await laptop.saveEmployee(_employee('E2'));
    expect(laptop.employees.map((e) => e.id), ['E2', 'E1']);

    // A kiosk tap on the factory PC while the laptop edits someone else.
    await factory.recordMachineTap('E1', at: DateTime(2026, 12, 14, 9));
    await laptop.saveEmployee(_employee('E2', name: 'Sara Khan'));

    await factory.refreshFromServer();
    expect(factory.employees.map((e) => e.name), contains('Sara Khan'));
    expect(factory.punches, hasLength(1));
    expect(laptop.punches, hasLength(1));

    // A third computer starting now sees everything.
    final third = await server.open();
    expect(third.employees, hasLength(2));
    expect(third.punches, hasLength(1));
  });

  test('a real conflict is refused and the latest data is loaded', () async {
    final a = await server.open();
    final b = await server.open();
    final id = a.employees.first.id;
    await a.saveEmployee(_employee(id, name: 'Changed on A'));
    await expectLater(
      b.saveEmployee(_employee(id, name: 'Changed on B')),
      throwsA(
        isA<ServerException>().having(
          (e) => e.problem,
          'problem',
          ServerProblem.conflict,
        ),
      ),
    );
    // The conflict schedules a reload of the server's version.
    for (var i = 0; i < 50; i++) {
      if (b.employees.any((e) => e.name == 'Changed on A')) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(b.employees.firstWhere((e) => e.id == id).name, 'Changed on A');
  });

  test('wrong password and a missing sign-in are reported clearly', () async {
    final api = ServerApi(server.url);
    await expectLater(
      api.login('nope', 'test'),
      throwsA(
        isA<ServerException>().having(
          (e) => e.problem,
          'problem',
          ServerProblem.wrongPassword,
        ),
      ),
    );
    await expectLater(
      api.workspace(),
      throwsA(
        isA<ServerException>().having(
          (e) => e.problem,
          'problem',
          ServerProblem.signedOut,
        ),
      ),
    );
  });

  test('an unreachable server is reported as no connection', () async {
    final api = ServerApi('http://127.0.0.1:1');
    await expectLater(
      api.health(),
      throwsA(
        isA<ServerException>().having(
          (e) => e.problem,
          'problem',
          ServerProblem.noInternet,
        ),
      ),
    );
  });

  group('Gateway responses', () {
    ServerProblem classify(int status, String body, {Map<String, String>? headers}) {
      try {
        ServerApi.checkResponse(
          http.Response(body, status, headers: headers ?? const {}),
        );
      } on ServerException catch (error) {
        return error.problem;
      }
      fail('expected a ServerException');
    }

    test('502 pages mean the server behind Tailscale is down', () {
      expect(classify(502, '<html>Bad gateway</html>'), ServerProblem.offline);
      expect(classify(530, '<html>Error 1033</html>'), ServerProblem.offline);
    });

    test('a redirect, 403 or web page means the wrong address', () {
      expect(
        classify(
          302,
          '',
          headers: {'location': 'https://team.cloudflareaccess.com/cdn-cgi/access/login'},
        ),
        ServerProblem.blocked,
      );
      expect(classify(403, '<html>Forbidden</html>'), ServerProblem.blocked);
      expect(classify(200, '<html>Sign in</html>'), ServerProblem.blocked);
    });
  });
}
