import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'components.dart';
import 'device_name.dart';
import 'server_api.dart';
import 'workforce.dart';

/// An example Tailscale address, shown as a hint (each tailnet has its own).
const exampleServerUrl = 'https://factory-pc.your-tailnet.ts.net';

/// The factory server as seen from the factory PC itself.
const factoryServerUrl = 'http://127.0.0.1:8080';

/// Whether this app uses the factory server, and how to reach it.
///
/// The address is kept in ordinary preferences; the sign-in token is kept in
/// the operating system's secure storage (Windows Credential Manager).
class ConnectionSettings {
  ConnectionSettings(this.preferences, {FlutterSecureStorage? secure})
    : _secure = secure ?? const FlutterSecureStorage();

  final SharedPreferences preferences;
  final FlutterSecureStorage _secure;

  static const _modeKey = 'server-connection-enabled';
  static const _urlKey = 'server-connection-url';
  static const _tokenKey = 'server-session-token';

  /// The web app is always served by the factory server itself.
  bool get useServer => kIsWeb || (preferences.getBool(_modeKey) ?? false);

  String get url => kIsWeb
      ? Uri.base.origin
      : preferences.getString(_urlKey) ?? '';

  Future<String?> readToken() async {
    try {
      return await _secure.read(key: _tokenKey);
    } catch (_) {
      return null; // Unreadable secure storage only means signing in again.
    }
  }

  Future<void> connect(String url, String token) async {
    await _secure.write(key: _tokenKey, value: token);
    await preferences.setString(_urlKey, normalizeServerUrl(url).toString());
    await preferences.setBool(_modeKey, true);
  }

  /// Goes back to data on this computer. The server address is remembered.
  Future<void> disconnect() async {
    await preferences.setBool(_modeKey, false);
    try {
      await _secure.delete(key: _tokenKey);
    } catch (_) {}
  }

  ServerApi api({String? url, String? token}) =>
      ServerApi(url ?? this.url, token: token);
}

/// Null when [text] is an acceptable server address, otherwise the problem.
String? checkServerUrl(String text) {
  final value = text.trim();
  if (value.isEmpty) return 'Enter the server address.';
  final Uri uri;
  try {
    uri = normalizeServerUrl(value);
  } on FormatException {
    return 'This is not a valid address.';
  }
  if (uri.host.isEmpty) return 'This is not a valid address.';
  if (uri.scheme == 'https') return null;
  if (uri.scheme == 'http' && isLoopbackServer(uri)) return null;
  return 'Use an https:// address (http:// only for 127.0.0.1 on the factory PC).';
}

/// Lets any screen restart the app, for example after connecting.
class AppRestart extends InheritedWidget {
  const AppRestart({super.key, required this.restart, required super.child});
  final VoidCallback restart;

  static void of(BuildContext context) => context
      .getInheritedWidgetOfExactType<AppRestart>()
      ?.restart();

  @override
  bool updateShouldNotify(AppRestart oldWidget) => false;
}

// ----------------------------------------------------------- Startup screen

/// Shown at launch while connecting, when sign-in is needed, or when the
/// server cannot be reached.
class ServerGate extends StatefulWidget {
  const ServerGate({
    super.key,
    required this.settings,
    required this.connecting,
    required this.problem,
    required this.onSignedIn,
    required this.onRetry,
  });

  final ConnectionSettings settings;
  final bool connecting;

  /// Why the app could not open; a sign-in problem shows the password box.
  final ServerException? problem;
  final VoidCallback onSignedIn, onRetry;

  @override
  State<ServerGate> createState() => _ServerGateState();
}

class _ServerGateState extends State<ServerGate> {
  final password = TextEditingController();
  bool busy = false;
  String? error;

  @override
  void dispose() {
    password.dispose();
    super.dispose();
  }

  bool get _needsSignIn =>
      widget.problem?.problem == ServerProblem.signedOut ||
      widget.problem?.problem == ServerProblem.wrongPassword;

  Future<void> _signIn() async {
    if (busy || password.text.isEmpty) return;
    setState(() {
      busy = true;
      error = null;
    });
    final api = widget.settings.api();
    try {
      final token = await api.login(password.text, deviceName());
      await widget.settings.connect(widget.settings.url, token);
      widget.onSignedIn();
    } on ServerException catch (problem) {
      if (mounted) setState(() => error = problem.message);
      password.clear();
    } finally {
      api.close();
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _useThisComputer() async {
    await widget.settings.disconnect();
    widget.onRetry();
  }

  @override
  Widget build(BuildContext context) {
    final problem = widget.problem;
    final signIn = _needsSignIn;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Surface(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const BrandLogo(size: 44),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          brandName,
                          style: type(19, weight: FontWeight.w600, tracking: -.3),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  Text(
                    widget.connecting
                        ? 'Connecting to the factory server…'
                        : signIn
                        ? 'Sign in to the factory server'
                        : 'Cannot open the factory server',
                    style: type(16, weight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  SelectableText(
                    widget.settings.url,
                    style: type(12.5, color: muted),
                  ),
                  const SizedBox(height: 18),
                  if (widget.connecting)
                    const Center(
                      child: SizedBox.square(
                        dimension: 26,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.6,
                          color: teal,
                        ),
                      ),
                    )
                  else if (signIn) ...[
                    TextField(
                      controller: password,
                      autofocus: true,
                      obscureText: true,
                      enabled: !busy,
                      onSubmitted: (_) => _signIn(),
                      decoration: InputDecoration(
                        labelText: 'Admin password',
                        errorText: error,
                        errorMaxLines: 3,
                      ),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: busy ? null : _signIn,
                      icon: busy
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: white,
                              ),
                            )
                          : const Icon(Icons.login_rounded, size: 17),
                      label: const Text('Sign in'),
                    ),
                  ] else ...[
                    Text(
                      problem?.message ?? 'The server could not be reached.',
                      style: type(13, color: muted, height: 1.4),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: widget.onRetry,
                      icon: const Icon(Icons.refresh_rounded, size: 17),
                      label: const Text('Try again'),
                    ),
                  ],
                  if (!widget.connecting && !kIsWeb) ...[
                    const SizedBox(height: 10),
                    TextButton(
                      onPressed: busy ? null : _useThisComputer,
                      child: const Text('Use data on this computer instead'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------ Settings: connect

/// Connects this computer to the factory server. Returns true when connected
/// (the caller then restarts the app).
class ServerConnectDialog extends StatefulWidget {
  const ServerConnectDialog({
    super.key,
    required this.settings,
    required this.store,
  });
  final ConnectionSettings settings;
  final Workforce store;

  @override
  State<ServerConnectDialog> createState() => _ServerConnectDialogState();
}

class _ServerConnectDialogState extends State<ServerConnectDialog> {
  late final url = TextEditingController(text: widget.settings.url);
  final password = TextEditingController();
  bool busy = false;
  String? urlError, error;

  @override
  void dispose() {
    url.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (busy) return;
    final problem = checkServerUrl(url.text);
    setState(() {
      urlError = problem;
      error = password.text.isEmpty && problem == null
          ? 'Enter the admin password.'
          : null;
    });
    if (problem != null || password.text.isEmpty) return;
    setState(() => busy = true);
    final api = widget.settings.api(url: url.text);
    try {
      final token = await api.login(password.text, deviceName());
      final current = await api.workspace();
      final store = widget.store;
      final hasLocalData =
          !store.isRemote &&
          (store.employees.isNotEmpty || store.punches.isNotEmpty);
      if (hasLocalData && mounted) {
        final empty = current.revision == 0;
        final go = await _confirm(empty);
        if (go == null) return;
        if (empty && go) {
          await api.save(0, store.snapshotJson(), initial: true);
        }
      }
      await widget.settings.connect(url.text, token);
      if (mounted) Navigator.pop(context, true);
    } on ServerException catch (problem) {
      if (mounted) setState(() => error = problem.message);
    } finally {
      api.close();
      if (mounted) setState(() => busy = false);
    }
  }

  /// For an empty server: true to copy this computer's data there, false to
  /// start empty. For a server with data: true to continue. Null cancels.
  Future<bool?> _confirm(bool serverEmpty) {
    final store = widget.store;
    final counts =
        '${store.employees.length} employees and ${store.punches.length} punches';
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          serverEmpty ? 'Copy this computer\'s data?' : 'Use the server\'s data?',
        ),
        content: SizedBox(
          width: 380,
          child: Text(
            serverEmpty
                ? 'The server is empty. Copy this computer\'s workspace ($counts) to the server so every computer can use it?'
                : 'The server already has data. While connected, this computer shows the server\'s data. Its own copy ($counts) stays saved here, unchanged, and comes back if you disconnect.',
            style: type(13, color: muted, height: 1.45),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          if (serverEmpty)
            OutlinedButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Start empty'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(serverEmpty ? 'Copy data' : 'Continue'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Connect to the factory server'),
    content: SizedBox(
      width: 400,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Every connected computer shares the same employees, punches and payroll.',
            style: type(13, color: muted, height: 1.4),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: url,
            enabled: !busy,
            decoration: InputDecoration(
              labelText: 'Server address',
              hintText: exampleServerUrl,
              helperText:
                  'Factory PC: $factoryServerUrl\n'
                  'Laptop: the ts.net address SETUP_TAILSCALE showed',
              helperMaxLines: 2,
              errorText: urlError,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: password,
            enabled: !busy,
            obscureText: true,
            autofocus: true,
            onSubmitted: (_) => _connect(),
            decoration: InputDecoration(
              labelText: 'Admin password',
              errorText: error,
              errorMaxLines: 3,
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: busy ? null : () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: busy ? null : _connect,
        child: busy
            ? const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: white),
              )
            : const Text('Connect'),
      ),
    ],
  );
}
