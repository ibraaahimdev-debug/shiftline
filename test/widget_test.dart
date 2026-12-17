import 'package:biometric_attendance/main.dart';
import 'package:biometric_attendance/screens.dart';
import 'package:biometric_attendance/workforce.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Desktop dashboard opens a profile registration form', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final store = Workforce(await SharedPreferences.getInstance());

    await tester.pumpWidget(Shiftline(store: store));
    await tester.pumpAndSettle();
    expect(find.text('Workforce overview'), findsOneWidget);
    expect(find.text('Attendance trend'), findsOneWidget);

    await tester.tap(find.text('Add employee'));
    await tester.pumpAndSettle();
    expect(find.text('Register employee'), findsNWidgets(2));
    final fields = find.byType(TextFormField);
    const values = [
      'Test Employee',
      'test@example.com',
      '03001234567',
      '1234512345671',
      'Operator',
      'Testing',
      '0098',
      '8',
      '48000',
    ];
    for (var index = 0; index < values.length; index++) {
      await tester.enterText(fields.at(index), values[index]);
    }
    await tester.tap(find.widgetWithText(FilledButton, 'Register employee'));
    await tester.pumpAndSettle();
    expect(store.employeeFor('0098')?.name, 'Test Employee');
  });

  testWidgets('Dashboard and navigation fit a compact phone', (tester) async {
    tester.view.physicalSize = const Size(360, 750);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      Shiftline(store: Workforce(await SharedPreferences.getInstance())),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Live fingerprint attendance'), findsOneWidget);
    final scanner = tester.state(find.byType(FingerprintStation));
    await tester.tap(find.byTooltip('Navigate'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Attendance'));
    await tester.pumpAndSettle();
    expect(find.text('Live fingerprint attendance'), findsOneWidget);
    expect(tester.state(find.byType(FingerprintStation)), same(scanner));
    expect(find.text('Record punch'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test(
    'CSV punches preserve padded IDs, deduplicate and calculate completed pay',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final store = Workforce(preferences);
      const csv =
          'deviceUserId,timestamp,direction\r\n'
          '0007,2026-12-07T09:11:00,in\r\n'
          '0007,2026-12-07T12:11:00,out\r\n'
          '0007,2026-12-07T13:00:00,in\r\n';
      final imported = await store.importCsv(csv);
      expect(imported.unknown, 3);
      expect((await store.importCsv(csv)).duplicates, 3);
      final employee = Employee(
        id: '0007',
        name: 'Example Employee',
        email: 'test@example.com',
        phone: '03000000000',
        cnic: '00000-0000000-0',
        designation: 'Engineer',
        department: 'Engineering',
        basis: PayBasis.hourly,
        rate: 500,
        dailyHours: 8,
        shiftStart: 540,
        startDate: DateTime(2026, 12, 1),
      );
      await store.saveEmployee(employee);
      final reopened = Workforce(preferences);
      expect(reopened.unlinkedCount, 0);
      final day = DateTime(2026, 12, 7);
      final attendance = reopened.workDay(employee, day);
      expect(attendance.status, DayStatus.late);
      expect(attendance.minutes, 180);
      expect(attendance.openSince, DateTime(2026, 12, 7, 13));
      final payslip = reopened.payroll(employee, day, through: day);
      expect(payslip.days, 1);
      expect(payslip.gross, 1500);
    },
  );
}
