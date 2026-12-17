import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:csv/csv.dart';
import 'package:flutter/foundation.dart' show ValueListenable, setEquals, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'server_api.dart';
import 'workspace_storage.dart';

DateTime dayOf(DateTime time) => DateTime(time.year, time.month, time.day);
DateTime shiftDay(DateTime time, int days) =>
    DateTime(time.year, time.month, time.day + days);

/// A day and month, such as "13 Dec", for tight spaces like chart axes.
String shortDate(DateTime time) => DateFormat('d MMM').format(time);

/// The app's standard date, such as "13 Dec 2026".
String longDate(DateTime time) => DateFormat('d MMM yyyy').format(time);
String clockTime(DateTime time) => DateFormat('h:mm a').format(time);
String money(double value) =>
    'Rs ${NumberFormat('#,##0.##', 'en').format(value)}';
String hours(double value) => '${NumberFormat('0.##', 'en').format(value)} h';

String fingerprintSlotLabel(List<String> labels, int slot) {
  final label = labels.elementAtOrNull(slot);
  return label == null || label.isEmpty
      ? 'Finger ${slot + 1} (unlabeled)'
      : label;
}

enum PayBasis {
  hourly('Hourly'),
  daily('Daily'),
  monthly('Monthly');

  const PayBasis(this.label);
  final String label;
}

enum PunchKind {
  entry('Check in', 'in'),
  exit('Check out', 'out');

  const PunchKind(this.label, this.wire);
  final String label, wire;
  static PunchKind parse(String input) => switch (input.trim().toLowerCase()) {
    'in' => entry,
    'out' => exit,
    _ => throw const FormatException('Punch direction must be in or out.'),
  };
}

enum DayStatus {
  present('Present'),
  late('Late'),
  absent('Absent'),
  paidLeave('Paid leave'),
  pending('Shift pending'),
  off('Off schedule');

  const DayStatus(this.label);
  final String label;
}

class Employee {
  const Employee({
    required this.id,
    required this.name,
    required this.email,
    required this.phone,
    required this.cnic,
    required this.designation,
    required this.department,
    required this.basis,
    required this.rate,
    required this.dailyHours,
    required this.shiftStart,
    required this.startDate,
    this.fingerprints = const [],
    this.fingerprintLabels = const [],
    this.photo,
  });

  final String id, name, email, phone, cnic, designation, department;
  final PayBasis basis;
  final double rate, dailyHours;
  final int shiftStart;
  final DateTime startDate;
  final List<String> fingerprints;
  final List<String> fingerprintLabels;
  final Uint8List? photo;

  Employee withPhoto(Uint8List bytes) => Employee(
    id: id,
    name: name,
    email: email,
    phone: phone,
    cnic: cnic,
    designation: designation,
    department: department,
    basis: basis,
    rate: rate,
    dailyHours: dailyHours,
    shiftStart: shiftStart,
    startDate: startDate,
    fingerprints: fingerprints,
    fingerprintLabels: fingerprintLabels,
    photo: bytes,
  );

  String fingerprintLabel(int slot) =>
      fingerprintSlotLabel(fingerprintLabels, slot);

  String get initials => name
      .trim()
      .split(RegExp(r'\s+'))
      .take(2)
      .map((word) => word.characters.first.toUpperCase())
      .join();

  factory Employee.fromJson(Map<String, dynamic> json) => Employee(
    id: json['id'] as String,
    name: json['name'] as String,
    email: json['email'] as String,
    phone: json['phone'] as String,
    cnic: json['cnic'] as String,
    designation: json['designation'] as String,
    department: json['department'] as String,
    basis: PayBasis.values.byName(json['basis'] as String),
    rate: (json['rate'] as num).toDouble(),
    dailyHours: (json['dailyHours'] as num).toDouble(),
    shiftStart: json['shiftStart'] as int,
    startDate: DateTime.parse(json['startDate'] as String),
    fingerprints: List<String>.unmodifiable(
      (json['fingerprints'] as List?)?.whereType<String>() ??
          [if (json['fingerprint'] case final String legacy) legacy],
    ),
    fingerprintLabels: List<String>.unmodifiable(
      switch (json['fingerprintLabels']) {
        final List labels => labels.map(
          (label) => label is String ? label : '',
        ),
        _ => const <String>[],
      },
    ),
    photo: _readPhoto(json['photo']),
  );

  static Uint8List? _readPhoto(Object? value) {
    if (value is! String || value.isEmpty || value.length > 700000) {
      return null;
    }
    try {
      return base64Decode(value);
    } on FormatException {
      return null;
    }
  }

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'email': email,
    'phone': phone,
    'cnic': cnic,
    'designation': designation,
    'department': department,
    'basis': basis.name,
    'rate': rate,
    'dailyHours': dailyHours,
    'shiftStart': shiftStart,
    'startDate': startDate.toIso8601String(),
    if (fingerprints.isNotEmpty) 'fingerprints': fingerprints,
    if (fingerprintLabels.isNotEmpty) 'fingerprintLabels': fingerprintLabels,
    if (photo case final Uint8List bytes) 'photo': base64Encode(bytes),
  };
}

class Punch {
  const Punch(this.id, this.time, this.kind, this.source);
  final String id, source;
  final DateTime time;
  final PunchKind kind;
  String get key => jsonEncode([id, time.millisecondsSinceEpoch, kind.wire]);

  factory Punch.fromJson(Map<String, dynamic> json) => Punch(
    (json['deviceUserId'] as String).trim(),
    DateTime.parse(json['timestamp'] as String).toLocal(),
    PunchKind.parse(json['direction'] as String),
    json['source'] as String? ?? 'Gateway',
  );

  Map<String, String> toJson() => {
    'deviceUserId': id,
    'timestamp': time.toUtc().toIso8601String(),
    'direction': kind.wire,
    'source': source,
  };
}

class WorkDay {
  const WorkDay(
    this.status,
    this.firstIn,
    this.lastOut,
    this.minutes,
    this.openSince,
    this.unmatchedExits,
  );
  final DayStatus status;
  final DateTime? firstIn, lastOut, openSince;
  final int minutes, unmatchedExits;

  String get review => [
    if (openSince != null) 'Open check-in',
    if (unmatchedExits > 0)
      '$unmatchedExits unmatched checkout${unmatchedExits == 1 ? '' : 's'}',
  ].join(' · ');
}

class PayLine {
  const PayLine(
    this.employee,
    this.days,
    this.workedHours,
    this.gross, {
    this.paidLeaveDays = 0,
    this.checkout,
  });
  final Employee employee;
  final int days;
  final int paidLeaveDays;
  final double workedHours, gross;
  final SalaryCheckout? checkout;
}

DateTime payrollMonth(DateTime date) => DateTime(date.year, date.month);
DateTime payrollMonthEnd(DateTime date) =>
    DateTime(date.year, date.month + 1, 0);

class SalaryCheckout {
  const SalaryCheckout(
    this.employeeId,
    this.month,
    this.recordedAt,
    this.gross,
    this.days,
    this.workedHours,
    this.paidLeaveDays,
  );

  final String employeeId;
  final DateTime month, recordedAt;
  final double gross, workedHours;
  final int days, paidLeaveDays;

  factory SalaryCheckout.fromJson(Map<String, dynamic> json) => SalaryCheckout(
    json['employeeId'] as String,
    payrollMonth(DateTime.parse(json['month'] as String)),
    DateTime.parse(json['recordedAt'] as String).toLocal(),
    (json['gross'] as num).toDouble(),
    json['days'] as int,
    (json['workedHours'] as num).toDouble(),
    json['paidLeaveDays'] as int,
  );

  Map<String, Object> toJson() => {
    'employeeId': employeeId,
    'month': month.toIso8601String(),
    'recordedAt': recordedAt.toUtc().toIso8601String(),
    'gross': gross,
    'days': days,
    'workedHours': workedHours,
    'paidLeaveDays': paidLeaveDays,
  };
}

enum LeaveStatus {
  pending('Pending'),
  approved('Approved'),
  declined('Declined'),
  cancelled('Cancelled');

  const LeaveStatus(this.label);
  final String label;
}

class PaidLeave {
  const PaidLeave(
    this.id,
    this.employeeIds,
    this.dates,
    this.note,
    this.status,
  );

  final int id;
  final Set<String> employeeIds;
  final DateTimeRange dates;
  final String note;
  final LeaveStatus status;

  bool covers(String employeeId, DateTime day) =>
      status == LeaveStatus.approved &&
      employeeIds.contains(employeeId) &&
      !day.isBefore(dates.start) &&
      !day.isAfter(dates.end);

  factory PaidLeave.fromJson(Map<String, dynamic> json) => PaidLeave(
    json['id'] as int,
    Set.unmodifiable((json['employeeIds'] as List).cast<String>()),
    DateTimeRange(
      start: dayOf(DateTime.parse(json['start'] as String)),
      end: dayOf(DateTime.parse(json['end'] as String)),
    ),
    json['note'] as String,
    LeaveStatus.values.byName(json['status'] as String),
  );

  Map<String, Object> toJson() => {
    'id': id,
    'employeeIds': employeeIds.toList(),
    'start': dates.start.toIso8601String(),
    'end': dates.end.toIso8601String(),
    'note': note,
    'status': status.name,
  };
}

/// What a backup file holds, read before anything is replaced.
class BackupInfo {
  const BackupInfo({
    required this.data,
    required this.createdAt,
    required this.employees,
    required this.punches,
    required this.leave,
    required this.checkouts,
  });

  /// The workspace snapshot that a restore loads.
  final Map<String, dynamic> data;

  /// When the backup was made; null for a raw snapshot without metadata.
  final DateTime? createdAt;
  final int employees, punches, leave, checkouts;
}

class ImportResult {
  const ImportResult(this.added, this.duplicates, this.unknown);
  final int added, duplicates, unknown;
  @override
  String toString() =>
      '$added added · $duplicates duplicates · $unknown unlinked';
}

class Workforce extends ChangeNotifier {
  static const gatewaySource = 'Gateway';
  static const usbSource = 'DigitalPersona 4500';

  /// Data kept on this computer, as before the factory server existed.
  Workforce(SharedPreferences preferences)
    : this.withStorage(LocalWorkspaceStorage(preferences));

  /// Data kept in [storage], such as the factory server.
  Workforce.withStorage(WorkspaceStorage storage) : _storage = storage {
    _open(storage);
  }

  // Kept out of the constructor body: dart2js (web build) crashes on a
  // constructor that returns early from inside try/catch.
  void _open(WorkspaceStorage storage) {
    final stored = storage.initial;
    if (stored == null) return;
    try {
      _load(jsonDecode(stored) as Map<String, dynamic>);
    } catch (_) {
      // Server data is never replaced by an empty workspace: stop instead.
      if (storage.isRemote) {
        throw const FormatException(
          'The data on the server could not be read. Restore a backup on the factory PC.',
        );
      }
      // Start empty instead of crashing on every launch; the unreadable copy
      // is preserved by persistMigration before anything can overwrite it.
      _clear();
      _unreadableData = stored;
    }
  }

  void _clear() {
    employees.clear();
    punches.clear();
    _leave.clear();
    _salaryCheckouts.clear();
    _employeePunches.clear();
    _punchKeys.clear();
    _holidays.clear();
    weeklyOffDays = defaultWeeklyOffDays;
    graceMinutes = defaultGraceMinutes;
    autoBackup = true;
    lastBackupAt = null;
    _displayLock = null;
    gateway = '';
    lastSync = null;
    syncError = null;
    _needsMigration = false;
  }

  void _load(Map<String, dynamic> json) {
    final legacyDemo = json['isDemo'] == true;
    final demoIds = <String>{};
    employees.addAll(
      (json['employees'] as List)
          .map((entry) => Employee.fromJson(entry as Map<String, dynamic>))
          .where((employee) {
            if (!legacyDemo || !_wasDemoEmployee(employee)) return true;
            demoIds.add(employee.id);
            return false;
          }),
    );
    for (final entry in json['punches'] as List) {
      final punch = Punch.fromJson(entry as Map<String, dynamic>);
      if (punch.source == 'Demo terminal' ||
          punch.source == 'Demo reader' ||
          (punch.source == 'Manual' && demoIds.contains(punch.id))) {
        _needsMigration = true;
        continue;
      }
      _index(punch);
    }
    for (final entry in json['paidLeave'] as List? ?? const []) {
      _leave.add(PaidLeave.fromJson(entry as Map<String, dynamic>));
    }
    for (final entry in json['salaryCheckouts'] as List? ?? const []) {
      final checkout = SalaryCheckout.fromJson(entry as Map<String, dynamic>);
      _salaryCheckouts[(checkout.employeeId, checkout.month)] = checkout;
    }
    gateway = json['gateway'] as String? ?? '';
    lastSync = DateTime.tryParse(json['lastSync'] as String? ?? '')?.toLocal();
    if (json['displayLock'] case {
      'salt': final String salt,
      'hash': final String hash,
    }) {
      _displayLock = (salt: salt, hash: hash);
    }
    if (json['settings'] case final Map<String, dynamic> settings) {
      final off = (settings['weeklyOffDays'] as List?)
          ?.whereType<int>()
          .where((day) => day >= DateTime.monday && day <= DateTime.sunday)
          .toSet();
      if (off != null && off.length < 7) weeklyOffDays = Set.unmodifiable(off);
      if (settings['graceMinutes'] case final int grace
          when grace >= 0 && grace <= 240) {
        graceMinutes = grace;
      }
      if (settings['autoBackup'] case final bool enabled) autoBackup = enabled;
      lastBackupAt = DateTime.tryParse(
        settings['lastBackupAt'] as String? ?? '',
      )?.toLocal();
      for (final entry in settings['holidays'] as List? ?? const []) {
        if (entry case {'date': final String date, 'name': final String name}) {
          final day = DateTime.tryParse(date);
          if (day != null) _holidays[dayOf(day)] = name;
        }
      }
    }
    _needsMigration |= legacyDemo;
  }

  // ---------------------------------------------------------------------------
  // Workspace settings

  static const defaultWeeklyOffDays = {DateTime.saturday, DateTime.sunday};
  static const defaultGraceMinutes = 10;

  /// Weekdays (DateTime.monday..DateTime.sunday) nobody is expected at work.
  Set<int> weeklyOffDays = defaultWeeklyOffDays;

  /// Minutes after the shift start before a check-in counts as late.
  int graceMinutes = defaultGraceMinutes;

  /// Whether the app keeps a daily copy in the local backup folder.
  bool autoBackup = true;
  DateTime? lastBackupAt;
  final Map<DateTime, String> _holidays = {};

  /// Company holidays, earliest first.
  List<(DateTime, String)> get holidays =>
      [for (final entry in _holidays.entries) (entry.key, entry.value)]
        ..sort((a, b) => a.$1.compareTo(b.$1));

  Future<void> setAttendanceRules({Set<int>? weeklyOff, int? grace}) {
    if (weeklyOff != null) {
      if (weeklyOff.length >= 7) {
        throw const FormatException('Keep at least one working day.');
      }
      weeklyOffDays = Set.unmodifiable(weeklyOff);
    }
    if (grace != null) graceMinutes = grace.clamp(0, 240);
    return _save();
  }

  Future<void> addHoliday(DateTime day, String name) {
    final label = name.trim();
    if (label.isEmpty) throw const FormatException('Name the holiday.');
    _holidays[dayOf(day)] = label;
    return _save();
  }

  Future<void> removeHoliday(DateTime day) {
    _holidays.remove(dayOf(day));
    return _save();
  }

  Future<void> setAutoBackup(bool enabled) {
    autoBackup = enabled;
    return _save();
  }

  Future<void> markBackedUp([DateTime? at]) {
    lastBackupAt = at ?? DateTime.now();
    return _save();
  }

  // ---------------------------------------------------------------------------
  // Backup and restore

  static const backupFormat = 'ms-laboratories-backup';
  static const backupVersion = 1;

  /// The workspace exactly as it is saved, for copying to the server.
  String snapshotJson() => jsonEncode(_snapshot());

  /// A complete, restorable copy of the workspace as JSON text.
  String exportBackup({DateTime? at}) =>
      const JsonEncoder.withIndent(' ').convert({
        'format': backupFormat,
        'version': backupVersion,
        'createdAt': (at ?? DateTime.now()).toUtc().toIso8601String(),
        'summary': {
          'employees': employees.length,
          'punches': punches.length,
          'paidLeave': _leave.length,
          'salaryCheckouts': _salaryCheckouts.length,
        },
        'data': _snapshot(),
      });

  /// Reads and fully validates a backup without changing the workspace.
  static BackupInfo inspectBackup(String text) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text.replaceFirst('﻿', ''));
    } on FormatException {
      throw const FormatException('This file is not a workspace backup.');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('This file is not a workspace backup.');
    }
    final Map<String, dynamic> data;
    DateTime? createdAt;
    if (decoded['format'] == backupFormat) {
      if ((decoded['version'] as num? ?? 0) > backupVersion) {
        throw const FormatException(
          'This backup was made by a newer version of the app.',
        );
      }
      if (decoded['data'] is! Map<String, dynamic>) {
        throw const FormatException('The backup file is incomplete.');
      }
      data = decoded['data'] as Map<String, dynamic>;
      createdAt = DateTime.tryParse(
        decoded['createdAt'] as String? ?? '',
      )?.toLocal();
    } else if (decoded['employees'] is List && decoded['punches'] is List) {
      data = decoded; // A raw workspace snapshot.
    } else {
      throw const FormatException('This file is not a workspace backup.');
    }
    // Load into a scratch copy so a damaged backup is rejected up front.
    final probe = Workforce._detached();
    try {
      probe._load(data);
    } catch (_) {
      throw const FormatException(
        'The backup file is damaged and cannot be restored.',
      );
    }
    return BackupInfo(
      data: data,
      createdAt: createdAt,
      employees: probe.employees.length,
      punches: probe.punches.length,
      leave: probe._leave.length,
      checkouts: probe._salaryCheckouts.length,
    );
  }

  Workforce._detached() : _storage = null;

  /// Replaces the whole workspace with [backup].
  Future<void> restoreBackup(BackupInfo backup) => _queueWrite(() async {
    final previous = _snapshot();
    _clear();
    try {
      _load(backup.data);
      await _writeSnapshot();
    } catch (_) {
      _clear();
      _load(previous);
      notifyListeners();
      rethrow;
    }
    notifyListeners();
  });

  /// Erases every employee, punch, leave and payroll record and setting.
  Future<void> resetWorkspace() => _queueWrite(() async {
    final previous = _snapshot();
    _clear();
    try {
      await _writeSnapshot();
    } catch (_) {
      _load(previous);
      notifyListeners();
      rethrow;
    }
    notifyListeners();
  });

  /// Size of the saved workspace in bytes.
  int get storageBytes => _storage?.bytes ?? 0;

  /// True when the data lives on the factory server.
  bool get isRemote => _storage?.isRemote ?? false;

  /// Where data is kept, for the About panel.
  String get storageLocation => _storage?.location ?? 'this computer';

  /// Whether this computer should poll the punch gateway.
  bool get pollsGateway => _storage?.pollsGateway ?? true;

  /// The latest problem reaching the server, or null while connected.
  ValueListenable<String?> get connectionProblem =>
      _storage?.problem ?? ValueNotifier(null);

  bool _refreshing = false;

  /// Loads changes other computers saved on the server. Safe to call often:
  /// it only asks for the revision number until something changed.
  Future<void> refreshFromServer() async {
    final storage = _storage;
    if (storage == null || !storage.isRemote || _refreshing) return;
    _refreshing = true;
    try {
      final change = await storage.fetchChanges();
      if (change == null) return;
      // Applied in the write queue, so it never lands in the middle of a save.
      await _queueWrite(() async {
        final text = storage.adopt(change);
        if (text != null) _replaceWith(text);
      });
    } catch (_) {
      // Shown through connectionProblem; the next poll tries again.
    } finally {
      _refreshing = false;
    }
  }

  void _replaceWith(String text) {
    final decoded = jsonDecode(text);
    _clear();
    if (decoded is Map<String, dynamic>) _load(decoded);
    notifyListeners();
  }

  static bool _wasDemoEmployee(Employee employee) {
    final id = int.tryParse(employee.id);
    if (id != null && id >= 1001 && id <= 1036) {
      return employee.cnic == '00000-000${id - 1}-0' ||
          (employee.email.endsWith('@example.com') &&
              employee.phone == '0300000${id - 1}');
    }
    return employee.id.startsWith('DEMO-') &&
        (employee.cnic.startsWith('00000-') ||
            employee.email.endsWith('@example.com'));
  }

  Future<void> persistMigration() async {
    if (_unreadableData case final String data) {
      await _storage!.keepUnreadable(data);
      _unreadableData = null;
      storageWasUnreadable = true;
    }
    if (!_needsMigration) return;
    await _save();
    _needsMigration = false;
  }

  String? _unreadableData;

  /// True when saved data could not be read at launch and a backup was kept.
  bool storageWasUnreadable = false;
  final WorkspaceStorage? _storage;
  final List<Employee> employees = [];
  final List<Punch> punches = [];
  final List<PaidLeave> _leave = [];
  final Map<(String, DateTime), SalaryCheckout> _salaryCheckouts = {};
  Iterable<PaidLeave> get leaveRecords => _leave.reversed;
  final Map<String, List<Punch>> _employeePunches = {};
  final Set<String> _punchKeys = {};
  String gateway = '';
  DateTime? lastSync;
  bool _needsMigration = false;
  bool syncing = false;
  String? syncError;
  Future<void> _pendingWrite = Future.value();

  List<String> get departments =>
      employees.map((employee) => employee.department).toSet().toList()..sort();

  Iterable<Punch> get _unlinkedPunches {
    final ids = employees.map((employee) => employee.id).toSet();
    return punches.where((punch) => !ids.contains(punch.id));
  }

  int get unlinkedCount => _unlinkedPunches.length;

  /// Device user IDs with punches but no registered employee, newest first.
  List<String> get unlinkedIds {
    final latest = <String, DateTime>{};
    for (final punch in _unlinkedPunches) {
      final seen = latest[punch.id];
      if (seen == null || punch.time.isAfter(seen)) {
        latest[punch.id] = punch.time;
      }
    }
    return latest.keys.toList()
      ..sort((a, b) => latest[b]!.compareTo(latest[a]!));
  }

  /// The [count] most recent punches, optionally only those matching [where].
  List<Punch> latestPunches(int count, {bool Function(Punch)? where}) {
    final matching = where == null
        ? punches.toList()
        : punches.where(where).toList();
    matching.sort((a, b) => b.time.compareTo(a.time));
    return matching.take(count).toList();
  }

  Employee? employeeFor(String id) =>
      employees.where((employee) => employee.id == id).firstOrNull;

  static int _comparePunches(Punch a, Punch b) {
    final byTime = a.time.compareTo(b.time);
    return byTime == 0 ? a.kind.index.compareTo(b.kind.index) : byTime;
  }

  /// Index of the first punch in time-sorted [history] at or after [time].
  static int _firstAtOrAfter(List<Punch> history, DateTime time) {
    var low = 0;
    var high = history.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (history[middle].time.isBefore(time)) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  Iterable<Punch> punchesFor(String employeeId, DateTime start, DateTime end) {
    final history = _employeePunches[employeeId] ?? const <Punch>[];
    return history
        .skip(_firstAtOrAfter(history, start))
        .takeWhile((punch) => punch.time.isBefore(end));
  }

  /// Why [day] is not a workday for [employee] (such as "Weekly off" or a
  /// holiday name), or null when the employee is expected at work.
  ///
  /// Every attendance, absence and payroll rule goes through this, so
  /// weekly offs and holidays only need to be defined here.
  String? dayOffReason(Employee employee, DateTime day) =>
      defaultDayOffReason(day);

  /// The company-wide off-day rule, used where no single employee applies.
  String? defaultDayOffReason(DateTime day) =>
      _holidays[dayOf(day)] ??
      (weeklyOffDays.contains(day.weekday) ? 'Weekly off' : null);

  /// Why [day] is off for every one of [people], or null when anyone is
  /// expected at work. With nobody given, the company rule applies.
  String? sharedDayOffReason(Iterable<Employee> people, DateTime day) {
    if (people.isEmpty) return defaultDayOffReason(day);
    String? reason;
    for (final employee in people) {
      final off = dayOffReason(employee, day);
      if (off == null) return null;
      reason ??= off;
    }
    return reason;
  }

  bool scheduled(Employee employee, DateTime day) =>
      !dayOf(day).isBefore(dayOf(employee.startDate)) &&
      dayOffReason(employee, day) == null;

  bool hasPaidLeave(Employee employee, DateTime day) {
    final date = dayOf(day);
    return scheduled(employee, date) &&
        _leave.any((leave) => leave.covers(employee.id, date));
  }

  Future<void> addPaidLeave({
    required Set<String> employeeIds,
    required DateTimeRange dates,
    required String note,
    required bool approved,
  }) => _queueWrite(() async {
    final range = DateTimeRange(
      start: dayOf(dates.start),
      end: dayOf(dates.end),
    );
    final eligibleIds = <String>{};
    for (final employee in employees.where(
      (person) => employeeIds.contains(person.id),
    )) {
      final start = dayOf(employee.startDate);
      var first = range.start.isBefore(start) ? start : range.start;
      while (!first.isAfter(range.end) &&
          dayOffReason(employee, first) != null) {
        first = shiftDay(first, 1);
      }
      if (!first.isAfter(range.end)) eligibleIds.add(employee.id);
    }
    if (eligibleIds.isEmpty) {
      throw const FormatException(
        'Choose dates that include a scheduled workday.',
      );
    }
    final status = approved ? LeaveStatus.approved : LeaveStatus.pending;
    if (_leave.any(
      (leave) =>
          leave.status == status &&
          leave.dates == range &&
          setEquals(leave.employeeIds, eligibleIds),
    )) {
      throw const FormatException(
        'This leave is already recorded for these dates.',
      );
    }
    final record = PaidLeave(
      (_leave.lastOrNull?.id ?? 0) + 1,
      Set.unmodifiable(eligibleIds),
      range,
      note.trim(),
      status,
    );
    _leave.add(record);
    try {
      await _writeSnapshot();
    } catch (_) {
      _leave.removeLast();
      rethrow;
    }
    notifyListeners();
  });

  Future<void> updateLeaveStatus(int id, LeaveStatus status) =>
      _queueWrite(() async {
        final index = _leave.indexWhere((leave) => leave.id == id);
        if (index < 0) return;
        final previous = _leave[index];
        final allowed = switch (previous.status) {
          LeaveStatus.pending =>
            status == LeaveStatus.approved || status == LeaveStatus.declined,
          LeaveStatus.approved => status == LeaveStatus.cancelled,
          _ => false,
        };
        if (!allowed) return;
        _leave[index] = PaidLeave(
          id,
          previous.employeeIds,
          previous.dates,
          previous.note,
          status,
        );
        try {
          await _writeSnapshot();
        } catch (_) {
          _leave[index] = previous;
          rethrow;
        }
        notifyListeners();
      });

  DateTime? openCheckIn(String id, DateTime through) =>
      clockStatus(id, through).openSince;

  ({DateTime? openSince, DateTime? lastOut}) clockStatus(
    String id,
    DateTime through,
  ) {
    DateTime? openSince, lastOut;
    for (final punch in _employeePunches[id] ?? const <Punch>[]) {
      if (punch.time.isAfter(through)) break;
      if (punch.kind == PunchKind.entry) {
        openSince ??= punch.time;
      } else if (openSince != null) {
        lastOut = punch.time;
        openSince = null;
      }
    }
    return (openSince: openSince, lastOut: lastOut);
  }

  WorkDay workDay(Employee employee, DateTime day) {
    final start = dayOf(day);
    final end = shiftDay(start, 1);
    final history = _employeePunches[employee.id] ?? const <Punch>[];
    final first = _firstAtOrAfter(history, start);
    // An entry opens a session and any exit closes it, so a session is open at
    // the start of the day only when the run of punches just before it are
    // entries; the earliest of that run is when the session began.
    var runStart = first;
    while (runStart > 0 && history[runStart - 1].kind == PunchKind.entry) {
      runStart--;
    }
    DateTime? firstIn, lastOut;
    DateTime? sessionStart = runStart < first ? history[runStart].time : null;
    var worked = Duration.zero;
    int unmatchedExits = 0;
    for (final punch in history.skip(first)) {
      final inDay = !punch.time.isBefore(start) && punch.time.isBefore(end);
      if (!punch.time.isBefore(end)) {
        if (sessionStart == null) break;
        if (punch.kind == PunchKind.entry) continue;
        final startInDay = sessionStart.isBefore(start) ? start : sessionStart;
        worked += end.difference(startInDay);
        // A later checkout completes the session retroactively.
        sessionStart = null;
        break;
      }
      if (punch.kind == PunchKind.entry) {
        if (inDay) firstIn ??= punch.time;
        sessionStart ??= punch.time;
      } else if (sessionStart != null) {
        if (inDay) {
          lastOut = punch.time;
          final startInDay = sessionStart.isBefore(start)
              ? start
              : sessionStart;
          worked += punch.time.difference(startInDay);
        }
        sessionStart = null;
      } else if (inDay) {
        unmatchedExits++;
      }
    }
    final openSince = sessionStart;
    final expected = start.add(
      Duration(minutes: employee.shiftStart + graceMinutes),
    );
    final isScheduled = scheduled(employee, start);
    final status = hasPaidLeave(employee, start)
        ? DayStatus.paidLeave
        : switch (firstIn) {
            final DateTime time when isScheduled && time.isAfter(expected) =>
              DayStatus.late,
            final DateTime _ => DayStatus.present,
            null when openSince != null || lastOut != null => DayStatus.present,
            null when !isScheduled => DayStatus.off,
            null when !DateTime.now().isAfter(expected) => DayStatus.pending,
            null => DayStatus.absent,
          };
    return WorkDay(
      status,
      firstIn,
      lastOut,
      worked.inMinutes,
      openSince,
      unmatchedExits,
    );
  }

  PayLine payroll(Employee employee, DateTime month, {DateTime? through}) {
    final first = payrollMonth(month);
    final end = DateTime(month.year, month.month + 1);
    final cutoff = dayOf(through ?? DateTime.now());
    final checkout = salaryCheckoutFor(employee.id, first);
    if (checkout != null && !cutoff.isBefore(payrollMonthEnd(first))) {
      return PayLine(
        employee,
        checkout.days,
        checkout.workedHours,
        checkout.gross,
        paidLeaveDays: checkout.paidLeaveDays,
        checkout: checkout,
      );
    }
    int days = 0;
    int scheduledDays = 0;
    int paidLeaveDays = 0;
    double worked = 0;
    double paidHours = 0;
    double dayCredits = 0;
    for (var date = first; date.isBefore(end); date = shiftDay(date, 1)) {
      final weekday = dayOffReason(employee, date) == null;
      if (weekday) scheduledDays++;
      if (date.isAfter(cutoff) || date.isBefore(dayOf(employee.startDate))) {
        continue;
      }
      final record = workDay(employee, date);
      final dayHours = record.minutes / 60;
      final isPaidLeave = record.status == DayStatus.paidLeave;
      if (dayHours > 0) days++;
      if (isPaidLeave) paidLeaveDays++;
      worked += dayHours;
      final creditedHours = isPaidLeave
          ? math.max(dayHours, employee.dailyHours)
          : dayHours;
      paidHours += creditedHours;
      if (weekday || employee.basis == PayBasis.daily) {
        dayCredits += math.min(creditedHours / employee.dailyHours, 1);
      }
    }
    final gross = switch (employee.basis) {
      PayBasis.hourly => employee.rate * paidHours,
      PayBasis.daily => employee.rate * dayCredits,
      PayBasis.monthly =>
        scheduledDays == 0 ? 0.0 : employee.rate * dayCredits / scheduledDays,
    };
    return PayLine(
      employee,
      days,
      worked,
      (gross * 100).round() / 100,
      paidLeaveDays: paidLeaveDays,
    );
  }

  SalaryCheckout? salaryCheckoutFor(String employeeId, DateTime month) =>
      _salaryCheckouts[(employeeId, payrollMonth(month))];

  DateTime payrollHistoryStart(Employee employee) {
    var first = payrollMonth(employee.startDate);
    final firstPunch = _employeePunches[employee.id]?.firstOrNull;
    if (firstPunch != null && firstPunch.time.isBefore(first)) {
      first = payrollMonth(firstPunch.time);
    }
    for (final checkout in _salaryCheckouts.values) {
      if (checkout.employeeId == employee.id &&
          checkout.month.isBefore(first)) {
        first = checkout.month;
      }
    }
    return first;
  }

  Future<SalaryCheckout> recordSalaryCheckout(
    String employeeId,
    DateTime month, {
    required double reviewedGross,
    DateTime? at,
  }) => _queueWrite(() async {
    final now = at ?? DateTime.now();
    final period = payrollMonth(month);
    final key = (employeeId, period);
    if (_salaryCheckouts.containsKey(key)) {
      throw const FormatException(
        'Salary is already recorded as paid for this month.',
      );
    }
    if (now.isBefore(payrollMonthEnd(period))) {
      throw const FormatException(
        'Salary checkout opens on the last day of the month.',
      );
    }
    final employee = employeeFor(employeeId);
    if (employee == null) {
      throw const FormatException('Employee profile unavailable.');
    }
    final pay = payroll(employee, period, through: now);
    if (pay.gross <= 0 || pay.gross != reviewedGross) {
      throw const FormatException(
        'The payroll amount changed. Review it again before recording payment.',
      );
    }
    final checkout = SalaryCheckout(
      employeeId,
      period,
      now,
      pay.gross,
      pay.days,
      pay.workedHours,
      pay.paidLeaveDays,
    );
    _salaryCheckouts[key] = checkout;
    try {
      await _writeSnapshot();
    } catch (_) {
      _salaryCheckouts.remove(key);
      rethrow;
    }
    notifyListeners();
    return checkout;
  });

  Future<void> saveEmployee(Employee employee) {
    final index = employees.indexWhere(
      (existing) => existing.id == employee.id,
    );
    if (index == -1) {
      employees.add(employee);
    } else {
      employees[index] = employee;
    }
    return _save();
  }

  Future<void> saveEmployeePhoto(String id, Uint8List photo) =>
      _queueWrite(() async {
        final index = employees.indexWhere((employee) => employee.id == id);
        if (index < 0) {
          throw const FormatException('Employee profile unavailable.');
        }
        final previous = employees[index];
        final updated = previous.withPhoto(photo);
        employees[index] = updated;
        try {
          await _writeSnapshot();
        } catch (_) {
          if (identical(employees[index], updated)) employees[index] = previous;
          rethrow;
        }
        notifyListeners();
      });

  ({String salt, String hash})? _displayLock;

  /// Whether leaving the attendance display requires a PIN.
  bool get hasDisplayPin => _displayLock != null;

  static String _hashPin(String pin, String salt) {
    final saltBytes = utf8.encode(salt);
    var digest = sha256.convert(utf8.encode('$salt:$pin')).bytes;
    for (var round = 0; round < 20000; round++) {
      digest = sha256.convert([...digest, ...saltBytes]).bytes;
    }
    return base64Encode(digest);
  }

  /// Returns true when [pin] unlocks the display, or when no PIN is set.
  bool checkDisplayPin(String pin) {
    final lock = _displayLock;
    if (lock == null) return true;
    final expected = lock.hash;
    final actual = _hashPin(pin, lock.salt);
    if (expected.length != actual.length) return false;
    var difference = 0;
    for (var i = 0; i < expected.length; i++) {
      difference |= expected.codeUnitAt(i) ^ actual.codeUnitAt(i);
    }
    return difference == 0;
  }

  /// Sets the display exit PIN, or removes it when [pin] is null.
  Future<void> setDisplayPin(String? pin) => _queueWrite(() async {
    final previous = _displayLock;
    if (pin == null) {
      _displayLock = null;
    } else {
      final random = math.Random.secure();
      final salt = base64Encode(
        List<int>.generate(16, (_) => random.nextInt(256)),
      );
      _displayLock = (salt: salt, hash: _hashPin(pin, salt));
    }
    try {
      await _writeSnapshot();
    } catch (_) {
      _displayLock = previous;
      rethrow;
    }
    notifyListeners();
  });

  Future<void> setGateway(String value) {
    if (gateway == value) return Future.value();
    gateway = value;
    lastSync = null;
    syncError = null;
    return _save();
  }

  Future<ImportResult> importCsv(String csv) async {
    final lines = const CsvToListConverter(
      shouldParseNumbers: false,
      eol: '\n',
    ).convert(csv.replaceFirst('\ufeff', '').replaceAll('\r\n', '\n'));
    if (lines.isEmpty ||
        lines.first.map((cell) => cell.toString().trim()).join(',') !=
            'deviceUserId,timestamp,direction') {
      throw const FormatException(
        'Expected CSV headers deviceUserId,timestamp,direction.',
      );
    }
    final imported = <Punch>[];
    for (var index = 1; index < lines.length; index++) {
      final line = lines[index];
      if (line.every((cell) => cell.toString().trim().isEmpty)) continue;
      try {
        if (line.length != 3 || line.first.toString().trim().isEmpty) {
          throw const FormatException('Invalid or missing fields.');
        }
        imported.add(
          Punch(
            line[0].toString().trim(),
            DateTime.parse(line[1].toString().trim()).toLocal(),
            PunchKind.parse(line[2].toString()),
            'CSV import',
          ),
        );
      } on FormatException catch (error) {
        throw FormatException('CSV row ${index + 1}: ${error.message}');
      }
    }
    final result = _merge(imported);
    await _save();
    return result;
  }

  @visibleForTesting
  Future<void> recordPunch(Punch punch) async {
    _merge([punch]);
    await _save();
  }

  Map<String, List<String>> get fingerprintTemplates => {
    for (final employee in employees)
      if (employee.fingerprints.isNotEmpty) employee.id: employee.fingerprints,
  };

  String nextDeviceId(String prefix) {
    final used = {
      ...employees.map((employee) => employee.id),
      ...punches.map((punch) => punch.id),
    };
    var sequence = 1;
    String id() => '$prefix-${sequence.toString().padLeft(4, '0')}';
    while (used.contains(id())) {
      sequence++;
    }
    return id();
  }

  static const repeatScanDelay = Duration(seconds: 5);

  Future<Punch?> recordMachineTap(
    String userId, {
    PunchKind? direction,
    DateTime? at,
  }) async {
    final id = userId.trim();
    if (id.isEmpty ||
        id.length > 64 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(id)) {
      throw const FormatException(
        'Expected a device user ID of 1–64 characters.',
      );
    }
    final now = at ?? DateTime.now();
    return _queueWrite(() => _commitMachineTap(id, now, direction));
  }

  Future<Punch?> _commitMachineTap(
    String id,
    DateTime now,
    PunchKind? direction,
  ) async {
    final recent = _employeePunches[id]?.reversed
        .where((punch) => !punch.time.isAfter(now) && punch.source == usbSource)
        .firstOrNull;
    if (recent != null && now.difference(recent.time) < repeatScanDelay) {
      return null;
    }
    final kind =
        direction ??
        (openCheckIn(id, now) == null ? PunchKind.entry : PunchKind.exit);
    final punch = Punch(id, now, kind, usbSource);
    if (!_index(punch)) return null;
    try {
      await _writeSnapshot();
    } catch (_) {
      punches.remove(punch);
      _employeePunches[id]?.remove(punch);
      _punchKeys.remove(punch.key);
      rethrow;
    } finally {
      notifyListeners();
    }
    return punch;
  }

  Iterable<Punch> freshMachineScans(DateTime since, int afterCount) {
    // Terminal timestamps often have only second precision.
    final cutoff = DateTime.fromMillisecondsSinceEpoch(
      since.millisecondsSinceEpoch ~/ 1000 * 1000,
    );
    return punches
        .skip(afterCount)
        .where(
          (punch) =>
              !punch.time.isBefore(cutoff) &&
              (punch.source == gatewaySource || punch.source == usbSource),
        );
  }

  /// Pulls punches from the gateway. A [background] poll only notifies
  /// listeners when something visible changed, so polling every few seconds
  /// does not rebuild the whole workspace each time.
  Future<ImportResult?> sync({bool background = false}) async {
    if (syncing || gateway.isEmpty) return null;
    final endpoint = gateway;
    final previousError = syncError;
    syncing = true;
    if (!background) {
      syncError = null;
      notifyListeners();
    }
    try {
      final response = await http
          .get(Uri.parse(endpoint), headers: {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) {
        throw FormatException('Gateway returned HTTP ${response.statusCode}.');
      }
      final body = jsonDecode(response.body);
      if (body is! List) {
        throw const FormatException('The gateway must return a JSON array.');
      }
      final incoming = body.map((entry) {
        if (entry is! Map<String, dynamic> ||
            entry['deviceUserId'] is! String ||
            (entry['deviceUserId'] as String).trim().isEmpty ||
            entry['timestamp'] is! String ||
            entry['direction'] is! String) {
          throw const FormatException('The gateway returned an invalid punch.');
        }
        return Punch.fromJson({...entry, 'source': gatewaySource});
      }).toList();
      if (endpoint != gateway) return null;
      final result = _merge(incoming);
      final firstSync = lastSync == null;
      lastSync = DateTime.now();
      syncError = null;
      if (result.added > 0 || firstSync) await _save();
      return result;
    } catch (error) {
      if (endpoint == gateway) {
        syncError = error is FormatException
            ? error.message
            : 'Gateway unreachable. Check the URL and network connection.';
      }
      return null;
    } finally {
      syncing = false;
      if (!background || syncError != previousError) notifyListeners();
    }
  }

  bool _index(Punch punch) {
    if (!_punchKeys.add(punch.key)) return false;
    punches.add(punch);
    final history = _employeePunches.putIfAbsent(punch.id, () => []);
    // Punches mostly arrive in order, so insert in place instead of re-sorting.
    var index = history.length;
    while (index > 0 && _comparePunches(history[index - 1], punch) > 0) {
      index--;
    }
    history.insert(index, punch);
    return true;
  }

  ImportResult _merge(List<Punch> incoming) {
    final ids = employees.map((employee) => employee.id).toSet();
    var added = 0;
    var unknown = 0;
    for (final punch in incoming) {
      if (_index(punch)) {
        added++;
        if (!ids.contains(punch.id)) unknown++;
      }
    }
    return ImportResult(added, incoming.length - added, unknown);
  }

  Map<String, Object?> _snapshot() => {
    'employees': employees.map((employee) => employee.toJson()).toList(),
    'punches': punches.map((punch) => punch.toJson()).toList(),
    'paidLeave': _leave.map((leave) => leave.toJson()).toList(),
    'salaryCheckouts': _salaryCheckouts.values
        .map((checkout) => checkout.toJson())
        .toList(),
    'gateway': gateway,
    'lastSync': lastSync?.toUtc().toIso8601String(),
    if (_displayLock case final lock?)
      'displayLock': {'salt': lock.salt, 'hash': lock.hash},
    'settings': {
      'weeklyOffDays': weeklyOffDays.toList()..sort(),
      'graceMinutes': graceMinutes,
      'autoBackup': autoBackup,
      'lastBackupAt': lastBackupAt?.toUtc().toIso8601String(),
      'holidays': [
        for (final (date, name) in holidays)
          {'date': date.toIso8601String(), 'name': name},
      ],
    },
  };

  Future<void> _writeSnapshot() async {
    final String? merged;
    try {
      merged = await _storage!.write(jsonEncode(_snapshot()));
    } on ServerException catch (error) {
      // Load the latest data once this operation has finished (and undone
      // its change), so the screen shows what the server really holds.
      if (error.problem == ServerProblem.conflict) {
        unawaited(Future(refreshFromServer));
      }
      rethrow;
    }
    // Another computer saved meanwhile; show the combined result.
    if (merged != null) _replaceWith(merged);
  }

  Future<T> _queueWrite<T>(Future<T> Function() write) {
    final result = _pendingWrite.then((_) => write());
    _pendingWrite = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  Future<void> _save() {
    final write = _queueWrite(_writeSnapshot);
    notifyListeners();
    return write;
  }
}
