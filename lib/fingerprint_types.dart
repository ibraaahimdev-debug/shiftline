import 'dart:typed_data';

/// A recoverable scan problem the user can fix by trying again.
class FingerprintRetry implements Exception {
  const FingerprintRetry(this.message);
  final String message;
}

class FingerprintPlacement {
  const FingerprintPlacement({required this.sample, required this.template});

  final Uint8List sample;
  final String template;
}

class FingerprintMatch {
  const FingerprintMatch(this.employeeId, this.slot);

  final String employeeId;
  final int? slot;
}

class FingerprintEnrollmentResult {
  const FingerprintEnrollmentResult(this.templates, this.labels);

  final List<String> templates;
  final List<String> labels;
}

class FingerprintProgress {
  const FingerprintProgress({
    required this.confirmed,
    this.target,
    this.template,
    this.discardIndex,
  });

  final int confirmed;
  final int? target;
  final String? template;
  final int? discardIndex;
}
