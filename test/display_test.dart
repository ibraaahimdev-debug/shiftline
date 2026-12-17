import 'dart:async';

import 'package:biometric_attendance/fingerprint.dart';
import 'package:biometric_attendance/main.dart';
import 'package:biometric_attendance/screens.dart';
import 'package:biometric_attendance/workforce.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'real_fonts.dart';

Employee _employee(String id, String name) => Employee(
  id: id,
  name: name,
  email: '$id@example.org',
  phone: '03001234567',
  cnic: '12345-1234567-1',
  designation: 'Operator',
  department: 'Operations',
  basis: PayBasis.hourly,
  rate: 100,
  dailyHours: 8,
  shiftStart: 0,
  startDate: DateTime(2026, 1, 1),
  fingerprints: ['template-$id'],
);

void main() {
  setUpAll(loadRealFonts);

  testWidgets('A scan on the display clocks in and lists the employee', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final store = Workforce(await SharedPreferences.getInstance());
    await store.saveEmployee(_employee('FP-1', 'Alex Morgan'));

    Completer<Uint8List?>? pending;
    await tester.pumpWidget(
      MaterialApp(
        home: AttendanceDisplay(
          store: store,
          station: FingerprintStation(
            store: store,
            display: true,
            readerSupported: true,
            capture: ({onLift, cancel}) {
              final request = Completer<Uint8List?>();
              pending = request;
              cancel?.then((_) {
                if (!request.isCompleted) request.complete(null);
              });
              return request.future;
            },
            identify: (_, _) async => const FingerprintMatch('FP-1', 0),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Place your finger on the reader'), findsOneWidget);
    expect(find.text('On site · 0'), findsOneWidget);

    pending!.complete(Uint8List.fromList([1]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(store.punches.single.kind, PunchKind.entry);

    expect(find.text('Clocked in'), findsOneWidget);
    expect(find.text('In'), findsOneWidget);
    expect(find.text('On site · 1'), findsOneWidget);
    expect(find.textContaining(', Alex'), findsOneWidget);
    expect(find.text('Alex Morgan'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('The display opens from the workspace and Esc closes it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final store = Workforce(await SharedPreferences.getInstance());
    await tester.pumpWidget(Shiftline(store: store));
    await tester.pump();

    await tester.tap(find.byTooltip('Open attendance display'));
    await tester.pumpAndSettle();
    expect(find.text('Attendance display'), findsOneWidget);
    expect(find.text('Check-in/out history'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Attendance display'), findsNothing);
    expect(find.text('Workforce overview'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('An exit PIN is set on the display and needed to leave it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final store = Workforce(preferences);
    await tester.pumpWidget(Shiftline(store: store));
    await tester.pump();
    await tester.tap(find.byTooltip('Open attendance display'));
    await tester.pumpAndSettle();

    Future<void> enter(String pin) async {
      for (final digit in pin.split('')) {
        await tester.tap(find.bySemanticsLabel(digit).last);
        await tester.pump();
      }
      await tester.tap(find.bySemanticsLabel('Confirm'));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byTooltip('Set an exit PIN'));
    await tester.pumpAndSettle();
    await enter('2468');
    expect(find.text('Confirm the PIN'), findsOneWidget);
    await enter('1111');
    expect(find.text('PINs do not match.'), findsOneWidget);
    await enter('2468');
    expect(store.hasDisplayPin, isTrue);
    expect(Workforce(preferences).checkDisplayPin('2468'), isTrue);
    expect(store.checkDisplayPin('2469'), isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Enter PIN to exit'), findsOneWidget);
    await enter('0000');
    expect(find.text('Incorrect PIN.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Check-in/out history'), findsOneWidget);

    await tester.tap(find.byTooltip('Exit display (PIN required)'));
    await tester.pumpAndSettle();
    await enter('2468');
    expect(find.text('Check-in/out history'), findsNothing);
    expect(find.text('Workforce overview'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  for (final size in const [
    Size(390, 844),
    Size(800, 1200),
    Size(1280, 720),
    Size(1366, 768),
    Size(1600, 900),
    Size(1920, 1080),
    Size(2560, 1440),
  ]) {
    testWidgets(
      'The display fits ${size.width.toInt()}×${size.height.toInt()} with a busy day',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});
        final store = Workforce(await SharedPreferences.getInstance());
        final now = DateTime.now();
        final today = dayOf(now);
        final people = [
          _employee('FP-1', 'Alexandria Montgomery-Williamson'),
          _employee('FP-2', 'Jamie Lee'),
          _employee('FP-3', 'Sam Okafor'),
          _employee('FP-4', 'Priya Raman'),
        ];
        for (final person in people) {
          await store.saveEmployee(person);
        }
        // Late and still on site, a completed day, and a forgotten check-out.
        await store.recordPunch(
          Punch(
            'FP-1',
            now.subtract(const Duration(hours: 1)),
            PunchKind.entry,
            'Test',
          ),
        );
        await store.recordPunch(
          Punch(
            'FP-2',
            today.add(const Duration(minutes: 1)),
            PunchKind.entry,
            'Test',
          ),
        );
        await store.recordPunch(
          Punch(
            'FP-2',
            today.add(const Duration(minutes: 2)),
            PunchKind.exit,
            'Test',
          ),
        );
        await store.recordPunch(
          Punch(
            'FP-3',
            now.subtract(const Duration(hours: 30)),
            PunchKind.entry,
            'Test',
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: AttendanceDisplay(store: store, station: const SizedBox()),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('Check-in/out history'), findsOneWidget);
        expect(find.text('Missing check-out · 1'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
