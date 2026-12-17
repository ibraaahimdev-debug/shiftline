import 'package:biometric_attendance/main.dart';
import 'package:biometric_attendance/workforce.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'real_fonts.dart';

void main() {
  setUpAll(loadRealFonts);
  for (final width in <double>[
    360,
    480,
    650,
    700,
    930,
    1000,
    1160,
    1240,
    1320,
    1440,
    1920,
  ]) {
    testWidgets('Top bar fits a ${width.toInt()} px window with real fonts', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        Shiftline(store: Workforce(await SharedPreferences.getInstance())),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
