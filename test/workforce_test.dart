import 'package:biometric_attendance/workforce.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Employee _employee(String id) => Employee(
  id: id,
  name: 'Worker $id',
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

void main() {
  test(
    'Out-of-order punches are indexed by time across day boundaries',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = Workforce(await SharedPreferences.getInstance());
      final employee = _employee('A1');
      await store.saveEmployee(employee);
      // Imported newest first; the overnight session spans three days.
      await store.importCsv(
        'deviceUserId,timestamp,direction\n'
        'A1,2026-03-04T06:00:00,out\n'
        'A1,2026-03-02T22:00:00,in\n'
        'A1,2026-03-02T23:00:00,in\n'
        'A1,2026-03-01T10:00:00,out\n',
      );

      final before = store.workDay(employee, DateTime(2026, 3, 1));
      expect(before.unmatchedExits, 1);
      expect(before.minutes, 0);

      final start = store.workDay(employee, DateTime(2026, 3, 2));
      expect(start.firstIn, DateTime(2026, 3, 2, 22));
      expect(start.minutes, 120);

      final middle = store.workDay(employee, DateTime(2026, 3, 3));
      expect(middle.firstIn, isNull);
      expect(middle.minutes, 24 * 60);
      expect(middle.openSince, isNull);

      final end = store.workDay(employee, DateTime(2026, 3, 4));
      expect(end.minutes, 6 * 60);
      expect(end.lastOut, DateTime(2026, 3, 4, 6));
      expect(
        store
            .punchesFor('A1', DateTime(2026, 3, 2), DateTime(2026, 3, 3))
            .map((punch) => punch.time),
        [DateTime(2026, 3, 2, 22), DateTime(2026, 3, 2, 23)],
      );
      expect(store.latestPunches(1).single.time, DateTime(2026, 3, 4, 6));
    },
  );

  test('Unlinked device IDs are listed newest first', () async {
    SharedPreferences.setMockInitialValues({});
    final store = Workforce(await SharedPreferences.getInstance());
    await store.saveEmployee(_employee('known'));
    await store.importCsv(
      'deviceUserId,timestamp,direction\n'
      'old,2026-03-01T09:00:00,in\n'
      'known,2026-03-05T09:00:00,in\n'
      'new,2026-03-03T09:00:00,in\n'
      'old,2026-03-01T17:00:00,out\n',
    );
    expect(store.unlinkedIds, ['new', 'old']);
    expect(store.unlinkedCount, 3);
  });

  test('Unreadable saved data is backed up instead of crashing', () async {
    SharedPreferences.setMockInitialValues({
      'shiftline-workforce-v1': '{not json',
    });
    final preferences = await SharedPreferences.getInstance();
    final store = Workforce(preferences);
    expect(store.employees, isEmpty);
    await store.persistMigration();
    expect(store.storageWasUnreadable, isTrue);
    final backups = preferences.getKeys().where(
      (key) => key.startsWith('shiftline-workforce-v1-unreadable-'),
    );
    expect(backups, hasLength(1));
    expect(preferences.getString(backups.single), '{not json');
  });
}
