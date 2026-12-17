import 'dart:convert';

import 'package:biometric_attendance/components.dart';
import 'package:biometric_attendance/main.dart';
import 'package:biometric_attendance/workforce.dart';
import 'package:flutter/material.dart';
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

Future<Workforce> _store([Map<String, Object> values = const {}]) async {
  SharedPreferences.setMockInitialValues(values);
  return Workforce(await SharedPreferences.getInstance());
}

void main() {
  test('A backup restores every record and setting', () async {
    final source = await _store();
    await source.saveEmployee(_employee('A1'));
    await source.importCsv(
      'deviceUserId,timestamp,direction\n'
      'A1,2026-03-02T09:00:00,in\n'
      'A1,2026-03-02T17:00:00,out\n',
    );
    await source.addHoliday(DateTime(2026, 3, 23), 'Pakistan Day');
    await source.setAttendanceRules(weeklyOff: {DateTime.sunday}, grace: 15);
    await source.setDisplayPin('2468');
    final backup = source.exportBackup();

    final target = await _store();
    await target.saveEmployee(_employee('OTHER'));
    final info = Workforce.inspectBackup(backup);
    expect(info.employees, 1);
    expect(info.punches, 2);
    expect(info.createdAt, isNotNull);
    await target.restoreBackup(info);

    expect(target.employees.map((e) => e.id), ['A1']);
    expect(target.punches, hasLength(2));
    expect(target.holidays.single.$2, 'Pakistan Day');
    expect(target.weeklyOffDays, {DateTime.sunday});
    expect(target.graceMinutes, 15);
    expect(target.checkDisplayPin('2468'), isTrue);

    // The restore is saved, so it survives a restart.
    final reopened = Workforce(await SharedPreferences.getInstance());
    expect(reopened.employees.map((e) => e.id), ['A1']);
    expect(reopened.graceMinutes, 15);
  });

  test('Unreadable or damaged backups are rejected before restoring', () {
    expect(
      () => Workforce.inspectBackup('not json'),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => Workforce.inspectBackup('{"hello": 1}'),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => Workforce.inspectBackup(
        jsonEncode({
          'format': Workforce.backupFormat,
          'version': 1,
          'data': {
            'employees': [
              {'id': 'broken'},
            ],
            'punches': [],
          },
        }),
      ),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => Workforce.inspectBackup(
        jsonEncode({
          'format': Workforce.backupFormat,
          'version': 99,
          'data': {'employees': [], 'punches': []},
        }),
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('A raw workspace snapshot can be restored too', () async {
    final info = Workforce.inspectBackup(
      jsonEncode({
        'employees': [_employee('R1').toJson()],
        'punches': [],
      }),
    );
    expect(info.employees, 1);
    expect(info.createdAt, isNull);
  });

  test('Erasing the workspace clears data and settings', () async {
    final store = await _store();
    await store.saveEmployee(_employee('A1'));
    await store.setAttendanceRules(grace: 30);
    await store.resetWorkspace();
    expect(store.employees, isEmpty);
    expect(store.graceMinutes, Workforce.defaultGraceMinutes);
    final reopened = Workforce(await SharedPreferences.getInstance());
    expect(reopened.employees, isEmpty);
  });

  test('Holidays, weekly offs and grace period drive attendance', () async {
    final store = await _store();
    final employee = _employee('A1');
    await store.saveEmployee(employee);
    // Monday 2 March 2026.
    final monday = DateTime(2026, 3, 2);
    final saturday = DateTime(2026, 3, 7);
    expect(store.dayOffReason(employee, saturday), 'Weekly off');

    await store.addHoliday(monday, 'Founders Day');
    expect(store.dayOffReason(employee, monday), 'Founders Day');
    expect(store.workDay(employee, monday).status, DayStatus.off);
    await store.removeHoliday(monday);
    expect(store.dayOffReason(employee, monday), isNull);

    await store.setAttendanceRules(weeklyOff: {DateTime.friday});
    expect(store.dayOffReason(employee, saturday), isNull);
    expect(
      () => store.setAttendanceRules(weeklyOff: {1, 2, 3, 4, 5, 6, 7}),
      throwsA(isA<FormatException>()),
    );

    await store.importCsv(
      'deviceUserId,timestamp,direction\n'
      'A1,2026-03-03T09:12:00,in\n',
    );
    final tuesday = DateTime(2026, 3, 3);
    expect(store.workDay(employee, tuesday).status, DayStatus.late);
    await store.setAttendanceRules(grace: 15);
    expect(store.workDay(employee, tuesday).status, DayStatus.present);
  });

  testWidgets('The profile button opens the settings page', (tester) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await _store();
    await tester.pumpWidget(Shiftline(store: store));
    await tester.tap(find.byTooltip('Workspace settings'));
    await tester.pump();
    expect(find.text('Backup & restore'), findsOneWidget);
    expect(find.text('Restore from file'), findsOneWidget);
    expect(find.text('Holidays'), findsOneWidget);
    expect(find.text('Erase all data'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Settings offers connecting to the factory server', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await _store();
    await tester.pumpWidget(Shiftline(store: store));
    await tester.tap(find.byTooltip('Workspace settings'));
    await tester.pumpAndSettle();
    expect(find.text('Server connection'), findsOneWidget);
    expect(find.widgetWithText(Tag, 'This computer'), findsOneWidget);

    await tester.ensureVisible(find.text('Connect to server'));
    await tester.tap(find.text('Connect to server'));
    await tester.pumpAndSettle();
    expect(find.text('Connect to the factory server'), findsOneWidget);
    expect(find.text('https://factory-pc.your-tailnet.ts.net'), findsOneWidget);

    // An http:// address is only accepted for the factory PC itself.
    await tester.enterText(
      find.widgetWithText(TextField, 'Server address'),
      'http://example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Admin password'),
      'secret',
    );
    await tester.tap(find.text('Connect'));
    await tester.pump();
    expect(find.textContaining('Use an https:// address'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
