import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:biometric_attendance/fingerprint.dart';
import 'package:biometric_attendance/screens.dart';
import 'package:biometric_attendance/workforce.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Saved-finger verification starts the reader when opened', (
    tester,
  ) async {
    final employee = Employee(
      id: 'FP-1',
      name: 'Alex',
      email: 'alex@example.com',
      phone: '03000000000',
      cnic: '1234500000010',
      designation: 'Operator',
      department: 'Operations',
      basis: PayBasis.hourly,
      rate: 400,
      dailyHours: 8,
      shiftStart: 540,
      startDate: DateTime(2026, 12, 1),
      fingerprints: const ['protected-template'],
    );
    Completer<Uint8List?>? pending;
    var cancelled = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => VerifyFingerprintDialog(
                employee: employee,
                capture: ({onLift, cancel}) {
                  final scan = Completer<Uint8List?>();
                  pending = scan;
                  cancel?.then((_) {
                    cancelled = true;
                    scan.complete(null);
                  });
                  return scan.future;
                },
                identify: (probe, templates) async {
                  expect(templates, {
                    'FP-1': ['protected-template'],
                  });
                  return const FingerprintMatch('FP-1', 0);
                },
              ),
            ),
            child: const Text('Verify saved finger'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Verify saved finger'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(pending, isNotNull);

    pending!.complete(Uint8List.fromList([1]));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Saved fingerprint matched: Finger 1'),
      findsOneWidget,
    );

    await tester.tap(find.text('Scan again'));
    await tester.pump();
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(cancelled, isTrue);
  });

  testWidgets(
    'WinUSB enrollment cancels cleanly and captures unlabeled fingers once',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = Workforce(await SharedPreferences.getInstance());
      var placementCount = 0;
      var cancelFirstScan = true;
      var readerBusy = false;
      FingerprintEnrollmentResult? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showDialog<FingerprintEnrollmentResult>(
                    context: context,
                    builder: (_) => FingerprintEnrollment(
                      store: store,
                      capturePlacement: ({onLift, cancel}) async {
                        expect(readerBusy, isFalse);
                        if (cancelFirstScan) {
                          cancelFirstScan = false;
                          readerBusy = true;
                          await cancel!;
                          readerBusy = false;
                          return null;
                        }
                        onLift?.call();
                        placementCount++;
                        return FingerprintPlacement(
                          sample: Uint8List.fromList([placementCount]),
                          template: 'encrypted-$placementCount',
                        );
                      },
                      identify: (_, _) async => null,
                    ),
                  );
                },
                child: const Text('Start enrollment'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Start enrollment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Scan finger 1'));
      await tester.pump();
      expect(readerBusy, isTrue);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(readerBusy, isFalse);
      expect(result, isNull);

      await tester.tap(find.text('Start enrollment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Scan finger 1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 850));
      await tester.pumpAndSettle();
      expect(placementCount, 1);
      await tester.tap(find.text('Scan finger 2'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 850));
      await tester.pumpAndSettle();
      expect(placementCount, 2);
      expect(result?.templates, ['encrypted-1', 'encrypted-2']);
      expect(result?.labels, ['', '']);
    },
  );

  testWidgets(
    'Enrollment shows capture steps, rejects the same finger and closes on success',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = Workforce(await SharedPreferences.getInstance());
      FingerprintEnrollmentResult? result;
      Completer<Uint8List?>? pending;
      void Function()? reportLift;
      bool attemptNeedsMoreSamples = true;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return TextButton(
                  onPressed: () async {
                    result = await showDialog<FingerprintEnrollmentResult>(
                      context: context,
                      builder: (_) => FingerprintEnrollment(
                        store: store,
                        fingerLabels: const [
                          'Left index finger',
                          'Right index finger',
                        ],
                        capture: ({onLift}) {
                          reportLift = onLift;
                          pending = Completer<Uint8List?>();
                          return pending!.future;
                        },
                        identify: (sample, gallery) async =>
                            sample.first == 1 &&
                                gallery.containsKey('current enrollment')
                            ? 'current enrollment'
                            : null,
                        enroll: (samples) async {
                          if (attemptNeedsMoreSamples) {
                            attemptNeedsMoreSamples = false;
                            return const FingerprintProgress(
                              confirmed: 1,
                              target: 3,
                            );
                          }
                          if (samples.first.first == 1) {
                            expect(samples.length, 2);
                          }
                          return FingerprintProgress(
                            confirmed: 3,
                            target: 3,
                            template: 'encrypted-${samples.first.first}',
                          );
                        },
                      ),
                    );
                  },
                  child: const Text('Start enrollment'),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('Start enrollment'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(FilledButton, 'Scan finger 1'),
        findsOneWidget,
      );
      await tester.tap(find.text('Scan finger 1'));
      await tester.pump();
      reportLift!();
      await tester.pump(const Duration(milliseconds: 260));
      expect(find.text('Lift your finger fully.'), findsOneWidget);
      pending!.complete(Uint8List.fromList([1]));
      await tester.pump();
      expect(find.text('1 of 3 matching touches'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 750));
      pending!.completeError(
        const FingerprintRetry('Place your finger flat and try again.'),
      );
      await tester.pump();
      expect(
        find.text('Place your finger flat and try again.'),
        findsOneWidget,
      );
      expect(find.text('1 of 3 matching touches'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 750));
      pending!.complete(Uint8List.fromList([1]));
      await tester.pump();
      expect(find.text('Finger 1 enrolled.'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 850));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Scan finger 2'));
      await tester.pump();
      pending!.complete(Uint8List.fromList([1]));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'That finger is already enrolled here. Use a different finger.',
        ),
        findsOneWidget,
      );
      expect(result, isNull);

      await tester.tap(find.text('Scan finger 2'));
      await tester.pump();
      pending!.complete(Uint8List.fromList([2]));
      await tester.pump();
      expect(find.text('Both fingerprints enrolled.'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 850));
      await tester.pumpAndSettle();
      expect(find.text('Fingerprint enrollment'), findsNothing);
      expect(result?.templates, ['encrypted-1', 'encrypted-2']);
    },
  );

  test(
    'Migration removes demo employees and punches while preserving real records',
    () async {
      const key = 'shiftline-workforce-v1';
      final today = DateTime.now();
      Employee employee(
        String id,
        String cnic, {
        List<String> fingerprints = const [],
      }) => Employee(
        id: id,
        name: 'Test Person',
        email: 'test@example.com',
        phone: '03000001000',
        cnic: cnic,
        designation: 'Operator',
        department: 'Operations',
        basis: PayBasis.hourly,
        rate: 200,
        dailyHours: 8,
        shiftStart: 540,
        startDate: dayOf(today),
        fingerprints: fingerprints,
      );
      final seed = employee('1001', '00000-0001000-0');
      final manualDemo = employee('DEMO-0001', '00000-0000001-0');
      final real = employee(
        'FP-0001',
        '12345-1234567-1',
        fingerprints: ['one', 'two'],
      );
      final legacy = employee('FP-0002', '12345-1234567-2').toJson()
        ..['fingerprint'] = 'old';
      SharedPreferences.setMockInitialValues({
        key: jsonEncode({
          'isDemo': true,
          'employees': [
            seed.toJson(),
            manualDemo.toJson(),
            real.toJson(),
            legacy,
          ],
          'punches': [
            Punch(seed.id, today, PunchKind.entry, 'Demo terminal').toJson(),
            Punch(
              manualDemo.id,
              today,
              PunchKind.entry,
              'Demo reader',
            ).toJson(),
            Punch(seed.id, today, PunchKind.exit, 'Manual').toJson(),
            Punch(seed.id, today, PunchKind.entry, 'Gateway').toJson(),
            Punch(
              real.id,
              today,
              PunchKind.entry,
              Workforce.usbSource,
            ).toJson(),
          ],
          'gateway': 'https://attendance.example.local/punches',
        }),
      });

      final preferences = await SharedPreferences.getInstance();
      final store = Workforce(preferences);
      await store.persistMigration();
      final reloaded = Workforce(preferences);
      expect(reloaded.employees.map((person) => person.id), [
        'FP-0001',
        'FP-0002',
      ]);
      expect(reloaded.punches.map((punch) => punch.source), [
        'Gateway',
        Workforce.usbSource,
      ]);
      expect(reloaded.gateway, 'https://attendance.example.local/punches');
      expect(reloaded.fingerprintTemplates, {
        'FP-0001': ['one', 'two'],
        'FP-0002': ['old'],
      });
      expect(
        jsonDecode(preferences.getString(key)!) as Map,
        isNot(contains('isDemo')),
      );
    },
  );

  test(
    'Saved fingerprints and open attendance survive restart and midnight',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final store = Workforce(preferences);
      final employee = Employee(
        id: 'FP-0001',
        name: 'Night shift',
        email: 'shift@example.com',
        phone: '03000000000',
        cnic: '1234500000010',
        designation: 'Operator',
        department: 'Operations',
        basis: PayBasis.hourly,
        rate: 400,
        dailyHours: 8,
        shiftStart: 22 * 60,
        startDate: DateTime(2026, 12, 1),
        fingerprints: const ['protected-1', 'protected-2'],
      );
      expect(employee.fingerprintLabel(0), 'Finger 1 (unlabeled)');
      await store.saveEmployee(employee);
      final checkIn = DateTime(2026, 12, 10, 22);
      final checkOut = DateTime(2026, 12, 11, 6);
      final repeat = checkIn.add(const Duration(seconds: 1));
      final taps = await Future.wait([
        store.recordMachineTap(employee.id, at: checkIn),
        store.recordMachineTap(employee.id, at: repeat),
      ]);
      expect(taps.first?.kind, PunchKind.entry);
      expect(taps.last, isNull);

      await preferences.reload();
      final reopened = Workforce(preferences);
      final saved = reopened.employeeFor(employee.id)!;
      expect(saved.fingerprintLabel(1), 'Finger 2 (unlabeled)');
      expect(reopened.fingerprintTemplates[employee.id], employee.fingerprints);
      expect(reopened.workDay(saved, checkOut).openSince, checkIn);
      expect(reopened.workDay(saved, checkIn).minutes, 0);
      expect(
        (await reopened.recordMachineTap(employee.id, at: checkOut))?.kind,
        PunchKind.exit,
      );
      expect(reopened.workDay(saved, checkIn).minutes, 120);
      final nextDay = reopened.workDay(saved, checkOut);
      expect(nextDay.minutes, 360);
      expect(nextDay.lastOut, checkOut);
      expect(nextDay.openSince, isNull);
      expect(nextDay.unmatchedExits, 0);
      expect(reopened.payroll(saved, checkIn, through: checkOut).gross, 3200);
    },
  );
}
