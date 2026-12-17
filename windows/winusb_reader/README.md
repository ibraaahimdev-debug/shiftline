# Shiftline WinUSB reader helper

This separate ARM64 Windows executable uses WinUSB to talk to the DigitalPersona 4500 (USB ID `05BA:000A`). It sends results to Shiftline over standard input and output. Raw fingerprint images stay in the helper. Windows DPAPI protects saved templates under the current Windows account.

## Build

```powershell
cargo build --manifest-path windows/winusb_reader/Cargo.toml --release --locked --target aarch64-pc-windows-msvc --target-dir build/fingerprint-arm/helper-target
flutter build windows
```

The Windows build copies the helper next to the app. `cargo test` with the same manifest and target checks Windows template protection and enrollment input handling.

## Licensing

The helper is distributed under the LGPL-2.1-or-later. The corresponding source and full license are in this folder. The USB driver module `src/uru4500.rs` comes from Alfian Lensun’s [Tauri fingerprint plugin](https://github.com/alfianlensundev/tauri-plugin-fingerprint/tree/dbf66aef34f094fcdac2d7ab62939d1dc9786d48), which credits libfprint’s uru4000 driver. Cargo dependencies have their own licenses. The lockfile records the dependency versions used to build the helper.