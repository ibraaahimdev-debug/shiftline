import 'package:biometric_attendance/main.dart';
import 'package:biometric_attendance/workforce.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Employee _employee(PayBasis basis, {DateTime? start}) => Employee(
  id: basis.name,
  name: '${basis.label} Employee',
  email: '${basis.name}@example.com',
  phone: '03000000000',
  cnic: '12345-0000001-0',
  designation: 'Operator',
  department: 'Operations',
  basis: basis,
  rate: switch (basis) {
    PayBasis.hourly => 100,
    PayBasis.daily => 800,
    PayBasis.monthly => 18400,
  },
  dailyHours: 8,
  shiftStart: 540,
  startDate: start ?? DateTime(2026, 12, 1),
);

void main() {
  test(
    'Approved leave protects pay without double-counting worked time',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final store = Workforce(preferences);
      final hourly = _employee(PayBasis.hourly);
      final daily = _employee(PayBasis.daily);
      final monthly = _employee(PayBasis.monthly);
      final people = [hourly, daily, monthly];
      final friday = DateTime(2026, 12, 4);
      final monday = DateTime(2026, 12, 7);
      for (final employee in people) {
        await store.saveEmployee(employee);
        await store.recordPunch(
          Punch(
            employee.id,
            DateTime(2026, 12, 4, 9),
            PunchKind.entry,
            'Manual',
          ),
        );
        await store.recordPunch(
          Punch(
            employee.id,
            DateTime(2026, 12, 4, 11),
            PunchKind.exit,
            'Manual',
          ),
        );
      }
      await store.addPaidLeave(
        employeeIds: {hourly.id},
        dates: DateTimeRange(start: friday, end: monday),
        note: 'Request',
        approved: false,
      );
      expect(store.payroll(hourly, friday, through: monday).gross, 200);
      final requestId = store.leaveRecords.single.id;
      await store.updateLeaveStatus(requestId, LeaveStatus.approved);
      expect(store.workDay(hourly, monday).status, DayStatus.paidLeave);
      expect(store.workDay(daily, monday).status, isNot(DayStatus.paidLeave));
      await store.addPaidLeave(
        employeeIds: {for (final employee in people) employee.id},
        dates: DateTimeRange(start: friday, end: monday),
        note: 'Team leave',
        approved: true,
      );
      await preferences.reload();
      final reopened = Workforce(preferences);
      for (final employee in people) {
        final pay = reopened.payroll(employee, friday, through: monday);
        expect(pay.gross, 1600);
        expect(pay.workedHours, 2);
        expect(pay.days, 1);
        expect(pay.paidLeaveDays, 2);
        expect(reopened.workDay(employee, friday).minutes, 120);
        expect(
          reopened.workDay(employee, DateTime(2026, 12, 5)).status,
          DayStatus.off,
        );
        expect(
          reopened.payroll(employee, friday, through: friday).paidLeaveDays,
          1,
        );
      }
      await reopened.updateLeaveStatus(
        reopened.leaveRecords.first.id,
        LeaveStatus.cancelled,
      );
      expect(reopened.payroll(daily, friday, through: monday).gross, 200);
      expect(reopened.payroll(hourly, friday, through: monday).gross, 1600);
      await reopened.updateLeaveStatus(requestId, LeaveStatus.cancelled);
      expect(reopened.payroll(hourly, friday, through: monday).gross, 200);
    },
  );

  testWidgets('Leave requests can be approved from the workspace', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final store = Workforce(await SharedPreferences.getInstance());
    final employee = _employee(PayBasis.monthly);
    final date = DateTime(2026, 12, 7);
    await store.saveEmployee(employee);
    await store.addPaidLeave(
      employeeIds: {employee.id},
      dates: DateTimeRange(start: date, end: date),
      note: 'Personal day',
      approved: false,
    );
    await tester.pumpWidget(Shiftline(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leave'));
    await tester.pumpAndSettle();
    expect(find.text('Request paid leave'), findsOneWidget);
    expect(find.text('Personal day'), findsOneWidget);
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(store.workDay(employee, date).status, DayStatus.paidLeave);

    await tester.tap(find.text('Mark paid leave'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply to all employees'));
    await tester.pumpAndSettle();
    expect(find.text('Employee'), findsOneWidget); // Existing table header.
    expect(find.text('Choose leave dates'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
