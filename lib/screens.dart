import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:csv/csv.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backup_folder.dart';
import 'components.dart';
import 'connection.dart';
import 'employee_report.dart';
import 'fingerprint.dart';
import 'kiosk_window.dart';
import 'workforce.dart';

part 'records.dart';
part 'devices.dart';
part 'machine.dart';
part 'verify_fingerprint.dart';
part 'employee_report_dialog.dart';
part 'leave.dart';
part 'display.dart';
part 'settings.dart';

class DepartmentPanel extends StatelessWidget {
  const DepartmentPanel({super.key, required this.people});
  final List<Employee> people;

  @override
  Widget build(BuildContext context) {
    final counts = <String, int>{};
    for (final employee in people) {
      counts.update(
        employee.department,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }
    final entries = counts.entries.toList()
      ..sort((a, b) {
        final count = b.value.compareTo(a.value);
        return count == 0 ? a.key.compareTo(b.key) : count;
      });
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PanelTitle(
            'By department',
            'Registered headcount',
            icon: Icons.apartment_outlined,
            trailing: Tag(
              '${people.length} total',
              background: canvas,
              foreground: muted,
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 215,
            child: entries.isEmpty
                ? const EmptyState(
                    'Departments appear as employees are registered.',
                  )
                : ListView.separated(
                    primary: false,
                    padding: EdgeInsets.zero,
                    itemCount: entries.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      return Column(
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  entry.key,
                                  overflow: TextOverflow.ellipsis,
                                  style: type(12, weight: FontWeight.w700),
                                ),
                              ),
                              Text(
                                '${entry.value}',
                                style: type(
                                  12,
                                  color: muted,
                                  weight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: LinearProgressIndicator(
                              value: entry.value / entries.first.value,
                              minHeight: 7,
                              backgroundColor: const Color(0xffedf1f5),
                              color: index == 0
                                  ? const Color(0xff31cc94)
                                  : const Color(0xffa7e4ce),
                              semanticsLabel:
                                  '${entry.key}, ${entry.value} employees',
                            ),
                          ),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class ActivityPanel extends StatelessWidget {
  const ActivityPanel({
    super.key,
    required this.punches,
    required this.store,
    this.onOpen,
    this.title = 'Recent activity',
  });
  final List<Punch> punches;
  final Workforce store;
  final VoidCallback? onOpen;
  final String title;

  @override
  Widget build(BuildContext context) => Surface(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PanelTitle(
          title,
          'Latest recorded punches',
          icon: Icons.history_rounded,
          trailing: onOpen == null
              ? null
              : TextButton(
                  onPressed: onOpen,
                  child: const Text('View attendance'),
                ),
        ),
        const SizedBox(height: 12),
        if (punches.isEmpty)
          const EmptyState('Punches will appear here as they come in.'),
        for (final punch in punches) ...[
          const Divider(),
          Builder(
            builder: (context) {
              final employee = store.employeeFor(punch.id);
              return ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: employee == null
                    ? const CircleAvatar(
                        backgroundColor: canvas,
                        child: Icon(Icons.fingerprint, size: 17, color: muted),
                      )
                    : PersonAvatar(employee),
                title: Text(
                  employee?.name ?? 'Device ID ${punch.id}',
                  style: type(13, weight: FontWeight.w700),
                ),
                subtitle: Text(
                  '${punch.kind.label} · ${punch.source}',
                  style: type(11, color: muted),
                ),
                trailing: Text(
                  '${longDate(punch.time)} · ${clockTime(punch.time)}',
                  style: type(11, color: muted, weight: FontWeight.w700),
                ),
              );
            },
          ),
        ],
      ],
    ),
  );
}

class EmployeeDialog extends StatefulWidget {
  const EmployeeDialog({
    super.key,
    required this.store,
    this.employee,
    this.deviceId,
  });
  final Workforce store;
  final Employee? employee;
  final String? deviceId;
  @override
  State<EmployeeDialog> createState() => _EmployeeDialogState();
}

class _EmployeeDialogState extends State<EmployeeDialog> {
  final form = GlobalKey<FormState>();
  late final List<TextEditingController> fields;
  late PayBasis basis;
  late TimeOfDay start;
  late DateTime startDate;
  late List<String> fingerprints;
  late List<String> fingerprintLabels;
  Uint8List? photo;
  bool loadingPhoto = false;
  String? photoError;

  @override
  void initState() {
    super.initState();
    final employee = widget.employee;
    fingerprints = employee?.fingerprints ?? const [];
    fingerprintLabels = employee?.fingerprintLabels ?? const [];
    photo = employee?.photo;
    basis = employee?.basis ?? PayBasis.monthly;
    startDate = employee?.startDate ?? dayOf(DateTime.now());
    final minutes = employee?.shiftStart ?? 540;
    start = TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60);
    fields = [
      employee?.name,
      employee?.email,
      employee?.phone,
      employee?.cnic,
      employee?.designation,
      employee?.department,
      employee?.id ?? widget.deviceId,
      employee?.rate.toString(),
      employee?.dailyHours.toString() ?? '8',
    ].map((value) => TextEditingController(text: value)).toList();
  }

  @override
  void dispose() {
    for (final field in fields) {
      field.dispose();
    }
    super.dispose();
  }

  String _field(int index) => fields[index].text.trim();

  String? _validate(int index, String value) {
    if (value.isEmpty) return 'Required';
    switch (index) {
      case 1:
        if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value)) {
          return 'Enter a valid email';
        }
      case 2:
        final phone = value.replaceAll(RegExp(r'[\s()-]'), '');
        if (!RegExp(r'^\+?\d{7,15}$').hasMatch(phone)) {
          return 'Enter a valid phone number';
        }
      case 3:
        final cnic = value.replaceAll(RegExp(r'[\s-]'), '');
        if (!RegExp(r'^\d{13}$').hasMatch(cnic)) return 'Enter 13 CNIC digits';
      case 6:
        if (widget.employee == null &&
            widget.store.employeeFor(value) != null) {
          return 'Device ID is already assigned';
        }
      case 7:
        final number = double.tryParse(value);
        if (number == null ||
            !number.isFinite ||
            number <= 0 ||
            number > 1000000000) {
          return 'Enter a positive pay rate up to 1 billion';
        }
      case 8:
        final number = double.tryParse(value);
        if (number == null || !number.isFinite || number <= 0 || number > 24) {
          return 'Enter hours between 0 and 24';
        }
    }
    return null;
  }

  Widget _input(
    int index,
    String label, {
    String? hint,
    TextInputType? keyboard,
  }) => TextFormField(
    controller: fields[index],
    keyboardType: keyboard,
    readOnly:
        index == 6 && (widget.employee != null || fingerprints.isNotEmpty),
    decoration: InputDecoration(labelText: label, hintText: hint),
    validator: (value) => _validate(index, value?.trim() ?? ''),
  );

  Future<void> _scanFingerprint() async {
    final replacing = fingerprints.length >= 2;
    final result = await showDialog<FingerprintEnrollmentResult>(
      context: context,
      builder: (_) => FingerprintEnrollment(
        store: widget.store,
        employeeId: widget.employee?.id,
        enrolled: replacing ? const [] : fingerprints,
        fingerLabels: fingerprintLabels,
        capturePlacement: fingerprintUsesWinUsb
            ? captureEnrollmentPlacement
            : null,
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      fingerprints = result.templates;
      fingerprintLabels = result.labels;
      if (widget.employee == null &&
          (_field(6).isEmpty || widget.store.employeeFor(_field(6)) != null)) {
        fields[6].text = widget.store.nextDeviceId('FP');
      }
    });
  }

  Future<void> _scanDeviceId() async {
    final punch = await showDialog<Punch>(
      context: context,
      builder: (_) => _TerminalEnrollment(store: widget.store),
    );
    if (!mounted || punch == null) return;
    fields[6].text = punch.id;
  }

  Future<void> _pickPhoto() async {
    setState(() {
      loadingPhoto = true;
      photoError = null;
    });
    try {
      final thumbnail = await _pickEmployeePhoto();
      if (mounted && thumbnail != null) setState(() => photo = thumbnail);
    } on FormatException catch (error) {
      if (mounted) setState(() => photoError = error.message);
    } catch (_) {
      if (mounted) setState(() => photoError = 'Could not open this photo.');
    } finally {
      if (mounted) setState(() => loadingPhoto = false);
    }
  }

  void _save() {
    if (!(form.currentState?.validate() ?? false)) return;
    final cnic = _field(3).replaceAll(RegExp(r'[\s-]'), '');
    Navigator.pop(
      context,
      Employee(
        name: _field(0),
        email: _field(1),
        phone: _field(2),
        cnic:
            '${cnic.substring(0, 5)}-${cnic.substring(5, 12)}-${cnic.substring(12)}',
        designation: _field(4),
        department: _field(5),
        id: _field(6),
        basis: basis,
        rate: double.parse(_field(7)),
        dailyHours: double.parse(_field(8)),
        shiftStart: start.hour * 60 + start.minute,
        startDate: startDate,
        fingerprints: fingerprints,
        fingerprintLabels: fingerprintLabels,
        photo: photo,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Dialog(
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 626),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(23),
        child: Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PanelTitle(
                widget.employee == null ? 'Register employee' : 'Edit employee',
                'Employee profile, attendance schedule and pay rate.',
                trailing: IconButton(
                  tooltip: 'Close',
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
              const SizedBox(height: 19),
              Text(
                'Employee details',
                style: type(13, weight: FontWeight.w800),
              ),
              const SizedBox(height: 11),
              Wrap(
                spacing: 9,
                runSpacing: 7,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  CircleAvatar(
                    radius: 25,
                    backgroundColor: mint,
                    foregroundImage: photo == null ? null : MemoryImage(photo!),
                    onForegroundImageError: photo == null ? null : (_, _) {},
                    child: const Icon(Icons.person_outline, color: teal),
                  ),
                  OutlinedButton.icon(
                    onPressed: loadingPhoto ? null : _pickPhoto,
                    icon: const Icon(Icons.add_a_photo_outlined, size: 17),
                    label: Text(
                      photo == null ? 'Add employee photo' : 'Change photo',
                    ),
                  ),
                  if (photo != null)
                    TextButton(
                      onPressed: loadingPhoto
                          ? null
                          : () => setState(() => photo = null),
                      child: const Text('Remove photo'),
                    ),
                ],
              ),
              if (photoError case final String error)
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              const SizedBox(height: 12),
              _fieldGrid([
                _input(0, 'Full name'),
                _input(
                  1,
                  'Email address',
                  keyboard: TextInputType.emailAddress,
                ),
                _input(2, 'Phone number', keyboard: TextInputType.phone),
                _input(
                  3,
                  'CNIC number',
                  hint: '00000-0000000-0',
                  keyboard: TextInputType.number,
                ),
                _input(4, 'Job designation'),
                _input(5, 'Department'),
              ]),
              const SizedBox(height: 18),
              Text(
                'Attendance and pay',
                style: type(13, weight: FontWeight.w800),
              ),
              const SizedBox(height: 11),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (fingerprintReaderSupported)
                    OutlinedButton.icon(
                      onPressed: _scanFingerprint,
                      icon: Icon(
                        fingerprints.length >= 2
                            ? Icons.check_circle_outline
                            : Icons.fingerprint,
                        size: 17,
                      ),
                      label: Text(switch (fingerprints.length) {
                        0 => 'Enroll two fingerprints',
                        1 => 'Enroll second fingerprint',
                        _ => 'Re-enroll fingerprints',
                      }),
                    ),
                  if (fingerprintReaderSupported &&
                      widget.employee != null &&
                      widget.employee!.fingerprints.isNotEmpty)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.verified_user_outlined, size: 17),
                      label: const Text('Verify saved finger'),
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) =>
                            VerifyFingerprintDialog(employee: widget.employee!),
                      ),
                    ),
                  if (widget.employee == null &&
                      fingerprints.isEmpty &&
                      widget.store.gateway.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: _scanDeviceId,
                      icon: const Icon(Icons.sensors, size: 17),
                      label: const Text('Scan on machine'),
                    ),
                ],
              ),
              if (fingerprints.isNotEmpty) ...[
                const SizedBox(height: 7),
                Text(
                  [
                    for (var index = 0; index < fingerprints.length; index++)
                      fingerprintSlotLabel(fingerprintLabels, index),
                  ].join(' · '),
                  style: type(12, color: muted),
                ),
              ],
              const SizedBox(height: 9),
              _fieldGrid([
                _input(
                  6,
                  'Biometric device user ID',
                  hint: 'User ID shown on the terminal',
                ),
                _input(
                  8,
                  'Expected hours per day',
                  keyboard: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
                DropdownButtonFormField<PayBasis>(
                  initialValue: basis,
                  decoration: const InputDecoration(labelText: 'Pay basis'),
                  items: [
                    for (final option in PayBasis.values)
                      DropdownMenuItem(
                        value: option,
                        child: Text(option.label),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => basis = value);
                  },
                ),
                _input(
                  7,
                  '${basis.label} rate (PKR)',
                  keyboard: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final time = await showTimePicker(
                      context: context,
                      initialTime: start,
                    );
                    if (time != null && mounted) setState(() => start = time);
                  },
                  icon: const Icon(Icons.schedule, size: 16),
                  label: Text('Shift starts ${start.format(context)}'),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final date = await showDatePicker(
                      context: context,
                      initialDate: startDate,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                    );
                    if (date != null && mounted) {
                      setState(() => startDate = date);
                    }
                  },
                  icon: const Icon(Icons.calendar_today_outlined, size: 16),
                  label: Text('Starts ${longDate(startDate)}'),
                ),
              ]),
              const SizedBox(height: 13),
              Text(
                'Off days, holidays and the ${widget.store.graceMinutes}-minute late grace period are set in Settings.',
                style: type(11, color: muted, height: 1.4),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: loadingPhoto ? null : _save,
                    child: Text(
                      widget.employee == null
                          ? 'Register employee'
                          : 'Save changes',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<Uint8List?> _pickEmployeePhoto() async {
  final file = await FilePicker.pickFile(
    dialogTitle: 'Choose employee photo',
    type: FileType.image,
  );
  if (file == null) return null;
  const limit = 8 * 1024 * 1024;
  if ((file.lengthSync() ?? 0) > limit) {
    throw const FormatException('Choose a photo smaller than 8 MB.');
  }
  final bytes = await file.readAsBytes();
  if (bytes.isEmpty || bytes.length > limit) {
    throw const FormatException('Choose a photo smaller than 8 MB.');
  }
  return _photoThumbnail(bytes);
}

Future<Uint8List> _photoThumbnail(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      if (descriptor.width * descriptor.height > 32000000) {
        throw const FormatException('Choose a photo under 32 megapixels.');
      }
      final wide = descriptor.width >= descriptor.height;
      final codec = await descriptor.instantiateCodec(
        targetWidth: wide && descriptor.width > 320 ? 320 : null,
        targetHeight: !wide && descriptor.height > 320 ? 320 : null,
      );
      try {
        final frame = await codec.getNextFrame();
        try {
          final data = await frame.image.toByteData(
            format: ui.ImageByteFormat.png,
          );
          if (data == null) {
            throw const FormatException('Could not open this photo.');
          }
          return data.buffer.asUint8List(
            data.offsetInBytes,
            data.lengthInBytes,
          );
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

Widget _fieldGrid(List<Widget> fields) => LayoutBuilder(
  builder: (context, constraints) {
    final width = constraints.maxWidth;
    final fieldWidth = width >= 450 ? (width - 12) / 2 : width;
    return Wrap(
      spacing: 12,
      runSpacing: 13,
      children: [
        for (final field in fields) SizedBox(width: fieldWidth, child: field),
      ],
    );
  },
);

Widget _pageHeader(String title, String subtitle, List<Widget> actions) =>
    Padding(
      padding: const EdgeInsets.only(bottom: 19),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final description = PanelTitle(title, subtitle, large: true);
          final controls = Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: actions,
          );
          return constraints.maxWidth < 845
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [description, const SizedBox(height: 13), controls],
                )
              : Row(
                  children: [
                    Expanded(child: description),
                    const SizedBox(width: 14),
                    controls,
                  ],
                );
        },
      ),
    );

Widget _table(List<String> titles, List<DataRow> rows) => LayoutBuilder(
  builder: (context, constraints) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: ConstrainedBox(
      constraints: BoxConstraints(minWidth: constraints.maxWidth),
      child: DataTable(
        showCheckboxColumn: false,
        headingRowColor: const WidgetStatePropertyAll(Color(0xfff6f8fa)),
        headingTextStyle: type(12, color: muted, weight: FontWeight.w700),
        dataTextStyle: type(13, color: ink),
        headingRowHeight: 45,
        dataRowMinHeight: 56,
        dataRowMaxHeight: 65,
        columns: [for (final title in titles) DataColumn(label: Text(title))],
        rows: rows,
      ),
    ),
  ),
);

Widget _person(Employee employee) => Row(
  mainAxisSize: MainAxisSize.min,
  children: [
    PersonAvatar(employee),
    const SizedBox(width: 9),
    Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(employee.name, style: type(13, weight: FontWeight.w800)),
        Text(employee.designation, style: type(11, color: muted)),
      ],
    ),
  ],
);
