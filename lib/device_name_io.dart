import 'dart:io';

String deviceName() {
  try {
    return '${Platform.localHostname} (${Platform.operatingSystem})';
  } catch (_) {
    return Platform.operatingSystem;
  }
}
