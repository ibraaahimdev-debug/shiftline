import 'dart:convert';

import 'package:biometric_attendance/employee_report.dart';
import 'package:biometric_attendance/main.dart';
import 'package:biometric_attendance/screens.dart';
import 'package:biometric_attendance/workforce.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

Employee _employee(String id, String name, DateTime start) => Employee(
  id: id,
  name: name,
  email: '$id@example.com',
  phone: '03000000000',
  cnic: '12345-0000001-0',
  designation: 'Operator',
  department: 'Operations',
  basis: PayBasis.hourly,
  rate: 500,
  dailyHours: 8,
  shiftStart: 540,
  startDate: start,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Employee photo can be saved directly from the report header', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final store = Workforce(preferences);
    final now = DateTime.now();
    final employee = _employee('FP-200', 'Alex Photo', now);
    await store.saveEmployee(employee);
    final photo = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAAANSURBVBhXY9DrDv8PAAQLAhAQCAgPAAAAAElFTkSuQmCC',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: EmployeeReportDialog(
          store: store,
          employeeId: employee.id,
          month: now,
          pickPhoto: () async => photo,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add employee photo'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Change employee photo'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is CircleAvatar && widget.foregroundImage is MemoryImage,
      ),
      findsOneWidget,
    );
    final reopened = Workforce(preferences).employeeFor(employee.id)!;
    expect(reopened.photo, orderedEquals(photo));
    expect(reopened.rate, employee.rate);
    expect(reopened.department, employee.department);
  });

  testWidgets('Payroll opens the chosen employee and selected month', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 960);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final store = Workforce(await SharedPreferences.getInstance());
    final now = DateTime.now();
    final month = DateTime(now.year, now.month - 1);
    final employee = _employee('FP-123', 'Alex Report', month);
    await store.saveEmployee(employee);
    await store.recordPunch(
      Punch(
        employee.id,
        DateTime(month.year, month.month, 3, 9, 15, 12),
        PunchKind.entry,
        Workforce.usbSource,
      ),
    );
    await store.recordPunch(
      Punch(
        employee.id,
        DateTime(month.year, month.month, 3, 12, 15, 38),
        PunchKind.exit,
        Workforce.usbSource,
      ),
    );

    await tester.pumpWidget(Shiftline(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Payroll'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Previous month'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alex Report'));
    await tester.pumpAndSettle();

    expect(find.text('Attendance and payroll'), findsOneWidget);
    expect(find.text('Month history'), findsOneWidget);
    final currentMonth = find.byKey(
      ValueKey('payroll-month-${DateFormat('yyyy-MM').format(now)}'),
    );
    final previousMonth = find.byKey(
      ValueKey('payroll-month-${DateFormat('yyyy-MM').format(month)}'),
    );
    expect(previousMonth, findsOneWidget);
    expect(find.text('Download PDF'), findsOneWidget);
    expect(find.text('Completed hours'), findsOneWidget);
    await tester.tap(currentMonth);
    await tester.pumpAndSettle();
    expect(find.text('Punch history (0)'), findsOneWidget);
    await tester.tap(previousMonth);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review salary checkout'));
    await tester.pumpAndSettle();
    expect(find.text('Salary checkout'), findsOneWidget);
    await tester.tap(find.text('Record as paid'));
    await tester.pumpAndSettle();
    expect(store.salaryCheckoutFor(employee.id, month)?.gross, 1500);
    expect(find.text('Salary recorded as paid'), findsOneWidget);
    await tester.tap(find.text('Punch history (2)'));
    await tester.pumpAndSettle();
    expect(find.text('Download attendance details'), findsOneWidget);
    expect(find.textContaining('12:15:38 PM'), findsOneWidget);
    expect(
      find.textContaining('Check out · DigitalPersona 4500'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  test(
    'Salary checkout starts on month-end and keeps one paid snapshot',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = Workforce(prefs);
      final month = DateTime(2026, 12);
      final employee = _employee('FP-51', 'Taylor', month);
      await store.saveEmployee(employee);
      await store.recordPunch(
        Punch(employee.id, DateTime(2026, 12, 7, 9), PunchKind.entry, 'Manual'),
      );
      await store.recordPunch(
        Punch(employee.id, DateTime(2026, 12, 7, 12), PunchKind.exit, 'Manual'),
      );
      await expectLater(
        store.recordSalaryCheckout(
          employee.id,
          month,
          reviewedGross: 1500,
          at: DateTime(2026, 12, 30),
        ),
        throwsFormatException,
      );
      expect(store.salaryCheckoutFor(employee.id, month), isNull);
      final monthEnd = DateTime(2026, 12, 31, 18);
      await expectLater(
        store.recordSalaryCheckout(
          employee.id,
          month,
          reviewedGross: 1000,
          at: monthEnd,
        ),
        throwsFormatException,
      );
      final paid = await store.recordSalaryCheckout(
        employee.id,
        month,
        reviewedGross: 1500,
        at: monthEnd,
      );
      expect(paid.gross, 1500);
      await expectLater(
        store.recordSalaryCheckout(
          employee.id,
          month,
          reviewedGross: 1500,
          at: monthEnd,
        ),
        throwsFormatException,
      );
      await store.recordPunch(
        Punch(employee.id, DateTime(2026, 12, 8, 9), PunchKind.entry, 'Manual'),
      );
      await store.recordPunch(
        Punch(employee.id, DateTime(2026, 12, 8, 12), PunchKind.exit, 'Manual'),
      );
      await prefs.reload();
      final reopened = Workforce(prefs);
      final pay = reopened.payroll(
        reopened.employeeFor(employee.id)!,
        month,
        through: monthEnd,
      );
      expect(pay.gross, 1500);
      expect(pay.workedHours, 3);
      expect(pay.checkout?.recordedAt, monthEnd);
      expect(reopened.punches.length, 4);
    },
  );

  test(
    'Salary PDF stays on one page and attendance PDF keeps the full punch history',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = Workforce(await SharedPreferences.getInstance());
      final month = DateTime(2026, 12);
      final employee = _employee('FP-007', 'عارف Alex', month);
      await store.saveEmployee(employee);
      await store.recordPunch(
        Punch(
          'different-employee',
          DateTime(2026, 12, 3, 8),
          PunchKind.entry,
          'Manual',
        ),
      );
      await store.recordPunch(
        Punch(employee.id, DateTime(2027, 1, 1, 9), PunchKind.entry, 'Manual'),
      );
      for (var minute = 0; minute < 120; minute++) {
        await store.recordPunch(
          Punch(
            employee.id,
            DateTime(2026, 12, 3, 9, minute),
            minute.isEven ? PunchKind.entry : PunchKind.exit,
            Workforce.usbSource,
          ),
        );
      }
      final report = EmployeeReport(
        store,
        employee,
        month,
        through: DateTime(2026, 12, 31),
      );
      expect(report.attendance.length, 31);
      expect(report.punches.length, 120);
      expect(report.punches.every((punch) => punch.id == employee.id), isTrue);
      expect(report.pay.workedHours, 1);
      expect(report.pay.gross, 500);
      expect(report.fileName, 'ms-laboratories-salary-FP-007-2026-12.pdf');
      expect(
        report.attendanceFileName,
        'ms-laboratories-attendance-FP-007-2026-12.pdf',
      );

      final pdf = latin1.decode(await buildEmployeeReportPdf(report));
      expect(pdf, startsWith('%PDF-'));
      final pages = RegExp(r'/Type\s*/Page\b');
      expect(pages.allMatches(pdf).length, 1);
      expect(pdf.trimRight(), endsWith('%%EOF'));
      final details = latin1.decode(await buildEmployeeAttendancePdf(report));
      expect(pages.allMatches(details).length, greaterThan(2));
    },
  );
}
