import 'dart:ffi';
import 'dart:io';

/// Makes the Windows app cover the whole monitor, hiding the title bar and
/// taskbar, or restores the normal window.
void setKioskFullscreen(bool enabled) {
  if (!Platform.isWindows) return;
  try {
    DynamicLibrary.executable()
        .lookupFunction<Int32 Function(Int32), int Function(int)>(
          'shiftline_set_fullscreen',
        )(enabled ? 1 : 0);
  } on ArgumentError {
    // Test hosts and older runners do not export the full-screen hook.
  }
}
