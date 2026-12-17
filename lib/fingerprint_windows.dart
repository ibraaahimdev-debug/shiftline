import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'fingerprint_types.dart';

bool get fingerprintReaderSupported => Platform.isWindows;
final bool fingerprintUsesWinUsb = _usesWinUsb();

bool _usesWinUsb() {
  if (!Platform.isWindows) return false;
  try {
    return _runner().lookupFunction<Int32 Function(), int Function()>(
          'shiftline_windows_is_arm64',
        )() !=
        0;
  } on ArgumentError {
    // Test executables do not export the Windows runner's symbols.
    return Platform.environment['PROCESSOR_ARCHITEW6432'] == 'ARM64' ||
        Platform.environment['PROCESSOR_ARCHITECTURE'] == 'ARM64';
  }
}

const _winUsbPrefix = 'winusb-v1:';

Future<dynamic> _winUsbRequest(
  String operation, {
  Map<String, Object?> arguments = const {},
  void Function()? onLift,
  Future<void>? cancel,
  bool waitForTouch = false,
}) async {
  final helper = File.fromUri(
    File(Platform.resolvedExecutable).uri.resolve('shiftline_reader.exe'),
  );
  if (!await helper.exists()) {
    throw const FormatException(
      'Open the updated Windows build that includes the WinUSB reader.',
    );
  }
  final process = await Process.start(helper.path, const []);
  bool cancelled = false;
  bool finished = false;
  Timer? killTimer;
  Future<void> closeInput() async {
    try {
      await process.stdin.close();
    } on IOException {
      // The helper may already have exited and closed its end of the pipe.
    }
  }

  if (cancel != null) {
    unawaited(
      cancel.then((_) {
        if (finished) return;
        cancelled = true;
        if (waitForTouch) {
          unawaited(closeInput());
          killTimer = Timer(const Duration(seconds: 2), process.kill);
        } else {
          process.kill();
        }
      }),
    );
  }
  final response = process.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .where((line) {
        if (line == '{"progress":"lift"}') {
          onLift?.call();
          return false;
        }
        return line.isNotEmpty;
      })
      .join();
  final errors = process.stderr.drain<void>();
  try {
    process.stdin
      ..encoding = utf8
      ..writeln(jsonEncode({'operation': operation, ...arguments}));
    if (waitForTouch) {
      await process.stdin.flush();
    } else {
      await process.stdin.close();
    }
    final code = waitForTouch
        ? await process.exitCode
        : await process.exitCode.timeout(const Duration(seconds: 45));
    final result = await response;
    await errors;
    if (cancelled) return null;
    if (code != 0) {
      throw const FormatException(
        'The WinUSB fingerprint helper stopped unexpectedly.',
      );
    }
    final payload = jsonDecode(result) as Map<String, dynamic>;
    if (payload['error'] case final String error) throw FormatException(error);
    return payload['result'];
  } on TimeoutException {
    process.kill();
    if (cancelled) return null;
    throw const FormatException(
      'The WinUSB reader timed out. Reconnect it and retry.',
    );
  } catch (_) {
    if (cancelled) return null;
    rethrow;
  } finally {
    finished = true;
    killTimer?.cancel();
    if (waitForTouch && !cancelled) await closeInput();
  }
}

const _maxProtectedSize = 8192;
const _matchThreshold = 0x7fffffff ~/ 100000;

typedef _CaptureNative = Int32 Function(Pointer<Uint8>, Uint32, Uint32);
typedef _Capture = int Function(Pointer<Uint8>, int, int);
typedef _ProcessNative =
    Int32 Function(Pointer<Uint8>, Uint32, Pointer<Uint8>, Uint32);
typedef _Process = int Function(Pointer<Uint8>, int, Pointer<Uint8>, int);

FormatException _readerError(int code) => FormatException(switch (code) {
  -1 => 'Install the HID DigitalPersona x64 SDK runtime and reopen the app.',
  -2 =>
    'The HID SDK could not initialize the reader. Check the installed HID driver.',
  -3 =>
    'No fingerprint reader detected. Plug the DigitalPersona 4500 into USB.',
  -4 => 'Connect one DigitalPersona reader to this station.',
  -5 =>
    'Could not open the reader. Close other fingerprint software and retry.',
  -6 =>
    'The reader could not complete the scan. Check the USB connection and retry.',
  -7 => 'No finger detected. Place your finger on the reader and try again.',
  -8 =>
    'The scan was unclear. Lift your finger and place it flat on the sensor.',
  -9 => 'Could not process these scans. Use the same finger and try again.',
  -10 => 'Windows could not protect or unlock this fingerprint template.',
  _ => 'The fingerprint reader returned an unexpected result.',
});

DynamicLibrary _runner() {
  if (!fingerprintReaderSupported) {
    throw const FormatException(
      'The fingerprint reader requires the Windows app.',
    );
  }
  return DynamicLibrary.executable();
}

Future<void> checkFingerprintReader() async {
  if (fingerprintUsesWinUsb) {
    await _winUsbRequest('check');
    return;
  }
  await _checkHidFingerprintReader();
}

Future<void> _checkHidFingerprintReader() => Isolate.run(() {
  final capture = _runner().lookupFunction<_CaptureNative, _Capture>(
    'shiftline_capture_fingerprint',
  );
  final status = capture(nullptr.cast<Uint8>(), 0, 0);
  if (status != 0) throw _readerError(status);
});

bool _captureInProgress = false;

Future<T> _duringCapture<T>(Future<T> Function() capture) async {
  if (_captureInProgress) {
    throw const FingerprintRetry(
      'The reader is finishing the previous scan. Try again.',
    );
  }
  _captureInProgress = true;
  try {
    return await capture();
  } finally {
    _captureInProgress = false;
  }
}

Future<Uint8List?> captureFingerprint({
  void Function()? onLift,
  Future<void>? cancel,
}) => _duringCapture(() async {
  if (!fingerprintUsesWinUsb) return _captureHidFingerprint();
  final result = await _winUsbCapture(
    cancel == null ? 'capture' : 'wait_capture',
    onLift: onLift,
    cancel: cancel,
  );
  return result == null ? null : base64Decode(result as String);
});

Future<FingerprintPlacement?> captureEnrollmentPlacement({
  void Function()? onLift,
  Future<void>? cancel,
}) => _duringCapture(() async {
  final result =
      await _winUsbCapture(
            cancel == null ? 'capture_enrollment' : 'wait_enrollment',
            onLift: onLift,
            cancel: cancel,
          )
          as Map<String, dynamic>?;
  if (result == null) return null;
  return FingerprintPlacement(
    sample: base64Decode(result['sample'] as String),
    template: '$_winUsbPrefix${result['template']}',
  );
});

Future<dynamic> _winUsbCapture(
  String operation, {
  void Function()? onLift,
  Future<void>? cancel,
}) async {
  final result = await _winUsbRequest(
    operation,
    onLift: onLift,
    cancel: cancel,
    waitForTouch: cancel != null,
  );
  if (result is Map && result['retry'] is String) {
    throw FingerprintRetry(result['retry'] as String);
  }
  return result;
}

Future<Uint8List?> _captureHidFingerprint() => Isolate.run(() {
  final capture = _runner().lookupFunction<_CaptureNative, _Capture>(
    'shiftline_capture_fingerprint',
  );
  const capacity = 4096;
  final output = calloc<Uint8>(capacity);
  try {
    final size = capture(output, capacity, 8000);
    if (size == -7) return null;
    if (size == -8) {
      throw const FingerprintRetry(
        'The scan was unclear. Lift your finger and try again.',
      );
    }
    if (size <= 0) throw _readerError(size);
    return Uint8List.fromList(output.asTypedList(size));
  } finally {
    output.asTypedList(capacity).fillRange(0, capacity, 0);
    calloc.free(output);
  }
});

Future<FingerprintProgress> enrollFingerprint(List<Uint8List> samples) async {
  if (fingerprintUsesWinUsb) {
    final result =
        await _winUsbRequest(
              'enrollment_progress',
              arguments: {'samples': samples.map(base64Encode).toList()},
            )
            as Map<String, dynamic>;
    final template = result['template'] as String?;
    return FingerprintProgress(
      confirmed: result['confirmed'] as int,
      target: result['required'] as int,
      template: template == null ? null : '$_winUsbPrefix$template',
      discardIndex: result['discard'] as int?,
    );
  }
  final template = await _enrollHidFingerprint(samples);
  return FingerprintProgress(confirmed: samples.length, template: template);
}

Future<String?> _enrollHidFingerprint(List<Uint8List> samples) =>
    Isolate.run(() {
      final enroll = _runner().lookupFunction<_ProcessNative, _Process>(
        'shiftline_enroll_fingerprint',
      );
      final length = samples.fold<int>(
        0,
        (total, sample) => total + 4 + sample.length,
      );
      final input = calloc<Uint8>(length);
      final encrypted = calloc<Uint8>(_maxProtectedSize);
      final data = input.asTypedList(length);
      try {
        final lengths = ByteData.sublistView(data);
        var offset = 0;
        for (final sample in samples) {
          lengths.setUint32(offset, sample.length, Endian.little);
          offset += 4;
          data.setAll(offset, sample);
          offset += sample.length;
        }
        final size = enroll(input, length, encrypted, _maxProtectedSize);
        if (size < 0) throw _readerError(size);
        return size == 0 ? null : base64Encode(encrypted.asTypedList(size));
      } finally {
        data.fillRange(0, length, 0);
        calloc.free(input);
        calloc.free(encrypted);
      }
    });

Future<String?> matchFingerprint(
  Uint8List sample,
  Map<String, List<String>> templates,
) async => (await matchFingerprintSlot(sample, templates))?.employeeId;

Future<FingerprintMatch?> matchFingerprintSlot(
  Uint8List sample,
  Map<String, List<String>> templates,
) async {
  final useWinUsb = fingerprintUsesWinUsb;
  final gallery = <String, List<String>>{};
  final slots = <String, List<int>>{};
  for (final entry in templates.entries) {
    for (final (index, template) in entry.value.indexed) {
      if (template.startsWith(_winUsbPrefix) != useWinUsb) continue;
      (gallery[entry.key] ??= []).add(
        useWinUsb ? template.substring(_winUsbPrefix.length) : template,
      );
      (slots[entry.key] ??= []).add(index);
    }
  }
  if (gallery.isEmpty) return null;
  final FingerprintMatch? match;
  if (useWinUsb) {
    final result =
        await _winUsbRequest(
              'identify_detail',
              arguments: {'sample': base64Encode(sample), 'templates': gallery},
            )
            as Map<String, dynamic>?;
    match = result == null
        ? null
        : FingerprintMatch(result['id'] as String, result['slot'] as int?);
  } else {
    match = await _matchHidFingerprint(sample, gallery);
  }
  return match == null
      ? null
      : FingerprintMatch(
          match.employeeId,
          match.slot == null ? null : slots[match.employeeId]![match.slot!],
        );
}

Future<FingerprintMatch?> _matchHidFingerprint(
  Uint8List sample,
  Map<String, List<String>> templates,
) => Isolate.run(() {
  if (templates.isEmpty) return null;
  final compare = _runner().lookupFunction<_ProcessNative, _Process>(
    'shiftline_compare_fingerprint',
  );
  final input = calloc<Uint8>(sample.length);
  final data = input.asTypedList(sample.length)..setAll(0, sample);
  FingerprintMatch? match;
  try {
    for (final entry in templates.entries) {
      var bestScore = _matchThreshold;
      int? bestSlot;
      for (final (index, template) in entry.value.indexed) {
        final encrypted = base64Decode(template);
        final ciphertext = calloc<Uint8>(encrypted.length);
        try {
          ciphertext.asTypedList(encrypted.length).setAll(0, encrypted);
          final score = compare(
            input,
            sample.length,
            ciphertext,
            encrypted.length,
          );
          if (score < 0) throw _readerError(score);
          if (score < bestScore) {
            bestScore = score;
            bestSlot = index;
          } else if (score == bestScore) {
            bestSlot = null;
          }
        } finally {
          calloc.free(ciphertext);
        }
      }
      if (bestScore < _matchThreshold) {
        if (match != null) {
          throw const FormatException(
            'More than one employee matched. Ask an administrator to review enrollment.',
          );
        }
        match = FingerprintMatch(entry.key, bestSlot);
      }
    }
    return match;
  } finally {
    data.fillRange(0, data.length, 0);
    calloc.free(input);
  }
});
