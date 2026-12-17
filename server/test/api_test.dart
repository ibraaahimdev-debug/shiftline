import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:ms_laboratories_server/api.dart';
import 'package:ms_laboratories_server/auth.dart';
import 'package:ms_laboratories_server/config.dart';
import 'package:ms_laboratories_server/store.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';

void main() {
  late Directory temp;
  late HttpServer server;
  late Uri base;
  late ServerContext context;

  Future<void> start() async {
    final config = ServerConfig(
      host: '127.0.0.1',
      port: 0,
      dataDir: Directory('${temp.path}/data'),
      webRoot: Directory('${temp.path}/web'),
      adminPasswordHash: hashPassword('correct horse', iterations: 1000),
    );
    context = await ServerContext.open(config);
    server = await shelf_io.serve(buildHandler(context), '127.0.0.1', 0);
    base = Uri.parse('http://127.0.0.1:${server.port}');
  }

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('ms_server_test');
    await start();
  });

  tearDown(() async {
    await server.close(force: true);
    await temp.delete(recursive: true);
  });

  Future<http.Response> login(String password) => http.post(
    base.resolve('/api/login'),
    body: jsonEncode({'password': password, 'device': 'Test PC'}),
  );

  Future<String> token() async =>
      jsonDecode((await login('correct horse')).body)['token'] as String;

  Future<http.Response> put(String token, int baseRevision, Object data) =>
      http.put(
        base.resolve('/api/workspace'),
        headers: {'Authorization': 'Bearer $token'},
        body: jsonEncode({'base': baseRevision, 'data': data}),
      );

  Map<String, dynamic> workspace(List<String> employeeIds, [List<String>? punches]) => {
    'employees': [for (final id in employeeIds) {'id': id, 'name': 'E$id'}],
    'punches': [
      for (final t in punches ?? const <String>[])
        {'deviceUserId': '1', 'timestamp': t, 'direction': 'in', 'source': 'x'},
    ],
  };

  test('health answers without signing in', () async {
    final response = await http.get(base.resolve('/health'));
    expect(response.statusCode, 200);
    expect(jsonDecode(response.body)['status'], 'ok');
    expect(response.headers['cache-control'], 'no-store');
  });

  test('answers carry security headers', () async {
    final response = await http.get(base.resolve('/health'));
    expect(response.headers['x-frame-options'], 'DENY');
    expect(response.headers['x-content-type-options'], 'nosniff');
    expect(response.headers['strict-transport-security'], isNotNull);
  });

  test('the lockout is per Tailscale user, not shared by all remote users', () async {
    Future<http.Response> loginAs(String user, String password) => http.post(
      base.resolve('/api/login'),
      headers: {'Tailscale-User-Login': user},
      body: jsonEncode({'password': password, 'device': 'Laptop'}),
    );
    for (var i = 0; i < 5; i++) {
      await loginAs('stranger@example.com', 'wrong');
    }
    expect((await loginAs('stranger@example.com', 'correct horse')).statusCode, 429);
    // Another person (and the factory app itself) can still sign in.
    expect((await loginAs('owner@example.com', 'correct horse')).statusCode, 200);
    expect((await login('correct horse')).statusCode, 200);
    final audit = File('${temp.path}/data/audit.log').readAsStringSync();
    expect(audit, contains('tailscale:owner@example.com\tlogin'));
  });

  test('the workspace needs a valid token', () async {
    expect((await http.get(base.resolve('/api/workspace'))).statusCode, 401);
    final bad = await http.get(
      base.resolve('/api/workspace'),
      headers: {'Authorization': 'Bearer nope'},
    );
    expect(bad.statusCode, 401);
  });

  test('five wrong passwords lock the address for five minutes', () async {
    for (var i = 0; i < 5; i++) {
      final response = await login('wrong');
      expect(response.statusCode, 401);
      expect(jsonDecode(response.body)['error'], 'wrong_password');
    }
    final locked = await login('correct horse');
    expect(locked.statusCode, 429);
    expect(jsonDecode(locked.body)['error'], 'locked');
    final audit = File('${temp.path}/data/audit.log').readAsStringSync();
    expect(audit, contains('login_locked'));
    expect(audit, isNot(contains('correct horse')));
  });

  test('save, read back, merge and conflict', () async {
    final t = await token();
    final empty = jsonDecode(
      (await http.get(
        base.resolve('/api/workspace'),
        headers: {'Authorization': 'Bearer $t'},
      )).body,
    );
    expect(empty, {'revision': 0, 'data': null});

    final first = await put(t, 0, workspace(['1']));
    expect(jsonDecode(first.body), {'revision': 1});

    // The kiosk adds a punch from revision 1 ...
    final kiosk = await put(t, 1, workspace(['1'], ['2026-12-14T04:00:00.000Z']));
    expect(jsonDecode(kiosk.body)['revision'], 2);

    // ... while the laptop, also on revision 1, adds an employee.
    final laptop = await put(t, 1, workspace(['1', '2']));
    final laptopBody = jsonDecode(laptop.body) as Map<String, dynamic>;
    expect(laptopBody['revision'], 3);
    expect(laptopBody['data'], workspace(['1', '2'], ['2026-12-14T04:00:00.000Z']));

    // Copying a computer's own data is refused once the server has data ...
    final upload = await http.put(
      base.resolve('/api/workspace'),
      headers: {'Authorization': 'Bearer $t'},
      body: jsonEncode({'base': 0, 'data': workspace(['9']), 'initial': true}),
    );
    expect(upload.statusCode, 409);
    expect(jsonDecode(upload.body)['revision'], 3);

    // ... but a computer that opened the empty server earlier is merged.
    final early = await put(t, 0, workspace(['9']));
    expect(jsonDecode(early.body)['revision'], 4);
    expect(
      (jsonDecode(early.body)['data']['employees'] as List).map((e) => e['id']),
      ['9', '1', '2'],
    );
    await put(t, 4, workspace(['1', '2'], ['2026-12-14T04:00:00.000Z']));

    // Two different edits to the same employee conflict.
    await put(t, 3, {
      ...workspace(['1', '2'], ['2026-12-14T04:00:00.000Z']),
      'employees': [{'id': '1', 'name': 'Server'}, {'id': '2', 'name': 'E2'}],
    });
    final clash = await put(t, 3, {
      ...workspace(['1', '2'], ['2026-12-14T04:00:00.000Z']),
      'employees': [{'id': '1', 'name': 'Laptop'}, {'id': '2', 'name': 'E2'}],
    });
    expect(clash.statusCode, 409);
  });

  test('data and sign-ins survive a server restart', () async {
    final t = await token();
    await put(t, 0, workspace(['1']));
    await server.close(force: true);
    await start();
    final response = await http.get(
      base.resolve('/api/workspace'),
      headers: {'Authorization': 'Bearer $t'},
    );
    expect(response.statusCode, 200);
    expect(jsonDecode(response.body)['revision'], 1);
    expect(
      Directory('${temp.path}/data/backups').listSync().whereType<File>(),
      hasLength(1),
    );
    expect(
      File('${temp.path}/data/sessions.json').readAsStringSync(),
      isNot(contains(t)),
      reason: 'only a hash of the token is stored',
    );
  });

  test('logout ends the session', () async {
    final t = await token();
    final headers = {'Authorization': 'Bearer $t'};
    expect((await http.post(base.resolve('/api/logout'), headers: headers)).statusCode, 200);
    expect((await http.get(base.resolve('/api/session'), headers: headers)).statusCode, 401);
  });

  test('a damaged workspace file stops the server instead of wiping data', () async {
    await server.close(force: true);
    File('${temp.path}/data/workspace.json').writeAsStringSync('{broken');
    expect(
      () => WorkspaceStore(Directory('${temp.path}/data')).open(),
      throwsA(isA<FormatException>()),
    );
  });

  test('password hashes verify and reject', () {
    final hash = hashPassword('secret one', iterations: 1000);
    expect(verifyPassword('secret one', hash), isTrue);
    expect(verifyPassword('secret two', hash), isFalse);
    expect(verifyPassword('secret one', 'garbage'), isFalse);
  });

  test('.env values are read literally', () {
    final file = File('${temp.path}/.env')
      ..writeAsStringSync('# c\nPORT=9000\nADMIN_PASSWORD_HASH=a\$b\$c\n');
    writeEnvValue(file, 'PORT', '9100');
    final env = readEnvFile(file);
    expect(env['PORT'], '9100');
    expect(env['ADMIN_PASSWORD_HASH'], r'a$b$c');
  });
}
