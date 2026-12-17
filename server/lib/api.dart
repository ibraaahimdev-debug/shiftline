import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:shelf_static/shelf_static.dart';

import 'auth.dart';
import 'config.dart';
import 'store.dart';

const serverVersion = '1.0.0';
const _maxWorkspaceBytes = 64 * 1024 * 1024;
const _maxSmallBody = 16 * 1024;

/// Everything the request handlers share.
class ServerContext {
  ServerContext({
    required this.config,
    required this.store,
    required this.sessions,
    required this.limiter,
    required this.audit,
  });

  final ServerConfig config;
  final WorkspaceStore store;
  final SessionStore sessions;
  final LoginLimiter limiter;
  final AuditLog audit;
  final DateTime startedAt = DateTime.now().toUtc();

  static Future<ServerContext> open(ServerConfig config) async {
    final store = WorkspaceStore(config.dataDir);
    await store.open();
    final sessions = SessionStore(
      File('${config.dataDir.path}/sessions.json'),
      lifetime: Duration(days: config.sessionDays),
    );
    await sessions.open();
    return ServerContext(
      config: config,
      store: store,
      sessions: sessions,
      limiter: LoginLimiter(),
      audit: AuditLog(File('${config.dataDir.path}/audit.log')),
    );
  }
}

/// Who a request came from, for the login lockout and the audit log.
///
/// Requests through Tailscale Serve arrive from 127.0.0.1, so the peer
/// address alone would lump every remote computer together. Serve adds
/// `Tailscale-User-Login` (and removes any copy a client sends), so it is
/// trusted, but only on loopback connections: the server listens on
/// 127.0.0.1, so nothing else can set it.
String clientAddress(Request request) {
  final info = request.context['shelf.io.connection_info'];
  final peer = info is HttpConnectionInfo ? info.remoteAddress : null;
  if (peer == null) return 'unknown';
  if (peer.isLoopback) {
    final login = request.headers['tailscale-user-login']?.trim() ?? '';
    if (login.isNotEmpty && login.length <= 200) {
      return 'tailscale:${login.replaceAll(RegExp(r'[\x00-\x20\x7f]'), '')}';
    }
  }
  return peer.address;
}

Handler buildHandler(ServerContext context) {
  final router = Router()
    ..get('/health', (Request request) => _health(context))
    ..post('/api/login', (Request request) => _login(context, request))
    ..post('/api/logout', _authed(context, _logout))
    ..get('/api/session', _authed(context, _session))
    ..get('/api/workspace', _authed(context, _getWorkspace))
    ..get('/api/workspace/revision', _authed(context, _getRevision))
    ..put('/api/workspace', _authed(context, _putWorkspace));

  final web = context.config.webRoot;
  final Handler fallback = web.existsSync()
      ? createStaticHandler(web.path, defaultDocument: 'index.html')
      : (Request request) => _error(404, 'not_found', 'Not found.');

  return const Pipeline()
      .addMiddleware(_noCacheApi)
      .addHandler((Request request) {
        // API paths are answered by the router only, never the web app.
        final path = '/${request.url.path}';
        return path == '/health' || path.startsWith('/api/')
            ? router.call(request)
            : fallback(request);
      });
}

/// API answers are never cached; every answer gets security headers.
Middleware get _noCacheApi =>
    (inner) => (request) async {
      final response = await inner(request);
      final path = '/${request.url.path}';
      return response.change(
        headers: {
          if (path == '/health' || path.startsWith('/api/'))
            'Cache-Control': 'no-store',
          'Strict-Transport-Security': 'max-age=31536000',
          'X-Content-Type-Options': 'nosniff',
          'X-Frame-Options': 'DENY',
          'Referrer-Policy': 'no-referrer',
        },
      );
    };

typedef _AuthedHandler =
    FutureOr<Response> Function(
      ServerContext context,
      Request request,
      String token,
      Session session,
    );

Handler _authed(ServerContext context, _AuthedHandler handler) =>
    (Request request) async {
      final header = request.headers['authorization'] ?? '';
      final token = header.startsWith('Bearer ') ? header.substring(7) : '';
      final session = token.isEmpty
          ? null
          : await context.sessions.check(token);
      if (session == null) {
        return _error(401, 'unauthorized', 'Sign in again.');
      }
      return handler(context, request, token, session);
    };

Response _json(int status, Object body) => Response(
  status,
  body: jsonEncode(body),
  headers: {'Content-Type': 'application/json; charset=utf-8'},
);

Response _error(int status, String code, String message) =>
    _json(status, {'error': code, 'message': message});

/// Reads the body, or null when it is larger than [limit] bytes.
Future<String?> _readBody(Request request, int limit) async {
  final declared = request.contentLength;
  if (declared != null && declared > limit) return null;
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in request.read()) {
    bytes.add(chunk);
    if (bytes.length > limit) return null;
  }
  return utf8.decode(bytes.takeBytes(), allowMalformed: false);
}

// ------------------------------------------------------------------ Handlers

Response _health(ServerContext context) => _json(200, {
  'status': 'ok',
  'version': serverVersion,
  'time': DateTime.now().toUtc().toIso8601String(),
  'startedAt': context.startedAt.toIso8601String(),
  'revision': context.store.revision,
});

Future<Response> _login(ServerContext context, Request request) async {
  final address = clientAddress(request);
  final wait = context.limiter.lockedFor(address);
  if (wait != null) {
    context.audit.write(address, 'login_blocked');
    return _json(429, {
      'error': 'locked',
      'message': 'Too many wrong passwords. Try again in '
          '${(wait.inSeconds / 60).ceil()} minute(s).',
      'retryAfterSeconds': wait.inSeconds,
    });
  }
  final String? body;
  try {
    body = await _readBody(request, _maxSmallBody);
  } on FormatException {
    return _error(400, 'bad_request', 'Invalid request.');
  }
  if (body == null) return _error(413, 'too_large', 'Request too large.');
  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } on FormatException {
    return _error(400, 'bad_request', 'Invalid request.');
  }
  if (decoded is! Map<String, dynamic> || decoded['password'] is! String) {
    return _error(400, 'bad_request', 'Invalid request.');
  }
  final device = (decoded['device'] as String? ?? 'Unknown device')
      .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '');
  final shortDevice = device.length > 80 ? device.substring(0, 80) : device;
  if (!verifyPassword(
    decoded['password'] as String,
    context.config.adminPasswordHash,
  )) {
    final locked = context.limiter.fail(address);
    context.audit.write(address, locked ? 'login_locked' : 'login_failed');
    return _error(401, 'wrong_password', 'Wrong password.');
  }
  context.limiter.succeed(address);
  final token = await context.sessions.create(shortDevice);
  context.audit.write(address, 'login', shortDevice);
  return _json(200, {'token': token});
}

Future<Response> _logout(
  ServerContext context,
  Request request,
  String token,
  Session session,
) async {
  await context.sessions.remove(token);
  context.audit.write(clientAddress(request), 'logout', session.device);
  return _json(200, {'ok': true});
}

Response _session(
  ServerContext context,
  Request request,
  String token,
  Session session,
) => _json(200, {
  'ok': true,
  'device': session.device,
  'revision': context.store.revision,
});

Response _getWorkspace(
  ServerContext context,
  Request request,
  String token,
  Session session,
) {
  final store = context.store;
  // The data is already JSON text; splice it in instead of re-encoding.
  return Response.ok(
    '{"revision":${store.revision},"data":${store.dataText}}',
    headers: {'Content-Type': 'application/json; charset=utf-8'},
  );
}

Response _getRevision(
  ServerContext context,
  Request request,
  String token,
  Session session,
) => _json(200, {'revision': context.store.revision});

Future<Response> _putWorkspace(
  ServerContext context,
  Request request,
  String token,
  Session session,
) async {
  final String? body;
  try {
    body = await _readBody(request, _maxWorkspaceBytes);
  } on FormatException {
    return _error(400, 'bad_request', 'Invalid request.');
  }
  if (body == null) return _error(413, 'too_large', 'Workspace too large.');
  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } on FormatException {
    return _error(400, 'bad_request', 'Invalid JSON.');
  }
  if (decoded is! Map<String, dynamic> ||
      decoded['base'] is! int ||
      decoded['data'] is! Map<String, dynamic> ||
      (decoded['data'] as Map)['employees'] is! List ||
      (decoded['data'] as Map)['punches'] is! List) {
    return _error(400, 'bad_request', 'Invalid workspace.');
  }
  try {
    final result = await context.store.save(
      decoded['base'] as int,
      decoded['data'] as Map<String, dynamic>,
      initial: decoded['initial'] == true,
    );
    final merged = result.merged;
    return Response.ok(
      merged == null
          ? '{"revision":${result.revision}}'
          : '{"revision":${result.revision},"data":${context.store.dataText}}',
      headers: {'Content-Type': 'application/json; charset=utf-8'},
    );
  } on SaveConflict catch (conflict) {
    context.audit.write(
      clientAddress(request),
      'save_conflict',
      '${session.device}: ${conflict.reason}',
    );
    return _json(409, {
      'error': 'conflict',
      'revision': conflict.revision,
      'message': 'Someone else changed the same record. '
          'The latest data was loaded; please make your change again.',
    });
  }
}
