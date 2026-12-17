part of 'screens.dart';

/// Palette and type for the light, card-based attendance display.
abstract final class _Kiosk {
  static const background = Color(0xffeceff3);
  static const ink = Color(0xff111827);
  static const muted = Color(0xff6b7280);
  static const faint = Color(0xffa3aab5);
  static const line = Color(0xffeef0f3);
  static const chip = Color(0xfff2f4f7);
  static const brand = Color(0xff046344);
  static const brandLight = Color(0xff35a77a);

  static const green = Color(0xff3cc98b);
  static const greenSoft = Color(0xffdcf5e9);
  static const greenInk = Color(0xff08744a);
  static const yellow = Color(0xfff8d35a);
  static const yellowSoft = Color(0xfffdf1cf);
  static const yellowInk = Color(0xff6b4d00);
  static const blue = Color(0xff5b8def);
  static const blueSoft = Color(0xffe3ecfd);
  static const blueInk = Color(0xff2c5dc2);
  static const red = Color(0xffef7466);
  static const purple = Color(0xff8b7cf6);

  static const shadow = [
    BoxShadow(color: Color(0x0d111827), blurRadius: 30, offset: Offset(0, 10)),
  ];

  static final title = type(21, weight: FontWeight.w600, tracking: -.3);
  static final subtitle = type(14, color: muted);
}

/// Open check-ins older than this are treated as a forgotten check-out rather
/// than someone still on site.
const _staleSession = Duration(hours: 16);

/// Opens the full-screen attendance display on top of the workspace.
Future<void> openAttendanceDisplay(BuildContext context, Workforce store) =>
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 260),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (_, _, _) => AttendanceDisplay(store: store),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );

/// A kiosk screen for the attendance station: employees scan a finger to
/// clock in or out, and the screen shows today's attendance at a glance.
class AttendanceDisplay extends StatefulWidget {
  const AttendanceDisplay({super.key, required this.store, this.station});

  final Workforce store;

  /// Replaces the live fingerprint station, for tests.
  final Widget? station;

  @override
  State<AttendanceDisplay> createState() => _AttendanceDisplayState();
}

enum _HistoryFilter {
  all('Today'),
  onSite('On site'),
  late('Late'),
  absent('Absent'),
  missing('Missing check-out');

  const _HistoryFilter(this.label);
  final String label;
}

class _AttendanceDisplayState extends State<AttendanceDisplay> {
  late final Timer refresh;
  _HistoryFilter filter = _HistoryFilter.all;
  Workforce get store => widget.store;

  @override
  void initState() {
    super.initState();
    setKioskFullscreen(true);
    // Statuses such as "Shift pending" turn into "Absent" as time passes.
    refresh = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    refresh.cancel();
    setKioskFullscreen(false);
    super.dispose();
  }

  /// Wrong PIN entries since the last success, and when entry unlocks again.
  int _failedPins = 0;
  DateTime? _pinLockedUntil;
  bool _prompting = false;

  Future<void> _exit() async {
    if (_prompting) return;
    if (store.hasDisplayPin) {
      if (!await _verifyPin(
        title: 'Enter PIN to exit',
        subtitle: 'The attendance display is locked.',
      )) {
        return;
      }
    }
    if (!mounted) return;
    final navigator = Navigator.of(context);
    if (navigator.canPop()) navigator.pop();
  }

  /// Asks for the current exit PIN; locks entry for a while after repeated
  /// wrong attempts.
  Future<bool> _verifyPin({
    required String title,
    required String subtitle,
  }) async {
    final pin = await _askPin(
      title: title,
      subtitle: subtitle,
      check: (pin) {
        final now = DateTime.now();
        if (_pinLockedUntil case final until? when until.isAfter(now)) {
          final seconds = until.difference(now).inSeconds + 1;
          return 'Too many attempts. Try again in ${seconds}s.';
        }
        if (store.checkDisplayPin(pin)) {
          _failedPins = 0;
          _pinLockedUntil = null;
          return null;
        }
        if (++_failedPins >= 5) {
          _failedPins = 0;
          _pinLockedUntil = now.add(const Duration(seconds: 30));
          return 'Too many attempts. Try again in 30s.';
        }
        return 'Incorrect PIN.';
      },
    );
    return pin != null;
  }

  Future<String?> _askPin({
    required String title,
    required String subtitle,
    required String? Function(String pin) check,
  }) async {
    _prompting = true;
    try {
      return await showDialog<String>(
        context: context,
        barrierColor: const Color(0x8c111827),
        builder: (_) =>
            _PinDialog(title: title, subtitle: subtitle, check: check),
      );
    } finally {
      _prompting = false;
    }
  }

  /// Sets, changes or removes the PIN that is required to leave the display.
  Future<void> _manageLock() async {
    if (_prompting) return;
    if (store.hasDisplayPin) {
      if (!await _verifyPin(
        title: 'Enter current PIN',
        subtitle: 'Confirm it is you before changing the lock.',
      )) {
        return;
      }
      if (!mounted) return;
      final choice = await showDialog<bool>(
        context: context,
        barrierColor: const Color(0x8c111827),
        builder: (context) => _LockOptionsDialog(),
      );
      if (choice == null || !mounted) return;
      if (!choice) {
        await _saveLock(
          null,
          'Exit PIN removed. The display can be closed freely.',
        );
        return;
      }
    }
    final pin = await _askPin(
      title: store.hasDisplayPin ? 'Choose a new PIN' : 'Set an exit PIN',
      subtitle: 'Use 4 to 8 digits. It is needed to leave this screen.',
      check: (_) => null,
    );
    if (pin == null || !mounted) return;
    final confirmed = await _askPin(
      title: 'Confirm the PIN',
      subtitle: 'Enter the same PIN again.',
      check: (again) => again == pin ? null : 'PINs do not match.',
    );
    if (confirmed == null || !mounted) return;
    await _saveLock(
      pin,
      'Exit PIN set. It is now needed to leave the display.',
    );
  }

  Future<void> _saveLock(String? pin, String message) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await store.setDisplayPin(pin);
      messenger.showSnackBar(SnackBar(content: Text(message)));
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not save the exit PIN.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) => PopScope(
      canPop: !store.hasDisplayPin,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _exit();
      },
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _exit},
        child: Focus(
          autofocus: true,
          child: Scaffold(
            backgroundColor: _Kiosk.background,
            body: SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) =>
                    _layout(constraints, _Snapshot(store, DateTime.now())),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _layout(BoxConstraints constraints, _Snapshot data) {
    final scanner = _KioskCard(
      child: widget.station ?? FingerprintStation(store: store, display: true),
    );
    final onTime = _onTimeCard(data);
    final accent = _accentCard(data);
    final history = _historyCard(data);

    final wide = constraints.maxWidth >= 1180 && constraints.maxHeight >= 660;
    const gap = 20.0;
    if (wide) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
        child: Column(
          children: [
            _header(wide: true),
            const SizedBox(height: gap),
            Expanded(
              flex: 53,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 9, child: scanner),
                  const SizedBox(width: gap),
                  Expanded(flex: 6, child: onTime),
                  const SizedBox(width: gap),
                  Expanded(flex: 5, child: accent),
                ],
              ),
            ),
            const SizedBox(height: gap),
            Expanded(flex: 47, child: history),
          ],
        ),
      );
    }
    final pair = constraints.maxWidth >= 760;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(wide: false),
          const SizedBox(height: 16),
          SizedBox(height: 560, child: scanner),
          const SizedBox(height: 16),
          if (pair)
            SizedBox(
              height: 400,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: onTime),
                  const SizedBox(width: 16),
                  Expanded(child: accent),
                ],
              ),
            )
          else ...[
            SizedBox(height: 400, child: onTime),
            const SizedBox(height: 16),
            SizedBox(height: 400, child: accent),
          ],
          const SizedBox(height: 16),
          SizedBox(height: 620, child: history),
        ],
      ),
    );
  }

  Widget _header({required bool wide}) {
    final items = <Widget>[
      _HeaderPill(
        padding: const EdgeInsets.fromLTRB(8, 8, 20, 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BrandLogo(size: 42),
            const SizedBox(width: 12),
            Text(
              brandName,
              style: type(19, weight: FontWeight.w700, tracking: -.3),
            ),
          ],
        ),
      ),
      _HeaderPill(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _Dot(_Kiosk.green),
            const SizedBox(width: 9),
            Text(
              'Attendance display',
              style: type(15, weight: FontWeight.w600),
            ),
          ],
        ),
      ),
    ];
    final trailing = <Widget>[
      _HeaderPill(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.calendar_today_outlined,
              size: 17,
              color: _Kiosk.muted,
            ),
            const SizedBox(width: 9),
            Text(
              DateFormat('EEEE, d MMMM yyyy').format(DateTime.now()),
              style: type(15, weight: FontWeight.w500),
            ),
          ],
        ),
      ),
      const _HeaderPill(child: _LiveClock()),
      _CircleButton(
        tooltip: store.hasDisplayPin ? 'Exit PIN is on' : 'Set an exit PIN',
        icon: store.hasDisplayPin
            ? Icons.lock_rounded
            : Icons.lock_open_rounded,
        color: store.hasDisplayPin ? _Kiosk.greenInk : _Kiosk.ink,
        onTap: _manageLock,
      ),
      _CircleButton(
        tooltip: store.hasDisplayPin
            ? 'Exit display (PIN required)'
            : 'Exit display (Esc)',
        icon: Icons.close_fullscreen_rounded,
        onTap: _exit,
      ),
    ];
    if (!wide) {
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [...items, ...trailing],
      );
    }
    return SizedBox(
      height: 60,
      child: Row(
        children: [
          for (final item in items) ...[item, const SizedBox(width: 12)],
          const Spacer(),
          for (final (index, item) in trailing.indexed) ...[
            if (index > 0) const SizedBox(width: 12),
            item,
          ],
        ],
      ),
    );
  }

  Widget _onTimeCard(_Snapshot data) {
    final rate = data.onTimeRate;
    final delta = data.onTimeDelta;
    return _KioskCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardTitle(
            icon: Icons.timer_outlined,
            title: 'On-time rate',
            subtitle:
                'Check-ins within the ${store.graceMinutes}-minute grace period',
          ),
          const SizedBox(height: 18),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                rate == null ? '—' : '${(rate * 100).round()}%',
                style: type(
                  56,
                  weight: FontWeight.w500,
                  tracking: -2,
                  height: 1,
                ),
              ),
              if (delta != null) ...[
                const SizedBox(width: 8),
                Tooltip(
                  message: 'Compared with the average of the earlier days',
                  child: _Pill(
                    '${delta >= 0 ? '+' : ''}${(delta * 100).toStringAsFixed(1)}%',
                    background: _Kiosk.ink,
                    foreground: white,
                    size: 12,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Text(
            switch ((data.rateDay, data.averageCheckIn)) {
              (null, _) => 'No check-ins in the last seven workdays',
              (final DateTime day, _) when day != data.today =>
                'Last workday: ${DateFormat('EEEE, d MMM').format(day)}',
              (_, final DateTime average) =>
                'Today · avg. check-in ${clockTime(average)} · '
                    '${data.checkedIn} checked in',
              _ => 'Today',
            },
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: type(14, color: _Kiosk.muted),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: CustomPaint(
              size: Size.infinite,
              painter: _TrendPainter(data.trend, data.trendLabels),
            ),
          ),
        ],
      ),
    );
  }

  Widget _accentCard(_Snapshot data) => LayoutBuilder(
    builder: (context, constraints) => _accentContent(
      data,
      compact: constraints.maxHeight < 400,
      tight: constraints.maxHeight < 330,
    ),
  );

  Widget _accentContent(
    _Snapshot data, {
    required bool compact,
    required bool tight,
  }) => Container(
    padding: EdgeInsets.all(compact ? 22 : 26),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xff0a6a48), _Kiosk.brandLight],
      ),
      borderRadius: BorderRadius.circular(28),
      boxShadow: const [
        BoxShadow(
          color: Color(0x33046344),
          blurRadius: 30,
          offset: Offset(0, 12),
        ),
      ],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.auto_awesome, color: white, size: 22),
            const SizedBox(width: 10),
            Text(
              'Right now',
              style: type(20, color: white, weight: FontWeight.w600),
            ),
          ],
        ),
        SizedBox(height: compact ? 10 : 16),
        Text(
          '${data.onSite}',
          style: type(
            compact ? 44 : 56,
            color: white,
            weight: FontWeight.w500,
            tracking: -2,
            height: 1,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'On site now',
          style: type(17, color: white, weight: FontWeight.w600),
        ),
        if (!tight) ...[
          const SizedBox(height: 6),
          Text(
            data.insight,
            maxLines: compact ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            style: type(14, color: const Color(0xdcffffff), height: 1.4),
          ),
        ],
        const Spacer(),
        _accentRow('Checked in today', data.checkedIn, compact: compact),
        _accentRow('Late arrivals', data.late, compact: compact),
        _accentRow('Not checked in', data.absent, compact: compact),
      ],
    ),
  );

  Widget _accentRow(String label, int value, {required bool compact}) =>
      Container(
        margin: EdgeInsets.only(top: compact ? 6 : 8),
        padding: EdgeInsets.symmetric(
          horizontal: 14,
          vertical: compact ? 7 : 9,
        ),
        decoration: BoxDecoration(
          color: const Color(0x24ffffff),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: type(14, color: const Color(0xebffffff)),
              ),
            ),
            Text(
              '$value',
              style: type(16, color: white, weight: FontWeight.w700),
            ),
          ],
        ),
      );

  Widget _historyCard(_Snapshot data) {
    final rows = data.rows.where(filterMatches).toList();
    return _KioskCard(
      padding: const EdgeInsets.fromLTRB(26, 22, 26, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 16,
            runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _CardTitle(
                icon: Icons.history_rounded,
                title: 'Check-in/out history',
                subtitle:
                    '${DateFormat('EEEE, d MMMM').format(data.today)} · '
                    '${data.rows.length} employees',
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final option in _HistoryFilter.values)
                    _FilterPill(
                      label: option.label,
                      count: option == _HistoryFilter.all
                          ? null
                          : data.rows
                                .where((row) => row.matches(option))
                                .length,
                      selected: filter == option,
                      onTap: () => setState(() => filter = option),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                const minWidth = 1000.0;
                final table = SizedBox(
                  width: math.max(minWidth, constraints.maxWidth),
                  child: Column(
                    children: [
                      const _HistoryHeader(),
                      Expanded(
                        child: rows.isEmpty
                            ? Center(
                                child: Text(
                                  data.rows.isEmpty
                                      ? 'Register employees to see attendance here.'
                                      : 'No employees match this filter.',
                                  style: type(15, color: _Kiosk.muted),
                                ),
                              )
                            : ListView.separated(
                                primary: false,
                                itemCount: rows.length,
                                separatorBuilder: (_, _) => const Divider(
                                  height: 1,
                                  color: _Kiosk.line,
                                ),
                                itemBuilder: (_, index) =>
                                    _HistoryRowView(rows[index]),
                              ),
                      ),
                    ],
                  ),
                );
                return constraints.maxWidth >= minWidth
                    ? table
                    : SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: table,
                      );
              },
            ),
          ),
        ],
      ),
    );
  }

  bool filterMatches(_HistoryRow row) => row.matches(filter);
}

/// Everything the display shows, computed once per rebuild.
class _Snapshot {
  _Snapshot(Workforce store, this.now)
    : today = dayOf(now),
      todayOff = store.sharedDayOffReason(store.employees, dayOf(now)) {
    final tomorrow = shiftDay(today, 1);
    for (final employee in store.employees) {
      final day = store.workDay(employee, today);
      final lastPunch = store
          .punchesFor(employee.id, today, tomorrow)
          .lastOrNull;
      rows.add(_HistoryRow(employee, day, now, lastPunch?.time));
    }
    rows.sort((a, b) {
      final activity = (b.lastActivity ?? DateTime(0)).compareTo(
        a.lastActivity ?? DateTime(0),
      );
      if (activity != 0) return activity;
      final rank = a.status.rank.compareTo(b.status.rank);
      return rank != 0 ? rank : a.employee.name.compareTo(b.employee.name);
    });

    final checkIns = [
      for (final row in rows)
        if (row.day.firstIn case final DateTime time) time,
    ];
    if (checkIns.isNotEmpty) {
      final minutes =
          checkIns.fold<int>(
            0,
            (sum, time) => sum + time.hour * 60 + time.minute,
          ) ~/
          checkIns.length;
      averageCheckIn = today.add(Duration(minutes: minutes));
    }

    // On-time rate over the last seven workdays, oldest first.
    final days = <DateTime>[];
    for (
      var day = today, step = 0;
      days.length < 7 && step < 60;
      day = shiftDay(day, -1), step++
    ) {
      if (store.sharedDayOffReason(store.employees, day) == null) {
        days.insert(0, day);
      }
    }
    trendDays.addAll(days);
    for (final day in days) {
      var arrived = 0;
      var punctual = 0;
      for (final employee in store.employees) {
        final record = day == today
            ? rows.firstWhere((row) => row.employee == employee).day
            : store.workDay(employee, day);
        if (record.firstIn == null) continue;
        arrived++;
        if (record.status != DayStatus.late) punctual++;
      }
      trend.add(arrived == 0 ? null : punctual / arrived);
      trendLabels.add(DateFormat('EEE').format(day));
    }
  }

  final DateTime now, today;

  /// Why today is off for everyone, or null on a workday.
  final String? todayOff;
  final rows = <_HistoryRow>[];
  final trend = <double?>[];
  final trendLabels = <String>[];
  final trendDays = <DateTime>[];
  DateTime? averageCheckIn;

  int _count(bool Function(_HistoryRow) test) => rows.where(test).length;
  int get onSite => _count((row) => row.onSite);
  int get checkedIn => _count((row) => row.day.firstIn != null);
  int get late => _count((row) => row.day.status == DayStatus.late);
  int get absent => _count((row) => row.day.status == DayStatus.absent);
  int get pending => _count((row) => row.day.status == DayStatus.pending);
  int get missing => _count((row) => row.stale);

  /// The most recent workday with check-ins: today, or the last one before it
  /// on weekends and before anyone arrives.
  int? get _rateIndex {
    for (var index = trend.length - 1; index >= 0; index--) {
      if (trend[index] != null) return index;
    }
    return null;
  }

  DateTime? get rateDay => _rateIndex == null ? null : trendDays[_rateIndex!];

  double? get onTimeRate => _rateIndex == null ? null : trend[_rateIndex!];

  /// The shown on-time rate compared with the average of the days before it.
  double? get onTimeDelta {
    final index = _rateIndex;
    if (index == null) return null;
    final earlier = trend.take(index).whereType<double>().toList();
    if (earlier.isEmpty) return null;
    return trend[index]! - earlier.reduce((a, b) => a + b) / earlier.length;
  }

  String get insight {
    String people(int count, String one, String many) =>
        '$count ${count == 1 ? one : many}';
    if (rows.isEmpty) return 'Register employees to start tracking attendance.';
    if (missing > 0) {
      return '${people(missing, 'check-out is', 'check-outs are')} missing '
          'from earlier days.';
    }
    if (absent > 0) {
      return '${people(absent, 'scheduled employee has', 'scheduled employees have')} '
          'not checked in yet.';
    }
    if (pending > 0) {
      return '${people(pending, 'employee is', 'employees are')} still due '
          'before their shift starts.';
    }
    if (todayOff != null) {
      return 'Today is not a scheduled workday.';
    }
    if (checkedIn > 0) return 'Everyone scheduled today has checked in.';
    return 'No shifts are scheduled right now.';
  }
}

enum _RowStatus {
  missing('Missing check-out', _Kiosk.red, white, 0),
  late('Late check-in', _Kiosk.yellow, _Kiosk.yellowInk, 1),
  overtime('Overtime', _Kiosk.blue, white, 2),
  punctual('Punctual', _Kiosk.green, white, 2),
  onSite('On site', _Kiosk.blue, white, 2),
  leave('Paid leave', _Kiosk.purple, white, 3),
  absent('Absent', _Kiosk.red, white, 4),
  pending('Shift pending', _Kiosk.chip, _Kiosk.muted, 5),
  off('Off schedule', _Kiosk.chip, _Kiosk.muted, 6);

  const _RowStatus(this.label, this.background, this.foreground, this.rank);
  final String label;
  final Color background, foreground;
  final int rank;
}

class _HistoryRow {
  _HistoryRow(this.employee, this.day, DateTime now, this.lastActivity)
    : stale =
          day.openSince != null &&
          now.difference(day.openSince!) > _staleSession,
      onSite =
          day.openSince != null &&
          now.difference(day.openSince!) <= _staleSession {
    final shiftStart = dayOf(now).add(Duration(minutes: employee.shiftStart));
    final overtime = day.minutes - (employee.dailyHours * 60).round();
    status = switch (day.status) {
      _ when stale => _RowStatus.missing,
      DayStatus.late => _RowStatus.late,
      DayStatus.present when day.firstIn == null => _RowStatus.onSite,
      DayStatus.present when overtime >= 15 && !onSite => _RowStatus.overtime,
      DayStatus.present => _RowStatus.punctual,
      DayStatus.paidLeave => _RowStatus.leave,
      DayStatus.absent => _RowStatus.absent,
      DayStatus.pending => _RowStatus.pending,
      DayStatus.off => _RowStatus.off,
    };
    final open = day.openSince;
    final notes = [
      switch (status) {
        _RowStatus.missing =>
          'Open since ${DateFormat('d MMM, h:mm a').format(open!)}',
        _RowStatus.late =>
          'Arrived ${_duration(day.firstIn!.difference(shiftStart))} late',
        _RowStatus.overtime =>
          'Worked extra ${_duration(Duration(minutes: overtime))}',
        _RowStatus.leave => 'Approved paid leave',
        _RowStatus.absent => 'No check-in yet',
        _RowStatus.pending => 'Shift starts ${clockTime(shiftStart)}',
        _RowStatus.off => 'Not scheduled today',
        _ when onSite =>
          now.difference(open!).inMinutes < 1
              ? 'Just arrived'
              : 'On site for ${_duration(now.difference(open))}',
        _ => 'On schedule',
      },
      if (day.unmatchedExits > 0)
        '${day.unmatchedExits} unmatched check-out'
            '${day.unmatchedExits == 1 ? '' : 's'}',
    ];
    note = notes.join(' · ');
  }

  final Employee employee;
  final WorkDay day;
  final DateTime? lastActivity;
  final bool stale, onSite;
  late final _RowStatus status;
  late final String note;

  /// The small tag next to the name: where the employee is right now.
  (String, Color, Color)? get presence => onSite
      ? ('In', _Kiosk.green, white)
      : stale
      ? ('Open', _Kiosk.red, white)
      : day.status == DayStatus.absent
      ? ('Absent', _Kiosk.red, white)
      : day.status == DayStatus.paidLeave
      ? ('Leave', _Kiosk.purple, white)
      : day.firstIn != null || day.lastOut != null
      ? ('Out', _Kiosk.chip, _Kiosk.muted)
      : null;

  bool matches(_HistoryFilter filter) => switch (filter) {
    _HistoryFilter.all => true,
    _HistoryFilter.onSite => onSite,
    _HistoryFilter.late => day.status == DayStatus.late,
    _HistoryFilter.absent => day.status == DayStatus.absent,
    _HistoryFilter.missing => stale,
  };
}

String _duration(Duration elapsed) {
  final minutes = math.max(0, elapsed.inMinutes);
  if (minutes < 60) return '$minutes min';
  final rest = minutes % 60;
  return rest == 0 ? '${minutes ~/ 60} h' : '${minutes ~/ 60} h $rest min';
}

const _historyColumns = [
  ('Name', 26),
  ('Role', 16),
  ('Check-in', 10),
  ('Check-out', 10),
  ('Worked', 9),
  ('Status', 16),
  ('Notes', 19),
];

class _HistoryHeader extends StatelessWidget {
  const _HistoryHeader();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 12),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: _Kiosk.line)),
    ),
    child: Row(
      children: [
        for (final (label, flex) in _historyColumns)
          Expanded(
            flex: flex,
            child: Text(
              label,
              style: type(14, color: _Kiosk.muted, weight: FontWeight.w500),
            ),
          ),
      ],
    ),
  );
}

class _HistoryRowView extends StatelessWidget {
  const _HistoryRowView(this.row);
  final _HistoryRow row;

  @override
  Widget build(BuildContext context) {
    final employee = row.employee;
    final day = row.day;
    final presence = row.presence;
    final cells = <Widget>[
      Row(
        children: [
          PersonAvatar(employee, size: 46),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        employee.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: type(16, weight: FontWeight.w600),
                      ),
                    ),
                    if (presence case (
                      final label,
                      final background,
                      final foreground,
                    )) ...[
                      const SizedBox(width: 8),
                      _Pill(
                        label,
                        background: background,
                        foreground: foreground,
                        size: 11,
                      ),
                    ],
                  ],
                ),
                Text(
                  employee.id,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: type(13, color: _Kiosk.muted),
                ),
              ],
            ),
          ),
        ],
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            employee.designation,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: type(15, weight: FontWeight.w500),
          ),
          Text(
            employee.department,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: type(13, color: _Kiosk.muted),
          ),
        ],
      ),
      _cellText(day.firstIn == null ? '—' : clockTime(day.firstIn!)),
      _cellText(
        row.onSite || day.lastOut == null ? '—' : clockTime(day.lastOut!),
      ),
      _cellText(
        day.minutes == 0 ? '—' : _duration(Duration(minutes: day.minutes)),
      ),
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: _Pill(
          row.status.label,
          background: row.status.background,
          foreground: row.status.foreground,
        ),
      ),
      Text(
        row.note,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: type(14, color: _Kiosk.muted, height: 1.35),
      ),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          for (final (index, cell) in cells.indexed)
            Expanded(
              flex: _historyColumns[index].$2,
              child: Padding(
                padding: const EdgeInsets.only(right: 12),
                child: cell,
              ),
            ),
        ],
      ),
    );
  }

  static Widget _cellText(String value) =>
      Text(value, style: type(15, weight: FontWeight.w500));
}

/// The scanner card on the display: an animated prompt while waiting and a
/// large greeting once a scan is recorded.
class _KioskScanPanel extends StatelessWidget {
  const _KioskScanPanel({
    required this.store,
    required this.available,
    required this.listening,
    required this.reconnecting,
    required this.stateLabel,
    required this.detail,
    required this.result,
  });

  final Workforce store;
  final bool available, listening, reconnecting;
  final String stateLabel, detail;
  final _PunchConfirmation? result;

  @override
  Widget build(BuildContext context) {
    final result = this.result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: _CardTitle(
                icon: Icons.fingerprint,
                title: 'Clock in / out',
                subtitle: 'Scan an enrolled finger to record attendance',
              ),
            ),
            if (available) ...[
              const SizedBox(width: 12),
              _Pill(
                stateLabel,
                dot: true,
                background: reconnecting ? _Kiosk.yellowSoft : _Kiosk.greenSoft,
                foreground: reconnecting ? _Kiosk.yellowInk : _Kiosk.greenInk,
              ),
            ],
          ],
        ),
        Expanded(
          child: LayoutBuilder(
            // Shrink the fingerprint graphic on short screens so the text
            // keeps a readable size; scaling down is only a last resort.
            builder: (context, constraints) => _scanArea(
              result,
              (constraints.maxHeight - 190).clamp(96.0, 220.0),
            ),
          ),
        ),
      ],
    );
  }

  Widget _scanArea(_PunchConfirmation? result, double halo) => Center(
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: SizedBox(
        width: 560,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 280),
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: ScaleTransition(
                scale: Tween(begin: .96, end: 1.0).animate(animation),
                child: child,
              ),
            ),
            child: result == null ? _idle(halo) : _greeting(result),
          ),
        ),
      ),
    ),
  );

  Widget _idle(double halo) => Column(
    key: const ValueKey('idle'),
    mainAxisSize: MainAxisSize.min,
    children: [
      _ScanHalo(active: listening, size: halo),
      const SizedBox(height: 30),
      Text(
        available
            ? 'Place your finger on the reader'
            : 'Fingerprint scanning unavailable',
        textAlign: TextAlign.center,
        style: type(32, weight: FontWeight.w600, tracking: -.6, height: 1.2),
      ),
      const SizedBox(height: 10),
      Semantics(
        liveRegion: true,
        child: Text(
          detail,
          textAlign: TextAlign.center,
          maxLines: 3,
          style: type(17, color: _Kiosk.muted, height: 1.4),
        ),
      ),
    ],
  );

  Widget _greeting(_PunchConfirmation result) {
    final employee = result.employee;
    final at = result.time ?? DateTime.now();
    final day = store.workDay(employee, at);
    final firstName = employee.name.trim().split(RegExp(r'\s+')).first;
    final (accent, soft, ink, icon) = result.alreadyRecorded
        ? (_Kiosk.faint, _Kiosk.chip, _Kiosk.muted, Icons.info_outline)
        : result.clockedOut
        ? (_Kiosk.blue, _Kiosk.blueSoft, _Kiosk.blueInk, Icons.logout_rounded)
        : (
            _Kiosk.green,
            _Kiosk.greenSoft,
            _Kiosk.greenInk,
            Icons.login_rounded,
          );
    final greeting = result.alreadyRecorded
        ? 'Hello, $firstName'
        : result.clockedOut
        ? 'See you soon, $firstName'
        : '${at.hour < 12
              ? 'Good morning'
              : at.hour < 17
              ? 'Good afternoon'
              : 'Good evening'}, $firstName';
    return Semantics(
      key: ValueKey(result),
      container: true,
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: accent, width: 4),
            ),
            child: PersonAvatar(employee, size: 132),
          ),
          const SizedBox(height: 20),
          Text(
            greeting,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: type(32, weight: FontWeight.w600, tracking: -.6),
          ),
          const SizedBox(height: 4),
          Text(
            '${employee.designation} · ${employee.department}',
            textAlign: TextAlign.center,
            style: type(16, color: _Kiosk.muted),
          ),
          const SizedBox(height: 18),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: DateFormat('h:mm').format(at)),
                TextSpan(
                  text: ' ${DateFormat('a').format(at)}',
                  style: type(22, color: _Kiosk.muted, weight: FontWeight.w600),
                ),
              ],
            ),
            style: type(60, weight: FontWeight.w500, tracking: -2, height: 1),
          ),
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              _Pill(
                result.title,
                background: soft,
                foreground: ink,
                icon: icon,
              ),
              if (!result.alreadyRecorded && !result.clockedOut)
                day.status == DayStatus.late
                    ? const _Pill(
                        'Late check-in',
                        background: _Kiosk.yellow,
                        foreground: _Kiosk.yellowInk,
                      )
                    : const _Pill(
                        'On time',
                        background: _Kiosk.green,
                        foreground: white,
                      ),
              if (!result.alreadyRecorded && result.clockedOut)
                _Pill(
                  'Worked ${_duration(Duration(minutes: day.minutes))} today',
                ),
              if (result.finger case final String finger)
                _Pill(finger, foreground: _Kiosk.muted),
            ],
          ),
        ],
      ),
    );
  }
}

/// A fingerprint button with ripples that pulse while the reader listens.
class _ScanHalo extends StatefulWidget {
  const _ScanHalo({required this.active, required this.size});
  final bool active;
  final double size;

  @override
  State<_ScanHalo> createState() => _ScanHaloState();
}

class _ScanHaloState extends State<_ScanHalo>
    with SingleTickerProviderStateMixin {
  late final ripple = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  bool get _animate =>
      widget.active && !MediaQuery.disableAnimationsOf(context);

  void _sync() {
    if (_animate) {
      if (!ripple.isAnimating) ripple.repeat();
    } else if (ripple.isAnimating) {
      ripple.reset();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _ScanHalo oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    ripple.dispose();
    super.dispose();
  }

  Widget _ring(double size, Color color, {double width = 0}) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: width == 0 ? color : null,
      border: width == 0 ? null : Border.all(color: color, width: width),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final core = size * .5;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          _ring(size, _Kiosk.brand.withValues(alpha: .05)),
          _ring(size * .76, _Kiosk.brand.withValues(alpha: .08)),
          if (_animate)
            AnimatedBuilder(
              animation: ripple,
              builder: (context, _) => Stack(
                alignment: Alignment.center,
                children: [
                  for (final offset in [0.0, .5])
                    Builder(
                      builder: (context) {
                        final t = (ripple.value + offset) % 1;
                        return _ring(
                          core + (size - core) * t,
                          _Kiosk.brandLight.withValues(alpha: (1 - t) * .55),
                          width: 2,
                        );
                      },
                    ),
                ],
              ),
            ),
          Container(
            width: core,
            height: core,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: widget.active
                    ? const [_Kiosk.brand, _Kiosk.brandLight]
                    : const [Color(0xff9aa3ae), Color(0xffc2c8d0)],
              ),
              boxShadow: [
                BoxShadow(
                  color: (widget.active ? _Kiosk.brand : _Kiosk.muted)
                      .withValues(alpha: .3),
                  blurRadius: 30,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Icon(Icons.fingerprint, color: white, size: core * .52),
          ),
        ],
      ),
    );
  }
}

/// Smooth line of the on-time rate per day with a highlighted latest value.
class _TrendPainter extends CustomPainter {
  const _TrendPainter(this.values, this.labels);
  final List<double?> values;
  final List<String> labels;

  TextPainter _text(String value, TextStyle style) => TextPainter(
    text: TextSpan(text: value, style: style),
    textDirection: ui.TextDirection.ltr,
  )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    const labelHeight = 22.0;
    final chart = Rect.fromLTRB(
      14,
      34,
      size.width - 14,
      size.height - labelHeight - 8,
    );
    if (chart.height <= 0 || values.isEmpty) return;
    double x(int index) =>
        chart.left + chart.width * index / math.max(1, values.length - 1);
    double y(double value) =>
        chart.bottom - chart.height * (.08 + value.clamp(0, 1) * .84);

    final points = <(int, Offset)>[
      for (final (index, value) in values.indexed)
        if (value != null) (index, Offset(x(index), y(value))),
    ];
    final highlight = points.lastOrNull;

    for (final (index, label) in labels.indexed) {
      final text = _text(
        label,
        type(
          12,
          color: index == highlight?.$1 ? _Kiosk.brand : _Kiosk.faint,
          weight: FontWeight.w600,
        ),
      );
      text.paint(
        canvas,
        Offset(x(index) - text.width / 2, size.height - labelHeight + 4),
      );
    }

    if (points.isEmpty) {
      final text = _text('No check-ins yet', type(13, color: _Kiosk.faint));
      text.paint(
        canvas,
        chart.center - Offset(text.width / 2, text.height / 2),
      );
      return;
    }

    if (highlight case (_, final Offset point)) {
      canvas.drawLine(
        Offset(point.dx, point.dy),
        Offset(point.dx, chart.bottom + 4),
        Paint()
          ..color = _Kiosk.brand.withValues(alpha: .18)
          ..strokeWidth = 1.5,
      );
    }

    if (points.length >= 2) {
      final line = Path()..moveTo(points.first.$2.dx, points.first.$2.dy);
      for (var index = 1; index < points.length; index++) {
        final last = points[index - 1].$2;
        final next = points[index].$2;
        final middle = (last.dx + next.dx) / 2;
        line.cubicTo(middle, last.dy, middle, next.dy, next.dx, next.dy);
      }
      final area = Path.from(line)
        ..lineTo(points.last.$2.dx, chart.bottom)
        ..lineTo(points.first.$2.dx, chart.bottom)
        ..close();
      canvas.drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              _Kiosk.brandLight.withValues(alpha: .28),
              _Kiosk.brandLight.withValues(alpha: 0),
            ],
          ).createShader(chart),
      );
      canvas.drawPath(
        line,
        Paint()
          ..color = _Kiosk.brandLight
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke,
      );
    }

    for (final (index, point) in points) {
      final isHighlight = index == highlight?.$1;
      canvas.drawCircle(point, isHighlight ? 7 : 4.5, Paint()..color = white);
      canvas.drawCircle(
        point,
        isHighlight ? 7 : 4.5,
        Paint()
          ..color = _Kiosk.brandLight
          ..style = isHighlight ? PaintingStyle.fill : PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );
    }

    if (highlight case (final int index, final Offset point)) {
      final text = _text(
        '${(values[index]! * 100).round()}%',
        type(12, color: white, weight: FontWeight.w700),
      );
      final box = Rect.fromCenter(
        center: Offset(
          point.dx.clamp(text.width / 2 + 12, size.width - text.width / 2 - 12),
          math.max(13, point.dy - 24),
        ),
        width: text.width + 20,
        height: 26,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(box, const Radius.circular(13)),
        Paint()..color = _Kiosk.ink,
      );
      text.paint(canvas, box.center - Offset(text.width / 2, text.height / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _TrendPainter oldDelegate) => true;
}

class _KioskCard extends StatelessWidget {
  const _KioskCard({
    required this.child,
    this.padding = const EdgeInsets.all(26),
  });
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: white,
      borderRadius: BorderRadius.circular(28),
      boxShadow: _Kiosk.shadow,
    ),
    child: child,
  );
}

class _CardTitle extends StatelessWidget {
  const _CardTitle({
    required this.icon,
    required this.title,
    required this.subtitle,
  });
  final IconData icon;
  final String title, subtitle;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          color: _Kiosk.chip,
          borderRadius: BorderRadius.circular(15),
        ),
        child: Icon(icon, size: 23, color: _Kiosk.ink),
      ),
      const SizedBox(width: 14),
      Flexible(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _Kiosk.title,
            ),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _Kiosk.subtitle,
            ),
          ],
        ),
      ),
    ],
  );
}

class _Pill extends StatelessWidget {
  const _Pill(
    this.label, {
    this.background = _Kiosk.chip,
    this.foreground = _Kiosk.ink,
    this.icon,
    this.dot = false,
    this.size = 13,
  });
  final String label;
  final Color background, foreground;
  final IconData? icon;
  final bool dot;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.symmetric(horizontal: size * .95, vertical: size * .45),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (dot) ...[_Dot(foreground), const SizedBox(width: 7)],
        if (icon != null) ...[
          Icon(icon, size: size + 3, color: foreground),
          const SizedBox(width: 6),
        ],
        Text(
          label,
          style: type(size, color: foreground, weight: FontWeight.w600),
        ),
      ],
    ),
  );
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final int? count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    child: Material(
      color: selected ? _Kiosk.brand : _Kiosk.chip,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          child: Text(
            count == null ? label : '$label · $count',
            style: type(
              14,
              color: selected ? white : _Kiosk.ink,
              weight: FontWeight.w600,
            ),
          ),
        ),
      ),
    ),
  );
}

class _HeaderPill extends StatelessWidget {
  const _HeaderPill({
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
  });
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
    height: 58,
    padding: padding,
    decoration: BoxDecoration(
      color: white,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Center(widthFactor: 1, child: child),
  );
}

class _Dot extends StatelessWidget {
  const _Dot(this.color);
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

class _LiveClock extends StatefulWidget {
  const _LiveClock();

  @override
  State<_LiveClock> createState() => _LiveClockState();
}

class _LiveClockState extends State<_LiveClock> {
  late final Timer ticker;
  DateTime now = DateTime.now();

  @override
  void initState() {
    super.initState();
    ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => now = DateTime.now());
    });
  }

  @override
  void dispose() {
    ticker.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        TextSpan(text: DateFormat('h:mm').format(now)),
        TextSpan(
          text: DateFormat(':ss a').format(now),
          style: type(15, color: _Kiosk.muted, weight: FontWeight.w600),
        ),
      ],
    ),
    style: type(26, weight: FontWeight.w600, tracking: -.6),
  );
}

class _CircleButton extends StatelessWidget {
  const _CircleButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.color = _Kiosk.ink,
  });
  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Material(
      color: white,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox.square(
          dimension: 56,
          child: Icon(icon, color: color, size: 22),
        ),
      ),
    ),
  );
}

/// Asks whether to change or remove the exit PIN: true changes it, false
/// removes it.
class _LockOptionsDialog extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: white,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: Padding(
        padding: const EdgeInsets.all(26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _CardTitle(
              icon: Icons.lock_rounded,
              title: 'Exit PIN',
              subtitle: 'Needed to leave the display.',
            ),
            const SizedBox(height: 22),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: _Kiosk.brand,
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: () => Navigator.pop(context, true),
              icon: const Icon(Icons.password_rounded),
              label: const Text('Change PIN'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xffb42318),
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: () => Navigator.pop(context, false),
              icon: const Icon(Icons.lock_open_rounded),
              label: const Text('Remove PIN'),
            ),
            const SizedBox(height: 6),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    ),
  );
}

/// A kiosk-style PIN pad. [check] returns an error for a rejected PIN, or
/// null to close the dialog with the PIN.
class _PinDialog extends StatefulWidget {
  const _PinDialog({
    required this.title,
    required this.subtitle,
    required this.check,
  });
  final String title, subtitle;
  final String? Function(String pin) check;

  static const minLength = 4, maxLength = 8;

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  String pin = '';
  String? error;

  void _type(String digit) {
    if (pin.length >= _PinDialog.maxLength) return;
    setState(() {
      pin += digit;
      error = null;
    });
  }

  void _erase() {
    if (pin.isEmpty) return;
    setState(() => pin = pin.substring(0, pin.length - 1));
  }

  void _submit() {
    if (pin.length < _PinDialog.minLength) return;
    final problem = widget.check(pin);
    if (problem == null) {
      Navigator.pop(context, pin);
      return;
    }
    setState(() {
      error = problem;
      pin = '';
    });
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.backspace) {
      _erase();
    } else if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _submit();
    } else if (event.character case final character?
        when RegExp(r'^\d$').hasMatch(character)) {
      _type(character);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final slots = math.max(_PinDialog.minLength, pin.length);
    return Dialog(
      backgroundColor: white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(26, 26, 26, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: const BoxDecoration(
                    color: _Kiosk.greenSoft,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.lock_rounded,
                    color: _Kiosk.greenInk,
                    size: 26,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  widget.title,
                  textAlign: TextAlign.center,
                  style: _Kiosk.title,
                ),
                const SizedBox(height: 4),
                Text(
                  widget.subtitle,
                  textAlign: TextAlign.center,
                  style: _Kiosk.subtitle,
                ),
                const SizedBox(height: 20),
                Semantics(
                  label: 'PIN, ${pin.length} digits entered',
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < slots; i++)
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 120),
                          margin: const EdgeInsets.symmetric(horizontal: 6),
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: i < pin.length ? _Kiosk.ink : _Kiosk.chip,
                            border: Border.all(
                              color: error != null
                                  ? _Kiosk.red
                                  : const Color(0xffd5d9e0),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                SizedBox(
                  height: 34,
                  child: Center(
                    child: Text(
                      error ?? '',
                      textAlign: TextAlign.center,
                      style: type(
                        13,
                        weight: FontWeight.w600,
                        color: const Color(0xffb42318),
                      ),
                    ),
                  ),
                ),
                for (final row in const [
                  ['1', '2', '3'],
                  ['4', '5', '6'],
                  ['7', '8', '9'],
                ])
                  _keyRow([for (final digit in row) _digitKey(digit)]),
                _keyRow([
                  _key(
                    label: 'Delete',
                    onTap: pin.isEmpty ? null : _erase,
                    child: const Icon(Icons.backspace_outlined, size: 22),
                  ),
                  _digitKey('0'),
                  _key(
                    label: 'Confirm',
                    onTap: pin.length >= _PinDialog.minLength ? _submit : null,
                    filled: true,
                    child: const Icon(Icons.check_rounded, size: 26),
                  ),
                ]),
                const SizedBox(height: 4),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _keyRow(List<Widget> keys) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      children: [
        for (final (index, key) in keys.indexed) ...[
          if (index > 0) const SizedBox(width: 10),
          Expanded(child: key),
        ],
      ],
    ),
  );

  Widget _digitKey(String digit) => _key(
    label: digit,
    onTap: () => _type(digit),
    child: Text(digit, style: type(24, weight: FontWeight.w600)),
  );

  Widget _key({
    required String label,
    required VoidCallback? onTap,
    required Widget child,
    bool filled = false,
  }) {
    final enabled = onTap != null;
    final background = filled
        ? (enabled ? _Kiosk.brand : _Kiosk.chip)
        : _Kiosk.chip;
    final foreground = filled
        ? (enabled ? white : _Kiosk.faint)
        : (enabled ? _Kiosk.ink : _Kiosk.faint);
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: SizedBox(
            height: 60,
            child: Center(
              child: IconTheme.merge(
                data: IconThemeData(color: foreground),
                child: DefaultTextStyle.merge(
                  style: TextStyle(color: foreground),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
