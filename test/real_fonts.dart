import 'dart:io';

import 'package:flutter/services.dart';

/// Loads Noto Sans as the default test font so text has realistic widths,
/// close to Segoe UI on Windows. The stock test font draws every glyph as a
/// full square, which makes layout checks fail for text that fits in the app.
Future<void> loadRealFonts() async {
  Future<ByteData> font(String name) async => ByteData.sublistView(
    Uint8List.fromList(await File('assets/report_fonts/$name').readAsBytes()),
  );
  await (FontLoader('Roboto')
        ..addFont(font('NotoSans-Regular.ttf'))
        ..addFont(font('NotoSans-Bold.ttf')))
      .load();
}
