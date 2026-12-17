import 'dart:convert';

/// Both sides changed the same record in different ways.
class MergeConflict implements Exception {
  MergeConflict(this.section);
  final String section;
  @override
  String toString() => 'MergeConflict($section)';
}

typedef _Identity = String Function(Map<String, dynamic> record);

/// Lists of records that are merged record by record. Each record is matched
/// across versions by its identity, so two computers can add or edit
/// different records at the same time without overwriting each other.
final Map<String, _Identity> _collections = {
  'employees': (r) => '${r['id']}',
  'paidLeave': (r) => '${r['id']}',
  'punches': (r) =>
      jsonEncode([r['deviceUserId'], r['timestamp'], r['direction']]),
  'salaryCheckouts': (r) => jsonEncode([r['employeeId'], r['month']]),
};

/// Three-way merge of workspace snapshots.
///
/// [base] is the version the client started from, [server] is what the server
/// holds now and [client] is what the client wants to save. Changes made on
/// only one side win; identical changes are fine; different changes to the
/// same record (or the same setting) throw [MergeConflict].
Map<String, dynamic> mergeWorkspace(
  Map<String, dynamic> base,
  Map<String, dynamic> server,
  Map<String, dynamic> client,
) {
  final keys = <String>{...client.keys, ...server.keys, ...base.keys};
  final result = <String, dynamic>{};
  for (final key in keys) {
    final identity = _collections[key];
    final b = _recordList(base[key]);
    final s = _recordList(server[key]);
    final c = _recordList(client[key]);
    final merged = identity != null && b != null && s != null && c != null
        ? _mergeList(key, identity, b, s, c)
        : _mergeValue(key, base[key], server[key], client[key]);
    if (merged != null) result[key] = merged;
  }
  return result;
}

Object? _mergeValue(String key, Object? base, Object? server, Object? client) {
  final b = canonical(base), s = canonical(server), c = canonical(client);
  if (s == b || s == c) return client;
  if (c == b) return server;
  throw MergeConflict(key);
}

/// Null when [value] is not a list of JSON objects (or is missing: treated
/// as an empty list).
List<Map<String, dynamic>>? _recordList(Object? value) {
  if (value == null) return const [];
  if (value is! List) return null;
  if (value.any((entry) => entry is! Map<String, dynamic>)) return null;
  return value.cast<Map<String, dynamic>>();
}

/// Index records by identity, or null when an identity appears twice (then
/// the list is merged as a single value instead).
Map<String, Map<String, dynamic>>? _index(
  List<Map<String, dynamic>> records,
  _Identity identity,
) {
  final result = <String, Map<String, dynamic>>{};
  for (final record in records) {
    if (result.containsKey(identity(record))) return null;
    result[identity(record)] = record;
  }
  return result;
}

List<Map<String, dynamic>> _mergeList(
  String key,
  _Identity identity,
  List<Map<String, dynamic>> base,
  List<Map<String, dynamic>> server,
  List<Map<String, dynamic>> client,
) {
  final b = _index(base, identity);
  final s = _index(server, identity);
  final c = _index(client, identity);
  if (b == null || s == null || c == null) {
    return (_mergeValue(key, base, server, client) as List)
        .cast<Map<String, dynamic>>();
  }
  final result = <Map<String, dynamic>>[];
  // Client order first, then records only the server has, in server order.
  for (final id in [...c.keys, ...s.keys.where((id) => !c.containsKey(id))]) {
    final bv = canonical(b[id]), sv = canonical(s[id]), cv = canonical(c[id]);
    final Map<String, dynamic>? chosen;
    if (sv == bv || sv == cv) {
      chosen = c[id];
    } else if (cv == bv) {
      chosen = s[id];
    } else {
      throw MergeConflict(key);
    }
    if (chosen != null) result.add(chosen);
  }
  return result;
}

/// JSON text with object keys sorted, so equal data compares equal.
String canonical(Object? value) => jsonEncode(_sorted(value));

Object? _sorted(Object? value) => switch (value) {
  final Map<dynamic, dynamic> map => {
    for (final key in map.keys.map((k) => '$k').toList()..sort())
      key: _sorted(map[key]),
  },
  final List<dynamic> list => list.map(_sorted).toList(),
  _ => value,
};
