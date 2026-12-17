import 'package:biometric_attendance/components.dart';
import 'package:biometric_attendance/main.dart';
import 'package:biometric_attendance/workforce.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'real_fonts.dart';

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
  setUpAll(loadRealFonts);

  test('Dates and money use the standard formats', () {
    expect(longDate(DateTime(2026, 12, 13)), '13 Dec 2026');
    expect(shortDate(DateTime(2026, 12, 5)), '5 Dec');
    expect(clockTime(DateTime(2026, 12, 13, 21, 5)), '9:05 PM');
    expect(money(1500), 'Rs 1,500');
  });

  test(
    'Absence excludes weekly offs and approved leave, not pending leave',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = Workforce(await SharedPreferences.getInstance());
      final onLeave = _employee('L1');
      final requested = _employee('R1');
      final missing = _employee('M1');
      for (final employee in [onLeave, requested, missing]) {
        await store.saveEmployee(employee);
      }
      final saturday = DateTime(2026, 12, 5);
      final monday = DateTime(2026, 12, 7);
      await store.addPaidLeave(
        employeeIds: {onLeave.id},
        dates: DateTimeRange(start: monday, end: monday),
        note: 'Approved',
        approved: true,
      );
      await store.addPaidLeave(
        employeeIds: {requested.id},
        dates: DateTimeRange(start: monday, end: monday),
        note: 'Waiting',
        approved: false,
      );

      expect(store.dayOffReason(missing, saturday), 'Weekly off');
      expect(store.workDay(missing, saturday).status, DayStatus.off);
      expect(store.sharedDayOffReason(store.employees, saturday), 'Weekly off');
      expect(store.sharedDayOffReason(store.employees, monday), isNull);
      expect(store.sharedDayOffReason(const [], saturday), 'Weekly off');

      expect(store.workDay(onLeave, monday).status, DayStatus.paidLeave);
      expect(store.workDay(requested, monday).status, DayStatus.absent);
      expect(store.workDay(missing, monday).status, DayStatus.absent);
    },
  );

  testWidgets('The trend chart plots every day and shades weekly offs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final store = Workforce(await SharedPreferences.getInstance());
    await store.saveEmployee(_employee('A1'));
    await tester.pumpWidget(Shiftline(store: store));
    await tester.pump();

    final chart = tester.widget<AttendanceChart>(find.byType(AttendanceChart));
    expect(chart.values, hasLength(14));
    expect(chart.labels, hasLength(14));
    final today = dayOf(DateTime.now());
    for (var i = 0; i < 14; i++) {
      final date = shiftDay(today, i - 13);
      expect(chart.labels[i], shortDate(date));
      expect(
        chart.offDays[i],
        date.weekday > DateTime.friday ? 'Weekly off' : isNull,
      );
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
