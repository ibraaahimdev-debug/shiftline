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
  testWidgets(
    'Inline scanner shows photo, confirmed punches and both repeat statuses',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final store = Workforce(preferences);
      final photo = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAAANSURBVBhXY9DrDv8PAAQLAhAQCAgPAAAAAElFTkSuQmCC',
      );
      for (final pair in [('FP-1', 'Alex'), ('FP-2', 'Jamie')]) {
        await store.saveEmployee(
          Employee(
            id: pair.$1,
            name: pair.$2,
            email: 'staff@example.com',
            phone: '03000000000',
            cnic: '12345-0000001-0',
            designation: 'Operator',
            department: 'Operations',
            basis: PayBasis.hourly,
            rate: 500,
            dailyHours: 8,
            shiftStart: 540,
            startDate: shiftDay(DateTime.now(), -1),
            fingerprints: ['template-${pair.$1}'],
            photo: pair.$1 == 'FP-1' ? photo : null,
          ),
        );
      }
      expect(
        Workforce(preferences).employeeFor('FP-1')!.photo,
        orderedEquals(photo),
      );
      expect(Workforce(preferences).employeeFor('FP-2')!.photo, isNull);

      var now = DateTime.now();
      Completer<Uint8List?>? pending;
      var cancelled = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FingerprintStation(
              clockInPage: true,
              store: store,
              readerSupported: true,
              now: () => now,
              capture: ({onLift, cancel}) {
                final request = Completer<Uint8List?>();
                pending = request;
                cancel?.then((_) {
                  cancelled = true;
                  if (!request.isCompleted) request.complete(null);
                });
                return request.future;
              },
              identify: (sample, _) async => sample.first == 0
                  ? null
                  : FingerprintMatch('FP-${sample.first}', 0),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Listening'), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);

      now = now.add(const Duration(seconds: 1));
      pending!.complete(Uint8List.fromList([1]));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(store.punches.single.id, 'FP-1');
      expect(store.punches.single.kind, PunchKind.entry);
      expect(find.text('Clocked in'), findsOneWidget);
      expect(find.text('Alex'), findsOneWidget);
      expect(find.text('Operator · Operations'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is CircleAvatar && widget.foregroundImage is MemoryImage,
        ),
        findsOneWidget,
      );

      await tester.pump(const Duration(milliseconds: 710));
      pending!.complete(Uint8List.fromList([1]));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(store.punches.length, 1);
      expect(find.text('Already clocked in'), findsOneWidget);
      expect(find.text('No new punch recorded'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 710));
      pending!.complete(Uint8List.fromList([2]));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(store.punches.map((punch) => punch.id), ['FP-1', 'FP-2']);
      expect(
        store.punches.every((punch) => punch.kind == PunchKind.entry),
        isTrue,
      );
      expect(find.text('Clocked in'), findsOneWidget);
      expect(find.text('Jamie'), findsOneWidget);
      expect(find.text('J'), findsOneWidget);

      pending!.complete(Uint8List.fromList([0]));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('Jamie'), findsNothing);
      expect(
        find.textContaining('didn’t match a saved fingerprint'),
        findsOneWidget,
      );
      expect(store.punches.length, 2);

      await tester.pump(const Duration(milliseconds: 710));
      now = now.add(Workforce.repeatScanDelay);
      pending!.complete(Uint8List.fromList([1]));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(store.punches.last.kind, PunchKind.exit);
      expect(store.punches.last.id, 'FP-1');
      expect(find.text('Clocked out'), findsOneWidget);
      expect(find.text('Alex'), findsOneWidget);
      expect(store.openCheckIn('FP-2', now), isNotNull);

      pending!.complete(Uint8List.fromList([1]));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(store.punches.length, 3);
      expect(find.text('Already clocked out'), findsOneWidget);
      expect(find.text('No new punch recorded'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pump(const Duration(seconds: 6));
      expect(find.text('Already clocked out'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(cancelled, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}
