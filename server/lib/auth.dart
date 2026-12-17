import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

// ----------------------------------------------------------- Password hashes

const defaultIterations = 120000;

/// `pbkdf2-sha256$iterations$salt$hash` (salt and hash in base64).
String hashPassword(String password, {int iterations = defaultIterations}) {
  final salt = _randomBytes(16);
  final hash = _pbkdf2(utf8.encode(password), salt, iterations);
  return 'pbkdf2-sha256\$$iterations\$${base64Encode(salt)}\$${base64Encode(hash)}';
}

bool verifyPassword(String password, String stored) {
  final parts = stored.split(r'$');
  if (parts.length != 4 || parts[0] != 'pbkdf2-sha256') return false;
  final iterations = int.tryParse(parts[1]);
  if (iterations == null || iterations < 1 || iterations > 5000000) {
    return false;
  }
  try {
    final salt = base64Decode(parts[2]);
    final expected = base64Decode(parts[3]);
    return constantTimeEquals(
      _pbkdf2(utf8.encode(password), salt, iterations),
      expected,
    );
  } on FormatException {
    return false;
  }
}

bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var difference = 0;
  for (var i = 0; i < a.length; i++) {
    difference |= a[i] ^ b[i];
  }
  return difference == 0;
}

/// PBKDF2-HMAC-SHA256 with one 32-byte block.
Uint8List _pbkdf2(List<int> password, List<int> salt, int iterations) {
  final hmac = Hmac(sha256, password);
  var block = hmac.convert([...salt, 0, 0, 0, 1]).bytes;
  final result = Uint8List.fromList(block);
  for (var i = 1; i < iterations; i++) {
    block = hmac.convert(block).bytes;
    for (var j = 0; j < result.length; j++) {
      result[j] ^= block[j];
    }
  }
  return result;
}

final _random = Random.secure();
Uint8List _randomBytes(int length) =>
    Uint8List.fromList(List<int>.generate(length, (_) => _random.nextInt(256)));

// ------------------------------------------------------------------ Sessions

class Session {
  Session(this.hash, this.device, this.created, this.lastUsed);
  final String hash, device;
  final DateTime created;
  DateTime lastUsed;

  Map<String, Object> toJson() => {
    'hash': hash,
    'device': device,
    'created': created.toIso8601String(),
    'lastUsed': lastUsed.toIso8601String(),
  };
}

/// Login tokens. Only a SHA-256 of each token is stored, in sessions.json, so
/// signed-in computers stay signed in across server restarts.
class SessionStore {
  SessionStore(this.file, {required this.lifetime, DateTime Function()? clock})
    : _now = clock ?? DateTime.now;

  final File file;

  /// A session ends after this long without use.
  final Duration lifetime;
  final DateTime Function() _now;
  final Map<String, Session> _sessions = {};

  Future<void> open() async {
    if (!await file.exists()) return;
    try {
      final list = jsonDecode(await file.readAsString()) as List;
      for (final entry in list.cast<Map<String, dynamic>>()) {
        final session = Session(
          entry['hash'] as String,
          entry['device'] as String? ?? '',
          DateTime.parse(entry['created'] as String),
          DateTime.parse(entry['lastUsed'] as String),
        );
        _sessions[session.hash] = session;
      }
    } catch (_) {
      // A damaged file only means everyone signs in again.
      _sessions.clear();
    }
  }

  /// Creates a session and returns its token (shown to the client once).
  Future<String> create(String device) async {
    final token = base64Url.encode(_randomBytes(32)).replaceAll('=', '');
    final now = _now().toUtc();
    final hash = _hash(token);
    _sessions[hash] = Session(hash, device, now, now);
    await _persist();
    return token;
  }

  /// The session for [token], or null when unknown or expired.
  Future<Session?> check(String token) async {
    final session = _sessions[_hash(token)];
    if (session == null) return null;
    final now = _now().toUtc();
    if (now.difference(session.lastUsed) > lifetime) {
      _sessions.remove(session.hash);
      await _persist();
      return null;
    }
    if (now.difference(session.lastUsed) > const Duration(hours: 1)) {
      session.lastUsed = now;
      await _persist();
    }
    return session;
  }

  Future<void> remove(String token) async {
    if (_sessions.remove(_hash(token)) != null) await _persist();
  }

  int get count => _sessions.length;

  static String _hash(String token) =>
      sha256.convert(utf8.encode(token)).toString();

  Future<void> _persist() async {
    final now = _now().toUtc();
    _sessions.removeWhere((_, s) => now.difference(s.lastUsed) > lifetime);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      jsonEncode(_sessions.values.map((s) => s.toJson()).toList()),
      flush: true,
    );
    await temp.rename(file.path);
  }
}

// ------------------------------------------------------------------- Lockout

/// After [maxFailures] wrong passwords from one address, that address is
/// locked out for [lockFor].
class LoginLimiter {
  LoginLimiter({
    this.maxFailures = 5,
    this.lockFor = const Duration(minutes: 5),
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  final int maxFailures;
  final Duration lockFor;
  final DateTime Function() _now;
  final Map<String, ({int failures, DateTime? lockedUntil})> _state = {};

  /// How long [address] must still wait, or null when it may try.
  Duration? lockedFor(String address) {
    final until = _state[address]?.lockedUntil;
    if (until == null) return null;
    final left = until.difference(_now());
    if (left > Duration.zero) return left;
    _state.remove(address);
    return null;
  }

  /// Records a wrong password; true when this failure locked the address.
  bool fail(String address) {
    final failures = (_state[address]?.failures ?? 0) + 1;
    final locked = failures >= maxFailures;
    _state[address] = (
      failures: locked ? 0 : failures,
      lockedUntil: locked ? _now().add(lockFor) : null,
    );
    if (_state.length > 10000) _state.remove(_state.keys.first);
    return locked;
  }

  void succeed(String address) => _state.remove(address);
}

// ----------------------------------------------------------------- Audit log

/// Appends one line per security event to audit.log (rotated at 5 MB).
class AuditLog {
  AuditLog(this.file);
  final File file;

  void write(String address, String event, [String detail = '']) {
    try {
      if (file.existsSync() && file.lengthSync() > 5 * 1024 * 1024) {
        file.renameSync('${file.path}.1');
      }
      final clean = detail.replaceAll(RegExp(r'[\r\n\t]'), ' ');
      file.writeAsStringSync(
        '${DateTime.now().toUtc().toIso8601String()}\t$address\t$event\t$clean\n',
        mode: FileMode.append,
      );
    } on FileSystemException {
      stderr.writeln('Could not write the audit log.');
    }
  }
}
