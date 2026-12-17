import 'dart:typed_data';

import 'fingerprint_types.dart';

const fingerprintReaderSupported = false;
const fingerprintUsesWinUsb = false;

const _unavailable = FormatException(
  'The DigitalPersona reader requires the Windows app.',
);

Future<Uint8List?> captureFingerprint({
  void Function()? onLift,
  Future<void>? cancel,
}) async => throw _unavailable;
Future<FingerprintPlacement?> captureEnrollmentPlacement({
  void Function()? onLift,
  Future<void>? cancel,
}) async => throw _unavailable;
Future<void> checkFingerprintReader() async => throw _unavailable;

Future<FingerprintProgress> enrollFingerprint(List<Uint8List> samples) async =>
    throw _unavailable;

Future<String?> matchFingerprint(
  Uint8List sample,
  Map<String, List<String>> templates,
) async => throw _unavailable;

Future<FingerprintMatch?> matchFingerprintSlot(
  Uint8List sample,
  Map<String, List<String>> templates,
) async => throw _unavailable;
