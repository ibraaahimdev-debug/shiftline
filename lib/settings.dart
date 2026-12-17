part of 'screens.dart';

/// App version shown in Settings; keep in step with pubspec.yaml.
const appVersion = '1.0.0';

const _weekdayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _danger = Color(0xffa24758);
const _dangerSoft = Color(0xfffbeaed);

String _relative(DateTime time) {
  final days = dayOf(DateTime.now()).difference(dayOf(time)).inDays;
  return switch (days) {
    0 => 'today at ${clockTime(time)}',
    1 => 'yesterday at ${clockTime(time)}',
    < 7 => '$days days ago',
    _ => 'on ${longDate(time)}',
  };
}

String _fileSize(int bytes) => bytes < 1024
    ? '$bytes B'
    : bytes < 1024 * 1024
    ? '${(bytes / 1024).toStringAsFixed(1)} KB'
    : '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';

/// Keeps spreadsheet apps from reading a cell as a formula.
String _csvText(String value) =>
    RegExp(r'^[\s]*[=+\-@]').hasMatch(value) ? "'$value" : value;

/// Saves one automatic copy per day to the backup folder. Safe to call on
/// every launch; it does nothing when a copy from today already exists.
Future<void> runDailyBackup(Workforce store) async {
  if (!backupFolderSupported || !store.autoBackup) return;
  if (store.employees.isEmpty && store.punches.isEmpty) return;
  try {
    final today = dayOf(DateTime.now());
    final existing = await listBackupFiles();
    if (existing.any(
      (file) =>
          file.name.endsWith('-auto.json') && dayOf(file.modified) == today,
    )) {
      return;
    }
    await writeBackupFile(store.exportBackup(), tag: 'auto');
    await store.markBackedUp();
  } catch (_) {
    // A missed automatic copy is retried at the next launch.
  }
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.store, required this.notice});
  final Workforce store;
  final ValueChanged<String> notice;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  Workforce get store => widget.store;
  List<BackupFile> files = const [];
  String? folder;
  bool busy = false;

  ConnectionSettings? connection;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshFiles());
    unawaited(
      SharedPreferences.getInstance().then((preferences) {
        if (mounted) {
          setState(() => connection = ConnectionSettings(preferences));
        }
      }),
    );
  }

  void notice(String message) => widget.notice(message);

  Future<void> _refreshFiles() async {
    if (!backupFolderSupported) return;
    try {
      final path = await backupFolderPath();
      final list = await listBackupFiles();
      if (mounted) {
        setState(() {
          folder = path;
          files = list;
        });
      }
    } catch (_) {
      if (mounted) setState(() => folder = null);
    }
  }

  Future<void> _guard(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  // --------------------------------------------------------------- Backup

  Future<void> _backupNow() => _guard(() async {
    try {
      final file = await writeBackupFile(store.exportBackup(), tag: 'manual');
      await store.markBackedUp();
      await _refreshFiles();
      notice('Backup saved: ${file?.name ?? 'backup folder'}');
    } catch (_) {
      notice('Could not write to the backup folder.');
    }
  });

  Future<void> _saveBackupAs() => _guard(() async {
    try {
      final stamp = DateFormat('yyyy-MM-dd-HHmm').format(DateTime.now());
      final saved = await FilePicker.saveFile(
        fileName: '$brandFilePrefix-backup-$stamp.json',
        bytes: utf8.encode(store.exportBackup()),
        mimeType: 'application/json',
        dialogTitle: 'Save workspace backup',
        windowsOptions: const WindowsOptions(saveExtensions: ['json']),
        darwinOptions: const DarwinOptions(saveExtensions: ['json']),
        linuxOptions: const LinuxOptions(saveExtensions: ['json']),
      );
      // The browser downloads without reporting a location.
      if (saved == null && backupFolderSupported) return;
      await store.markBackedUp();
      notice('Backup saved.');
    } catch (_) {
      notice('Could not save the backup file.');
    }
  });

  Future<void> _restoreFromPicker() async {
    try {
      final picked = await FilePicker.pickFiles(
        dialogTitle: 'Choose a backup to restore',
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      final file = picked.firstOrNull;
      if (file == null) return;
      await _restore(utf8.decode(await file.readAsBytes()));
    } on FormatException catch (error) {
      notice(error.message);
    } catch (_) {
      notice('Could not open the backup file.');
    }
  }

  Future<void> _restoreFromFolder(BackupFile file) async {
    try {
      await _restore(await readBackupFile(file.path));
    } catch (_) {
      notice('Could not open ${file.name}.');
    }
  }

  Future<void> _restore(String text) async {
    final BackupInfo backup;
    try {
      backup = Workforce.inspectBackup(text);
    } on FormatException catch (error) {
      notice(error.message);
      return;
    }
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _RestoreDialog(store: store, backup: backup),
    );
    if (confirmed != true || !mounted) return;
    await _guard(() async {
      if (backupFolderSupported) {
        try {
          await writeBackupFile(store.exportBackup(), tag: 'before-restore');
        } catch (_) {
          notice(
            'Restore cancelled: a safety copy of the current data could not be saved.',
          );
          return;
        }
      }
      try {
        await store.restoreBackup(backup);
        notice(
          'Backup restored · ${backup.employees} employees · ${backup.punches} punches.',
        );
      } catch (_) {
        notice('Could not restore the backup. Your data was not changed.');
      }
      await _refreshFiles();
    });
  }

  Future<void> _openFolder({String? select}) async {
    try {
      await openBackupFolder(select: select);
    } catch (_) {
      notice('Could not open the backup folder.');
    }
  }

  Future<void> _delete(BackupFile file) async {
    final confirmed = await _confirm(
      title: 'Delete this backup?',
      message: '${file.name} will be removed from the backup folder.',
      action: 'Delete',
      destructive: true,
    );
    if (!confirmed) return;
    try {
      await deleteBackupFile(file.path);
    } catch (_) {
      notice('Could not delete ${file.name}.');
    }
    await _refreshFiles();
  }

  Future<bool> _confirm({
    required String title,
    required String message,
    required String action,
    bool destructive = false,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 400,
            child: Text(message, style: type(13, color: muted, height: 1.45)),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: destructive
                  ? FilledButton.styleFrom(backgroundColor: _danger)
                  : null,
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  // ------------------------------------------------------- Attendance rules

  Future<void> _toggleOffDay(int weekday, bool off) async {
    final days = {...store.weeklyOffDays};
    off ? days.add(weekday) : days.remove(weekday);
    try {
      await store.setAttendanceRules(weeklyOff: days);
    } on FormatException catch (error) {
      notice(error.message);
    } catch (_) {
      notice('Could not save the work week.');
    }
  }

  Future<void> _setGrace(int? minutes) async {
    if (minutes == null) return;
    try {
      await store.setAttendanceRules(grace: minutes);
    } catch (_) {
      notice('Could not save the grace period.');
    }
  }

  Future<void> _addHoliday() async {
    final result = await showDialog<(DateTime, String)>(
      context: context,
      builder: (_) => const _HolidayDialog(),
    );
    if (result == null) return;
    try {
      await store.addHoliday(result.$1, result.$2);
      notice('${result.$2} added on ${longDate(result.$1)}.');
    } on FormatException catch (error) {
      notice(error.message);
    } catch (_) {
      notice('Could not save the holiday.');
    }
  }

  Future<void> _removeHoliday(DateTime day, String name) async {
    try {
      await store.removeHoliday(day);
      notice('$name removed.');
    } catch (_) {
      notice('Could not remove the holiday.');
    }
  }

  // ------------------------------------------------------------- Security

  Future<String?> _askPin(
    String title,
    String subtitle, {
    String? Function(String)? check,
  }) => showDialog<String>(
    context: context,
    builder: (_) =>
        _SettingsPinDialog(title: title, subtitle: subtitle, check: check),
  );

  Future<bool> _verifyCurrentPin() async {
    final pin = await _askPin(
      'Enter current PIN',
      'Confirm it is you before changing the display lock.',
      check: (pin) => store.checkDisplayPin(pin) ? null : 'Incorrect PIN.',
    );
    return pin != null;
  }

  Future<void> _setPin() async {
    if (store.hasDisplayPin && !await _verifyCurrentPin()) return;
    if (!mounted) return;
    final pin = await _askPin(
      store.hasDisplayPin ? 'Choose a new PIN' : 'Set an exit PIN',
      'Use 4 to 8 digits. It is needed to close the attendance display.',
    );
    if (pin == null || !mounted) return;
    final again = await _askPin(
      'Confirm the PIN',
      'Enter the same PIN again.',
      check: (value) => value == pin ? null : 'PINs do not match.',
    );
    if (again == null) return;
    try {
      await store.setDisplayPin(pin);
      notice('Exit PIN saved.');
    } catch (_) {
      notice('Could not save the exit PIN.');
    }
  }

  Future<void> _removePin() async {
    if (!await _verifyCurrentPin()) return;
    try {
      await store.setDisplayPin(null);
      notice('Exit PIN removed. The display can be closed freely.');
    } catch (_) {
      notice('Could not remove the exit PIN.');
    }
  }

  // ---------------------------------------------------------------- Export

  Future<void> _saveCsv(String name, List<List<Object?>> rows) async {
    try {
      final stamp = DateFormat('yyyy-MM-dd').format(DateTime.now());
      await FilePicker.saveFile(
        fileName: '$brandFilePrefix-$name-$stamp.csv',
        bytes: utf8.encode(const ListToCsvConverter().convert(rows)),
        mimeType: 'text/csv',
        windowsOptions: const WindowsOptions(saveExtensions: ['csv']),
        darwinOptions: const DarwinOptions(saveExtensions: ['csv']),
        linuxOptions: const LinuxOptions(saveExtensions: ['csv']),
      );
    } catch (_) {
      notice('Could not export the file.');
    }
  }

  Future<void> _exportEmployees() => _saveCsv('employees', [
    [
      'Device user ID',
      'Name',
      'Department',
      'Designation',
      'Email',
      'Phone',
      'CNIC',
      'Pay basis',
      'Rate PKR',
      'Daily hours',
      'Shift start',
      'Start date',
      'Fingerprints enrolled',
    ],
    for (final person in [
      ...store.employees,
    ]..sort((a, b) => a.name.compareTo(b.name)))
      [
        _csvText(person.id),
        _csvText(person.name),
        _csvText(person.department),
        _csvText(person.designation),
        _csvText(person.email),
        _csvText(person.phone),
        _csvText(person.cnic),
        person.basis.label,
        person.rate,
        person.dailyHours,
        '${(person.shiftStart ~/ 60).toString().padLeft(2, '0')}:'
            '${(person.shiftStart % 60).toString().padLeft(2, '0')}',
        DateFormat('yyyy-MM-dd').format(person.startDate),
        person.fingerprints.length,
      ],
  ]);

  /// Same columns as CSV import, so the file can be imported elsewhere.
  Future<void> _exportPunches() => _saveCsv('punches', [
    ['deviceUserId', 'timestamp', 'direction'],
    for (final punch in [
      ...store.punches,
    ]..sort((a, b) => a.time.compareTo(b.time)))
      [punch.id, punch.time.toUtc().toIso8601String(), punch.kind.wire],
  ]);

  // ----------------------------------------------------------------- Reset

  Future<void> _reset() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => const _EraseDialog(),
    );
    if (confirmed != true || !mounted) return;
    await _guard(() async {
      if (backupFolderSupported) {
        try {
          await writeBackupFile(store.exportBackup(), tag: 'before-erase');
        } catch (_) {
          notice('Erase cancelled: a safety copy could not be saved first.');
          return;
        }
      }
      try {
        await store.resetWorkspace();
        notice(
          backupFolderSupported
              ? 'Workspace erased. A safety copy is in the backup folder.'
              : 'Workspace erased.',
        );
      } catch (_) {
        notice('Could not erase the workspace.');
      }
      await _refreshFiles();
    });
  }

  // ------------------------------------------------------ Server connection

  Future<void> _connect() async {
    final settings = connection;
    if (settings == null) return;
    final connected = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) =>
          ServerConnectDialog(settings: settings, store: store),
    );
    if (connected == true && mounted) AppRestart.of(context);
  }

  Future<void> _disconnect() async {
    final settings = connection;
    if (settings == null) return;
    final sure = await _confirm(
      title: 'Disconnect from the server?',
      message:
          'This computer goes back to its own saved data. Changes made on the server are not copied here; save a backup first if you need them.',
      action: 'Disconnect',
    );
    if (!sure || !mounted) return;
    final token = await settings.readToken();
    final api = settings.api(token: token);
    try {
      await api.logout();
    } catch (_) {
      // Signing out of the server is best effort.
    } finally {
      api.close();
    }
    await settings.disconnect();
    if (mounted) AppRestart.of(context);
  }

  Widget _connectionSection() {
    final settings = connection;
    return ValueListenableBuilder<String?>(
      valueListenable: store.connectionProblem,
      builder: (context, problem, _) {
        final remote = store.isRemote;
        return _section(
          'Server connection',
          remote
              ? 'Data is kept on the factory server and shared by every signed-in computer.'
              : 'Data is kept on this computer only. Connect to the factory server to share it.',
          Icons.dns_outlined,
          trailing: Tag(
            !remote
                ? 'This computer'
                : problem == null
                ? 'Connected'
                : 'Offline',
            dot: true,
            background: !remote
                ? canvas
                : problem == null
                ? mint
                : const Color(0xfffff4e0),
            foreground: !remote
                ? muted
                : problem == null
                ? teal
                : const Color(0xff8c612c),
          ),
          [
            if (remote) _infoRow('Server', settings?.url ?? ''),
            if (remote && problem != null) _infoRow('Problem', problem),
            if (remote)
              _infoRow(
                'Punch gateway',
                store.pollsGateway
                    ? 'Pulled by this computer'
                    : 'Pulled by the factory PC',
              ),
            if (remote) const SizedBox(height: 8),
            if (!kIsWeb)
              _buttons([
                FilledButton.icon(
                  onPressed: settings == null ? null : _connect,
                  icon: const Icon(Icons.link_rounded, size: 17),
                  label: Text(remote ? 'Sign in again' : 'Connect to server'),
                ),
                if (remote)
                  OutlinedButton.icon(
                    onPressed: settings == null ? null : _disconnect,
                    icon: const Icon(Icons.link_off_rounded, size: 17),
                    label: const Text('Disconnect'),
                  ),
              ]),
          ],
        );
      },
    );
  }

  // ----------------------------------------------------------------- Build

  Widget _section(
    String title,
    String subtitle,
    IconData icon,
    List<Widget> children, {
    Widget? trailing,
  }) => Surface(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PanelTitle(title, subtitle, icon: icon, trailing: trailing),
        const SizedBox(height: 16),
        ...children,
      ],
    ),
  );

  Widget _buttons(List<Widget> children) =>
      Wrap(spacing: 8, runSpacing: 8, children: children);

  Widget _infoRow(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 130,
          child: Text(label, style: type(12.5, color: muted)),
        ),
        Expanded(
          child: SelectableText(
            value,
            style: type(12.5, weight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );

  Widget _backupSection() {
    final last = store.lastBackupAt;
    final stale =
        last == null ||
        DateTime.now().difference(last) > const Duration(days: 7);
    return _section(
      'Backup & restore',
      'A backup holds every employee, punch, leave request, salary payment and setting.',
      Icons.backup_outlined,
      trailing: Tag(
        last == null ? 'No backup yet' : 'Backed up ${_relative(last)}',
        icon: stale ? Icons.warning_amber_rounded : Icons.check_circle_outline,
        background: stale ? const Color(0xfffff4e0) : mint,
        foreground: stale ? const Color(0xff8a5a12) : teal,
      ),
      [
        Text(
          'Current workspace: ${store.employees.length} employees · '
          '${store.punches.length} punches · ${store.leaveRecords.length} leave records',
          style: type(12.5, color: muted),
        ),
        const SizedBox(height: 14),
        _buttons([
          if (backupFolderSupported)
            FilledButton.icon(
              onPressed: busy ? null : _backupNow,
              icon: const Icon(Icons.backup_outlined, size: 17),
              label: const Text('Back up now'),
            ),
          (backupFolderSupported ? OutlinedButton.icon : FilledButton.icon)(
            onPressed: busy ? null : _saveBackupAs,
            icon: const Icon(Icons.save_alt_rounded, size: 17),
            label: const Text('Save backup as…'),
          ),
          OutlinedButton.icon(
            onPressed: busy ? null : _restoreFromPicker,
            icon: const Icon(Icons.restore_rounded, size: 17),
            label: const Text('Restore from file'),
          ),
          if (backupFolderSupported)
            OutlinedButton.icon(
              onPressed: _openFolder,
              icon: const Icon(Icons.folder_open_outlined, size: 17),
              label: const Text('Open backup folder'),
            ),
        ]),
        if (backupFolderSupported) ...[
          const SizedBox(height: 18),
          const Divider(),
          Material(
            type: MaterialType.transparency,
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: store.autoBackup,
              activeThumbColor: white,
              activeTrackColor: teal,
              onChanged: (value) async {
                try {
                  await store.setAutoBackup(value);
                  if (value) {
                    await runDailyBackup(store);
                    await _refreshFiles();
                  }
                } catch (_) {
                  notice('Could not save this setting.');
                }
              },
              title: Text(
                'Automatic daily backup',
                style: type(13.5, weight: FontWeight.w600),
              ),
              subtitle: Text(
                'Saves a copy when the app opens each day and keeps the latest '
                '$keepBackupFiles copies${folder == null ? '' : ' in $folder'}.',
                style: type(12, color: muted, height: 1.4),
              ),
            ),
          ),
          const Divider(),
          const SizedBox(height: 12),
          Text('Backups in folder', style: type(13.5, weight: FontWeight.w600)),
          const SizedBox(height: 6),
          if (files.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                'No backups yet. Use “Back up now” to make the first one.',
                style: type(12.5, color: muted),
              ),
            )
          else
            for (final file in files.take(8)) _backupRow(file),
          if (files.length > 8)
            TextButton(
              onPressed: _openFolder,
              child: Text('Show all ${files.length} backups'),
            ),
        ],
      ],
    );
  }

  Widget _backupRow(BackupFile file) {
    final kind = file.name.endsWith('-auto.json')
        ? 'Automatic'
        : file.name.contains('-before-')
        ? 'Safety copy'
        : 'Manual';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: chip,
              borderRadius: BorderRadius.circular(11),
            ),
            child: const Icon(
              Icons.description_outlined,
              size: 18,
              color: muted,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${longDate(file.modified)} · ${clockTime(file.modified)}',
                  style: type(13, weight: FontWeight.w600),
                ),
                Text(
                  '$kind · ${_fileSize(file.bytes)} · ${file.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: type(11.5, color: muted),
                ),
              ],
            ),
          ),
          TextButton.icon(
            onPressed: busy ? null : () => _restoreFromFolder(file),
            icon: const Icon(Icons.restore_rounded, size: 16),
            label: const Text('Restore'),
          ),
          IconButton(
            tooltip: 'Show in folder',
            onPressed: () => _openFolder(select: file.path),
            icon: const Icon(
              Icons.folder_open_outlined,
              size: 19,
              color: muted,
            ),
          ),
          IconButton(
            tooltip: 'Delete backup',
            onPressed: busy ? null : () => _delete(file),
            icon: const Icon(Icons.delete_outline, size: 19, color: muted),
          ),
        ],
      ),
    );
  }

  Widget _rulesSection() => _section(
    'Work week & lateness',
    'Used for attendance, absences and payroll estimates. Paid months stay as recorded.',
    Icons.event_note_outlined,
    [
      Text('Weekly off days', style: type(12.5, weight: FontWeight.w600)),
      const SizedBox(height: 8),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (var day = DateTime.monday; day <= DateTime.sunday; day++)
            FilterChip(
              label: Text(_weekdayNames[day - 1]),
              selected: store.weeklyOffDays.contains(day),
              backgroundColor: chip,
              onSelected: (off) => _toggleOffDay(day, off),
            ),
        ],
      ),
      const SizedBox(height: 18),
      Text('Late after', style: type(12.5, weight: FontWeight.w600)),
      const SizedBox(height: 8),
      DropdownButtonFormField<int>(
        initialValue: store.graceMinutes,
        key: ValueKey(store.graceMinutes),
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.timer_outlined, size: 18),
        ),
        items: [
          for (final minutes in {
            0,
            5,
            10,
            15,
            20,
            30,
            45,
            60,
            store.graceMinutes,
          }.toList()..sort())
            DropdownMenuItem(
              value: minutes,
              child: Text(
                minutes == 0
                    ? 'Right at shift start'
                    : '$minutes minutes after shift start',
              ),
            ),
        ],
        onChanged: _setGrace,
      ),
    ],
  );

  Widget _holidaySection() {
    final today = dayOf(DateTime.now());
    final all = store.holidays;
    final upcoming = all.where((entry) => !entry.$1.isBefore(today)).toList();
    final past = all
        .where((entry) => entry.$1.isBefore(today))
        .toList()
        .reversed;
    final shown = [...upcoming, ...past.take(3)];
    return _section(
      'Holidays',
      'Company holidays count as days off for everyone.',
      Icons.celebration_outlined,
      trailing: Tag(
        '${upcoming.length} upcoming',
        background: canvas,
        foreground: muted,
      ),
      [
        if (shown.isEmpty)
          Text('No holidays added.', style: type(12.5, color: muted)),
        for (final (date, name) in shown)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              children: [
                SizedBox(
                  width: 96,
                  child: Text(
                    longDate(date),
                    style: type(
                      12.5,
                      color: date.isBefore(today) ? faint : ink,
                      weight: FontWeight.w600,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    name,
                    overflow: TextOverflow.ellipsis,
                    style: type(
                      12.5,
                      color: date.isBefore(today) ? faint : muted,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Remove holiday',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _removeHoliday(date, name),
                  icon: const Icon(Icons.close_rounded, size: 17, color: muted),
                ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _addHoliday,
          icon: const Icon(Icons.add, size: 17),
          label: const Text('Add holiday'),
        ),
      ],
    );
  }

  Widget _securitySection() => _section(
    'Attendance display lock',
    'A PIN stops anyone from closing the full-screen attendance display.',
    Icons.lock_outline_rounded,
    trailing: Tag(
      store.hasDisplayPin ? 'PIN on' : 'No PIN',
      dot: true,
      background: store.hasDisplayPin ? mint : canvas,
      foreground: store.hasDisplayPin ? teal : muted,
    ),
    [
      _buttons([
        FilledButton.icon(
          onPressed: _setPin,
          icon: const Icon(Icons.pin_outlined, size: 17),
          label: Text(store.hasDisplayPin ? 'Change PIN' : 'Set PIN'),
        ),
        if (store.hasDisplayPin)
          OutlinedButton.icon(
            onPressed: _removePin,
            icon: const Icon(Icons.lock_open_rounded, size: 17),
            label: const Text('Remove PIN'),
          ),
      ]),
    ],
  );

  Widget _exportSection() => _section(
    'Export data',
    'Spreadsheet files for reporting or moving punches to another system.',
    Icons.file_download_outlined,
    [
      _buttons([
        OutlinedButton.icon(
          onPressed: store.employees.isEmpty ? null : _exportEmployees,
          icon: const Icon(Icons.group_outlined, size: 17),
          label: const Text('Employees CSV'),
        ),
        OutlinedButton.icon(
          onPressed: store.punches.isEmpty ? null : _exportPunches,
          icon: const Icon(Icons.fact_check_outlined, size: 17),
          label: const Text('Punch log CSV'),
        ),
      ]),
      const SizedBox(height: 10),
      Text(
        'The punch log uses the same columns as CSV import on the Devices page.',
        style: type(12, color: muted, height: 1.4),
      ),
    ],
  );

  Widget _aboutSection() {
    int checkouts = 0;
    for (final person in store.employees) {
      final first = store.payrollHistoryStart(person);
      for (
        var month = first;
        !month.isAfter(DateTime.now());
        month = DateTime(month.year, month.month + 1)
      ) {
        if (store.salaryCheckoutFor(person.id, month) != null) checkouts++;
      }
    }
    return _section(
      'About this workspace',
      store.isRemote
          ? 'Data is stored on the factory server (${store.storageLocation}).'
          : 'Data is stored on this computer for the current Windows user.',
      Icons.info_outline_rounded,
      [
        _infoRow('App', '$brandName attendance $appVersion'),
        _infoRow('Employees', '${store.employees.length}'),
        _infoRow('Punches', '${store.punches.length}'),
        _infoRow('Leave records', '${store.leaveRecords.length}'),
        _infoRow('Salary payments', '$checkouts'),
        _infoRow('Storage used', _fileSize(store.storageBytes)),
        if (folder != null) _infoRow('Backup folder', folder!),
      ],
    );
  }

  Widget _dangerSection() => Container(
    decoration: BoxDecoration(
      color: white,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: _dangerSoft, width: 1.5),
    ),
    padding: const EdgeInsets.all(24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PanelTitle(
          'Erase workspace',
          'Removes every employee, punch, leave and payroll record and setting from this computer.',
          icon: Icons.delete_forever_outlined,
        ),
        const SizedBox(height: 14),
        Text(
          backupFolderSupported
              ? 'A safety copy is saved to the backup folder first, so this can be undone with Restore.'
              : 'Save a backup first; this cannot be undone.',
          style: type(12, color: muted, height: 1.4),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: _danger),
          onPressed: busy ? null : _reset,
          icon: const Icon(Icons.delete_forever_outlined, size: 17),
          label: const Text('Erase all data'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _pageHeader(
        'Settings',
        'Backups, attendance rules, security and workspace data.',
        [
          if (busy)
            const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2.4, color: teal),
            ),
        ],
      ),
      _backupSection(),
      const SizedBox(height: 14),
      _connectionSection(),
      const SizedBox(height: 14),
      _fieldGrid([_rulesSection(), _holidaySection()]),
      const SizedBox(height: 14),
      _fieldGrid([_securitySection(), _exportSection()]),
      const SizedBox(height: 14),
      _fieldGrid([_aboutSection(), _dangerSection()]),
    ],
  );
}

class _RestoreDialog extends StatelessWidget {
  const _RestoreDialog({required this.store, required this.backup});
  final Workforce store;
  final BackupInfo backup;

  @override
  Widget build(BuildContext context) {
    TableRow row(String label, int now, int restored) => TableRow(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(label, style: type(12.5, color: muted)),
        ),
        Text('$now', style: type(12.5), textAlign: TextAlign.right),
        Text(
          '$restored',
          style: type(12.5, weight: FontWeight.w700),
          textAlign: TextAlign.right,
        ),
      ],
    );
    final created = backup.createdAt;
    return AlertDialog(
      scrollable: true,
      title: const Text('Restore this backup?'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              created == null
                  ? 'This file has no backup date.'
                  : 'Made on ${longDate(created)} at ${clockTime(created)}.',
              style: type(13, weight: FontWeight.w600),
            ),
            const SizedBox(height: 14),
            Table(
              columnWidths: const {
                0: FlexColumnWidth(2),
                1: FlexColumnWidth(),
                2: FlexColumnWidth(),
              },
              children: [
                TableRow(
                  children: [
                    const SizedBox(),
                    Text(
                      'Now',
                      style: type(11.5, color: faint),
                      textAlign: TextAlign.right,
                    ),
                    Text(
                      'Backup',
                      style: type(11.5, color: faint),
                      textAlign: TextAlign.right,
                    ),
                  ],
                ),
                row('Employees', store.employees.length, backup.employees),
                row('Punches', store.punches.length, backup.punches),
                row('Leave records', store.leaveRecords.length, backup.leave),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              'Everything in the workspace is replaced by the backup. '
              '${backupFolderSupported ? 'A safety copy of the current data is saved to the backup folder first.' : 'Save a backup of the current data first if you may need it.'}',
              style: type(12.5, color: muted, height: 1.45),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Restore'),
        ),
      ],
    );
  }
}

class _HolidayDialog extends StatefulWidget {
  const _HolidayDialog();
  @override
  State<_HolidayDialog> createState() => _HolidayDialogState();
}

class _HolidayDialogState extends State<_HolidayDialog> {
  final name = TextEditingController();
  final form = GlobalKey<FormState>();
  DateTime date = dayOf(DateTime.now());

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  void _submit() {
    if (form.currentState?.validate() ?? false) {
      Navigator.pop(context, (date, name.text.trim()));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Add holiday'),
    content: SizedBox(
      width: 360,
      child: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextFormField(
              controller: name,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Holiday name',
                hintText: 'Eid ul-Fitr',
              ),
              onFieldSubmitted: (_) => _submit(),
              validator: (value) =>
                  (value?.trim().isEmpty ?? true) ? 'Name the holiday.' : null,
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: date,
                  firstDate: DateTime(2000),
                  lastDate: DateTime(2100),
                );
                if (picked != null && mounted) setState(() => date = picked);
              },
              icon: const Icon(Icons.calendar_today_outlined, size: 16),
              label: Text(DateFormat('EEEE, d MMM yyyy').format(date)),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Add holiday')),
    ],
  );
}

class _SettingsPinDialog extends StatefulWidget {
  const _SettingsPinDialog({
    required this.title,
    required this.subtitle,
    this.check,
  });
  final String title, subtitle;
  final String? Function(String)? check;
  @override
  State<_SettingsPinDialog> createState() => _SettingsPinDialogState();
}

class _SettingsPinDialogState extends State<_SettingsPinDialog> {
  final pin = TextEditingController();
  String? error;

  @override
  void dispose() {
    pin.dispose();
    super.dispose();
  }

  void _submit() {
    final value = pin.text;
    final problem = !RegExp(r'^\d{4,8}$').hasMatch(value)
        ? 'Use 4 to 8 digits.'
        : widget.check?.call(value);
    if (problem != null) {
      setState(() => error = problem);
      pin.clear();
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 340,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.subtitle, style: type(13, color: muted, height: 1.4)),
          const SizedBox(height: 14),
          TextField(
            controller: pin,
            autofocus: true,
            obscureText: true,
            keyboardType: TextInputType.number,
            maxLength: 8,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: 'PIN',
              errorText: error,
              counterText: '',
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Continue')),
    ],
  );
}

class _EraseDialog extends StatefulWidget {
  const _EraseDialog();
  @override
  State<_EraseDialog> createState() => _EraseDialogState();
}

class _EraseDialogState extends State<_EraseDialog> {
  final confirm = TextEditingController();

  @override
  void dispose() {
    confirm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Erase all data?'),
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Every employee, fingerprint, punch, leave request, salary record and '
            'setting will be removed. Type ERASE to confirm.',
            style: type(13, color: muted, height: 1.45),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: confirm,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(hintText: 'ERASE'),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        style: FilledButton.styleFrom(backgroundColor: _danger),
        onPressed: confirm.text.trim() == 'ERASE'
            ? () => Navigator.pop(context, true)
            : null,
        child: const Text('Erase everything'),
      ),
    ],
  );
}
