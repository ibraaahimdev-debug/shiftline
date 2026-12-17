import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// What went wrong talking to the factory server.
enum ServerProblem {
  /// No internet, Tailscale off, factory PC off, or a timeout.
  noInternet,

  /// The factory PC answers but its attendance server does not (HTTP 502).
  offline,

  /// The address refused the request or is not the attendance server.
  blocked,
  wrongPassword,

  /// Too many wrong passwords; wait a few minutes.
  locked,

  /// The saved sign-in is no longer valid.
  signedOut,

  /// Someone else changed the same record.
  conflict,

  /// Anything else the server reported.
  server,
}

class ServerException implements Exception {
  const ServerException(this.problem, this.message, {this.statusCode});
  final ServerProblem problem;
  final String message;
  final int? statusCode;
  @override
  String toString() => message;
}

/// The factory server's HTTP API.
class ServerApi {
  ServerApi(String url, {this.token, http.Client? client, this.extraHeaders})
    : baseUrl = normalizeServerUrl(url),
      _client = client ?? http.Client();

  final Uri baseUrl;
  final http.Client _client;
  String? token;

  /// Added to every request.
  final Map<String, String> Function()? extraHeaders;

  static const _timeout = Duration(seconds: 20);
  static const _uploadTimeout = Duration(seconds: 90);

  /// Signs in and remembers the returned token.
  Future<String> login(String password, String device) async {
    final body = await _send(
      'POST',
      '/api/login',
      body: jsonEncode({'password': password, 'device': device}),
      authed: false,
    );
    final token = (jsonDecode(body) as Map<String, dynamic>)['token'];
    if (token is! String || token.isEmpty) {
      throw const ServerException(
        ServerProblem.server,
        'The server sent an unexpected answer.',
      );
    }
    return this.token = token;
  }

  Future<void> logout() => _send('POST', '/api/logout');

  /// Confirms the saved sign-in still works.
  Future<void> checkSession() => _send('GET', '/api/session');

  Future<Map<String, dynamic>> health() async =>
      jsonDecode(await _send('GET', '/health', authed: false))
          as Map<String, dynamic>;

  /// The whole workspace; text is `null` when the server holds no data yet.
  Future<({int revision, String text})> workspace() async =>
      _splitWorkspace(await _send('GET', '/api/workspace'));

  Future<int> revision() async =>
      (jsonDecode(await _send('GET', '/api/workspace/revision'))
              as Map<String, dynamic>)['revision']
          as int;

  /// Saves [snapshot] (JSON text) made from revision [base]. Returns the new
  /// revision and, when the server merged in other changes, the result.
  Future<({int revision, String? merged})> save(
    int base,
    String snapshot, {
    bool initial = false,
  }) async {
    final body = await _send(
      'PUT',
      '/api/workspace',
      body: initial
          ? '{"base":$base,"initial":true,"data":$snapshot}'
          : '{"base":$base,"data":$snapshot}',
      timeout: _uploadTimeout,
    );
    if (body.startsWith('{"revision":') && !body.contains('"data"')) {
      return (
        revision:
            (jsonDecode(body) as Map<String, dynamic>)['revision'] as int,
        merged: null,
      );
    }
    final split = _splitWorkspace(body);
    return (revision: split.revision, merged: split.text);
  }

  /// Splits `{"revision":N,"data":...}` without decoding and re-encoding a
  /// workspace that may be several megabytes.
  static ({int revision, String text}) _splitWorkspace(String body) {
    final head = RegExp(r'^\{"revision":(\d+),"data":').firstMatch(body);
    if (head != null && body.endsWith('}')) {
      return (
        revision: int.parse(head.group(1)!),
        text: body.substring(head.end, body.length - 1),
      );
    }
    final decoded = jsonDecode(body) as Map<String, dynamic>;
    return (
      revision: decoded['revision'] as int,
      text: jsonEncode(decoded['data']),
    );
  }

  Future<String> _send(
    String method,
    String path, {
    String? body,
    bool authed = true,
    Duration timeout = _timeout,
  }) async {
    final request = http.Request(method, baseUrl.resolve(path))
      ..followRedirects = false
      ..headers.addAll({
        'Accept': 'application/json',
        ...?extraHeaders?.call(),
        if (authed && token != null) 'Authorization': 'Bearer $token',
        if (body != null) 'Content-Type': 'application/json; charset=utf-8',
      });
    if (body != null) request.bodyBytes = utf8.encode(body);
    final http.Response response;
    try {
      response = await http.Response.fromStream(
        await _client.send(request).timeout(timeout),
      ).timeout(timeout);
    } on TimeoutException {
      throw const ServerException(
        ServerProblem.noInternet,
        'The factory server did not answer in time. Check that Tailscale is connected on this computer and the factory PC is switched on.',
      );
    } on Exception {
      // http wraps socket, DNS and TLS failures in ClientException.
      throw const ServerException(
        ServerProblem.noInternet,
        'Cannot reach the factory server. Check the internet connection, that Tailscale is connected on this computer, and that the factory PC is switched on.',
      );
    }
    return checkResponse(response);
  }

  /// Turns an HTTP response into its body, or a [ServerException].
  static String checkResponse(http.Response response) {
    final status = response.statusCode;
    final type = response.headers['content-type'] ?? '';
    final json = type.contains('application/json');
    Map<String, dynamic>? error;
    if (json) {
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) error = decoded;
      } on FormatException {
        // Treated as an unexpected answer below.
      }
    }
    if (status >= 200 && status < 300 && json) return response.body;

    final code = error?['error'];
    final message = error?['message'] as String?;
    ServerException fail(ServerProblem problem, String text) =>
        ServerException(problem, text, statusCode: status);

    if (code == 'wrong_password') {
      throw fail(ServerProblem.wrongPassword, 'Wrong password.');
    }
    if (code == 'locked') {
      throw fail(ServerProblem.locked, message ?? 'Too many attempts.');
    }
    if (code == 'unauthorized') {
      throw fail(
        ServerProblem.signedOut,
        'Signed out of the server. Sign in again in Settings > Server connection.',
      );
    }
    if (code == 'conflict') {
      throw fail(
        ServerProblem.conflict,
        message ?? 'Someone else changed the same record. Please try again.',
      );
    }
    // Tailscale Serve answers 502 when it is up but the server behind it
    // (the MSLabServer service) is not.
    final gatewayDown =
        status == 502 || status == 503 || status == 504 || status == 530;
    if (gatewayDown && !json) {
      throw fail(
        ServerProblem.offline,
        'The factory PC is reachable, but the attendance server on it is not '
        'answering (HTTP $status). Check that the MSLabServer service is running.',
      );
    }
    if (status == 403 || (status >= 300 && status < 400)) {
      throw fail(
        ServerProblem.blocked,
        'The server address refused the request (HTTP $status). Check the server address.',
      );
    }
    if (!json && status >= 200 && status < 300) {
      throw fail(
        ServerProblem.blocked,
        'The address answered with a web page instead of the attendance server. '
        'Check the server address.',
      );
    }
    throw fail(
      ServerProblem.server,
      message ?? 'The server reported an error (HTTP $status).',
    );
  }

  void close() => _client.close();
}

/// Adds https:// when missing and removes a trailing slash or path.
Uri normalizeServerUrl(String url) {
  var text = url.trim();
  if (!text.contains('://')) text = 'https://$text';
  final uri = Uri.parse(text);
  return Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
  );
}

/// True for addresses on this same computer, such as http://127.0.0.1:8080.
bool isLoopbackServer(Uri url) =>
    url.host == '127.0.0.1' || url.host == 'localhost' || url.host == '::1';
