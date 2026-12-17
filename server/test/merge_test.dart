import 'package:ms_laboratories_server/merge.dart';
import 'package:test/test.dart';

Map<String, dynamic> employee(String id, String name) => {
  'id': id,
  'name': name,
};

Map<String, dynamic> punch(String id, String time) => {
  'deviceUserId': id,
  'timestamp': time,
  'direction': 'in',
  'source': 'DigitalPersona 4500',
};

Map<String, dynamic> workspace({
  List<Map<String, dynamic>> employees = const [],
  List<Map<String, dynamic>> punches = const [],
  Map<String, dynamic>? settings,
}) => {
  'employees': employees,
  'punches': punches,
  'settings': settings ?? {'graceMinutes': 10},
};

void main() {
  test('punches from the kiosk and an employee edit from the laptop combine', () {
    final base = workspace(employees: [employee('1', 'Ali')]);
    final server = workspace(
      employees: [employee('1', 'Ali')],
      punches: [punch('1', '2026-12-14T04:00:00.000Z')],
    );
    final client = workspace(
      employees: [employee('1', 'Ali Khan'), employee('2', 'Sara')],
    );
    final merged = mergeWorkspace(base, server, client);
    expect(merged['employees'], [employee('1', 'Ali Khan'), employee('2', 'Sara')]);
    expect(merged['punches'], [punch('1', '2026-12-14T04:00:00.000Z')]);
  });

  test('punches added on both sides are all kept', () {
    final base = workspace(punches: [punch('1', 'a')]);
    final server = workspace(punches: [punch('1', 'a'), punch('2', 'b')]);
    final client = workspace(punches: [punch('1', 'a'), punch('3', 'c')]);
    expect(mergeWorkspace(base, server, client)['punches'], [
      punch('1', 'a'),
      punch('3', 'c'),
      punch('2', 'b'),
    ]);
  });

  test('a record deleted on one side and untouched on the other is deleted', () {
    final base = workspace(employees: [employee('1', 'A'), employee('2', 'B')]);
    final server = workspace(employees: [employee('1', 'A')]);
    final client = workspace(
      employees: [employee('1', 'A'), employee('2', 'B'), employee('3', 'C')],
    );
    expect(
      mergeWorkspace(base, server, client)['employees'],
      [employee('1', 'A'), employee('3', 'C')],
    );
  });

  test('the same record changed differently on both sides conflicts', () {
    final base = workspace(employees: [employee('1', 'A')]);
    final server = workspace(employees: [employee('1', 'B')]);
    final client = workspace(employees: [employee('1', 'C')]);
    expect(
      () => mergeWorkspace(base, server, client),
      throwsA(isA<MergeConflict>()),
    );
  });

  test('the same change on both sides is not a conflict', () {
    final base = workspace(employees: [employee('1', 'A')]);
    final both = workspace(employees: [employee('1', 'B')]);
    expect(mergeWorkspace(base, both, both)['employees'], [employee('1', 'B')]);
  });

  test('settings changed on one side only win; on both sides conflict', () {
    final base = workspace();
    final server = workspace(settings: {'graceMinutes': 15});
    expect(mergeWorkspace(base, server, base)['settings'], {'graceMinutes': 15});
    expect(
      () => mergeWorkspace(base, server, workspace(settings: {'graceMinutes': 5})),
      throwsA(isA<MergeConflict>()),
    );
  });

  test('key order does not count as a change', () {
    final base = workspace(employees: [{'id': '1', 'name': 'A'}]);
    final server = workspace(employees: [{'name': 'A', 'id': '1'}]);
    final client = workspace(employees: [{'id': '1', 'name': 'Z'}]);
    expect(mergeWorkspace(base, server, client)['employees'], [
      {'id': '1', 'name': 'Z'},
    ]);
  });

  test('a value removed on one side (PIN turned off) stays removed', () {
    final base = {...workspace(), 'displayLock': {'salt': 's', 'hash': 'h'}};
    final client = workspace();
    expect(mergeWorkspace(base, base, client).containsKey('displayLock'), isFalse);
  });
}
