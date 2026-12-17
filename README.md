# Shiftline

Shiftline is a Flutter workspace for employee registration, time and attendance, and estimated gross payroll in PKR. New workspaces start empty. On upgrade, Shiftline removes recognized sample employees and simulated punches while keeping real records and gateway settings.

## Run locally

```powershell
flutter pub get
flutter run -d chrome
```

The project includes Web, Windows and Android targets. Use `flutter run -d windows` on a machine with the Windows C++ toolchain, or choose an Android emulator or connected phone from `flutter devices`.

## DigitalPersona 4500 over USB

### Windows on Arm (Snapdragon)

Shiftline uses a native ARM64 WinUSB helper on these PCs. Connect the reader and confirm that its hardware ID is `USB\VID_05BA&PID_000A` in Device Manager. For a reader without an installed driver, choose **Update driver → Browse my computer for drivers → Let me pick from a list of available drivers on my computer → Universal Serial Bus devices → WinUsb Device**. Windows may display a compatibility prompt because the reader does not advertise the generic WinUSB ID. Use the Microsoft-supplied WinUSB driver and keep signature enforcement enabled. [Windows on Arm driver requirements](https://learn.microsoft.com/en-us/windows/arm/faq) · [WinUSB installation on ARM64](https://github.com/pbatard/libwdi/issues/289)

Keep `shiftline_reader.exe` beside the Shiftline executable. If building from source, [build the ARM64 reader helper](windows/winusb_reader/README.md) before running `flutter build windows`. After the driver is active, use **Devices → Check USB reader**.

### Windows on Intel or AMD

Shiftline uses direct fingerprint capture through the HID U.are.U C SDK. Install the reader driver that ships with the matching **HID DigitalPersona x64 Windows SDK runtime**. Use the [HID DigitalPersona developer center](https://sdk.hidglobal.com/node/34864) to obtain the runtime and follow HID’s installation instructions for your Windows version. The Windows Hello driver alone does not supply the SDK.

Run the Windows app from its build folder. It loads the vendor runtime from the application folder or a trusted Windows runtime location. If the SDK package places the runtime outside those locations, deploy its matching x64 `dpfpdd.dll`, `dpfj.dll` and vendor runtime dependencies alongside the Shiftline executable according to HID’s deployment instructions. Keep the generated Flutter DLLs and `data` folder with the executable.

### Enroll and record attendance

1. Connect one reader. In **Devices → Check USB reader**, verify that the app can open it. Close other fingerprint software if it holds the reader.
2. In **Employees → Add employee**, fill in the profile and choose **Enroll two fingerprints**. Choose **Scan finger 1** to start. Finger labels are optional. On a WinUSB station, place the finger once and hold it still until the app asks you to lift. Repeat with a different finger for **Scan finger 2**. The HID SDK station may ask for additional touches. The capture window closes when both fingers are ready. Select **Register employee** to save them with the profile.
3. Use **Overview** or **Attendance**. The live scanner starts automatically and shows the matched employee, finger label, and time. A scan opens a check-in, and the employee’s next scan closes it. Wait five seconds between scans for the same employee. Saved fingerprints and open sessions are available after restarting Shiftline. The **Employees** list shows saved finger labels. Older enrollments appear as unlabeled slots. Open an employee profile and select **Verify saved finger** to check which slot matches without recording attendance.

Shiftline does not store raw fingerprint images. It protects enrollment templates with Windows DPAPI for the current Windows account before writing them to local storage. Keep the employee data under that Windows profile so the station can unlock its templates. The Flutter web and Android interfaces support gateway punches. Direct USB capture uses Windows.

## Link a network terminal

Create the fingerprint or face enrollment on the terminal. In Shiftline, register the employee using the exact terminal user ID, including leading zeros. Shiftline imports punch events and keeps unlinked punches available until their IDs are registered.

For a file import, open **Devices → Import punches**. Map the terminal’s export to these three CSV columns:

```csv
deviceUserId,timestamp,direction
0007,2026-12-11T09:03:00+05:00,in
0007,2026-12-11T17:03:00+05:00,out
```

For live sync, a terminal-specific gateway must translate the device’s API, SDK, or push feed into the following response. Configure its endpoint in **Devices → Configure gateway**. Shiftline uses an HTTP GET every two seconds while the app is open. It deduplicates events by device user ID, timestamp and direction, so returning recent events on each poll is safe. Use **Scan on machine** in registration to link a fresh punch, or register an unlinked ID from the Devices page.

```json
[
  {"deviceUserId": "0007", "timestamp": "2026-12-11T09:03:00+05:00", "direction": "in"},
  {"deviceUserId": "0007", "timestamp": "2026-12-11T17:03:00+05:00", "direction": "out"}
]
```

Use ISO 8601 timestamps with an explicit offset. Dates and hours are grouped in the local timezone of the computer or phone running Shiftline. Use HTTPS for the gateway. An app running in a browser also needs the gateway to allow its origin through CORS if hosted on a different origin. The app accepts plain HTTP loopback endpoints for local testing where supported.

## Attendance and payroll rules

- Employees have a start date, expected daily hours and scheduled start time. The default schedule is Monday through Friday, with a 10-minute late grace period.
- Attendance pairs check-ins and check-outs in time order across calendar days. After checkout, overnight hours count toward the dates on which they were worked. Open sessions and unmatched check-outs appear in the attendance table.
- Hourly pay uses all completed hours. Daily pay credits each day proportionally to expected hours, capped at one day per calendar date. Monthly pay divides the rate across the month’s weekdays and credits each weekday proportionally to completed hours, up to one day.
- Payroll shows estimated gross amounts and supports CSV export. The calculation excludes taxes, deductions, bonuses and overtime premiums. Editing pay or schedule settings recalculates historical estimates using the new settings.

This first version stores records locally and has no administrator sign-in or shared backend. Use sample data for evaluation. A production rollout that collects real CNICs or payroll details needs authenticated access and secure storage. Verify the physical USB reader on the Windows station where the HID runtime is installed.
