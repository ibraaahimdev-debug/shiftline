import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'components.dart';
import 'connection.dart';
import 'remote_storage.dart';
import 'screens.dart';
import 'server_api.dart';
import 'workforce.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(AppHost(preferences: await SharedPreferences.getInstance()));
}

/// Opens the workspace from this computer or from the factory server, and
/// reopens it after the connection changes in Settings.
class AppHost extends StatefulWidget {
  const AppHost({super.key, required this.preferences});
  final SharedPreferences preferences;
  @override
  State<AppHost> createState() => _AppHostState();
}

class _AppHostState extends State<AppHost> {
  late final settings = ConnectionSettings(widget.preferences);
  Workforce? store;
  ServerException? problem;
  bool connecting = true;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    final attempt = ++generation;
    setState(() {
      store = null;
      problem = null;
      connecting = true;
    });
    Workforce? opened;
    ServerException? failure;
    if (!settings.useServer) {
      opened = Workforce(widget.preferences);
    } else {
      final token = await settings.readToken();
      if (token == null) {
        failure = const ServerException(ServerProblem.signedOut, 'Sign in.');
      } else {
        try {
          opened = Workforce.withStorage(
            await RemoteWorkspaceStorage.connect(settings.api(token: token)),
          );
        } on ServerException catch (error) {
          failure = error;
        } on FormatException catch (error) {
          failure = ServerException(ServerProblem.server, error.message);
        }
      }
    }
    if (opened != null) {
      try {
        await opened.persistMigration();
      } catch (_) {
        // Retried with the next save.
      }
      // Local backups are kept by the computer that holds the data; the
      // server keeps its own daily copies.
      if (!opened.isRemote || opened.pollsGateway) {
        unawaited(runDailyBackup(opened));
      }
    }
    if (!mounted || attempt != generation) return;
    setState(() {
      store = opened;
      problem = failure;
      connecting = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = store;
    return AppRestart(
      restart: _open,
      child: current != null
          ? Shiftline(key: ObjectKey(current), store: current)
          : MaterialApp(
              title: brandName,
              debugShowCheckedModeBanner: false,
              theme: appTheme(),
              home: ServerGate(
                settings: settings,
                connecting: connecting,
                problem: problem,
                onSignedIn: _open,
                onRetry: _open,
              ),
            ),
    );
  }
}

class Shiftline extends StatelessWidget {
  const Shiftline({super.key, required this.store});
  final Workforce store;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: brandName,
    debugShowCheckedModeBanner: false,
    theme: appTheme(),
    home: Workspace(store: store),
  );
}

ThemeData appTheme() => ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: teal,
        primary: teal,
        surface: white,
        onSurface: ink,
      ),
      scaffoldBackgroundColor: canvas,
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: white,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 15,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: Color(0xffe2e6ec)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: Color(0xffe2e6ec)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: teal, width: 1.6),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: teal,
          foregroundColor: white,
          minimumSize: const Size(0, 44),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          textStyle: type(13, weight: FontWeight.w600),
          shape: const StadiumBorder(),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: ink,
          backgroundColor: white,
          side: const BorderSide(color: Color(0xffe2e6ec)),
          minimumSize: const Size(0, 42),
          padding: const EdgeInsets.symmetric(horizontal: 18),
          textStyle: type(12.5, weight: FontWeight.w600),
          shape: const StadiumBorder(),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: teal,
          textStyle: type(12.5, weight: FontWeight.w600),
          shape: const StadiumBorder(),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: white,
        surfaceTintColor: white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: white,
        surfaceTintColor: white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: ink,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      cardTheme: CardThemeData(
        color: white,
        surfaceTintColor: white,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: white,
        selectedColor: teal,
        checkmarkColor: white,
        side: BorderSide.none,
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        labelStyle: WidgetStateTextStyle.resolveWith(
          (states) => type(
            12.5,
            weight: FontWeight.w600,
            color: states.contains(WidgetState.selected) ? white : ink,
          ),
        ),
      ),
      dividerTheme: const DividerThemeData(color: line, space: 1),
    );

enum WorkspaceTab {
  overview('Overview', Icons.space_dashboard_outlined),
  employees('Employees', Icons.group_outlined),
  attendance('Attendance', Icons.fact_check_outlined),
  leave('Leave', Icons.event_available_outlined),
  payroll('Payroll', Icons.account_balance_wallet_outlined),
  devices('Devices', Icons.fingerprint),
  settings('Settings', Icons.settings_outlined);

  const WorkspaceTab(this.label, this.icon);
  final String label;
  final IconData icon;
}

class Workspace extends StatefulWidget {
  const Workspace({super.key, required this.store});
  final Workforce store;
  @override
  State<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<Workspace> {
  WorkspaceTab tab = WorkspaceTab.overview;
  final search = TextEditingController();
  final scroll = ScrollController();
  final clockInKey = GlobalKey();
  late final Timer timer;
  String? department;
  DayStatus? statusFilter;
  int range = 14;
  DateTime? selectedDay;
  bool displayOpen = false;
  DateTime selectedMonth = DateTime(DateTime.now().year, DateTime.now().month);
  Workforce get store => widget.store;

  @override
  void initState() {
    super.initState();
    // Only the computer holding the data pulls from the punch gateway, so a
    // laptop connected through the internet never polls a factory address.
    if (store.pollsGateway) unawaited(store.sync());
    timer = Timer.periodic(const Duration(seconds: 2), (tick) {
      if (store.gateway.isNotEmpty && store.pollsGateway) {
        unawaited(store.sync(background: true));
      }
      // Pick up what other computers saved (a cheap revision check).
      if (store.isRemote && tick.tick.isEven) {
        unawaited(store.refreshFromServer());
      }
      if (mounted && tick.tick % 15 == 0) setState(() {});
    });
    store.connectionProblem.addListener(_connectionChanged);
    if (store.storageWasUnreadable) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => notice(
          'Saved data could not be read. A backup copy was kept and the app started empty.',
        ),
      );
    }
  }

  String? _lastConnectionProblem;

  /// Tells the user once when the server stops answering, and once when it
  /// is back, instead of on every poll.
  void _connectionChanged() {
    final problem = store.connectionProblem.value;
    if (problem == _lastConnectionProblem) return;
    final wasDown = _lastConnectionProblem != null;
    _lastConnectionProblem = problem;
    if (problem != null) {
      notice(problem);
    } else if (wasDown) {
      notice('Connected to the factory server again.');
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    store.connectionProblem.removeListener(_connectionChanged);
    timer.cancel();
    search.dispose();
    scroll.dispose();
    super.dispose();
  }

  void navigate(
    WorkspaceTab target, {
    DayStatus? filter,
    bool keepSearch = false,
  }) {
    if (!keepSearch) search.clear();
    if (scroll.hasClients) scroll.jumpTo(0);
    setState(() {
      tab = target;
      statusFilter = filter;
      if (target == WorkspaceTab.attendance) {
        selectedDay = null;
      }
    });
  }

  void notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Only one screen can listen to the fingerprint reader at a time, so the
  /// workspace scanner is removed while the display screen is open.
  Future<void> openDisplay() async {
    if (displayOpen) return;
    setState(() => displayOpen = true);
    try {
      await openAttendanceDisplay(context, store);
    } finally {
      if (mounted) setState(() => displayOpen = false);
    }
  }

  Future<void> editEmployee([Employee? current]) =>
      _employeeForm(current: current);

  Future<void> viewEmployeeReport(Employee employee, DateTime month) async {
    final edit = await showDialog<bool>(
      context: context,
      builder: (_) => EmployeeReportDialog(
        store: store,
        employeeId: employee.id,
        month: month,
      ),
    );
    if (edit == true && mounted) {
      await editEmployee(store.employeeFor(employee.id));
    }
  }

  Future<void> _employeeForm({Employee? current, String? deviceId}) async {
    final result = await showDialog<Employee>(
      context: context,
      builder: (_) =>
          EmployeeDialog(store: store, employee: current, deviceId: deviceId),
    );
    if (result == null || !mounted) return;
    try {
      await store.saveEmployee(result);
      notice(
        current == null ? '${result.name} registered.' : 'Employee updated.',
      );
    } catch (_) {
      notice('Could not save this employee to local storage.');
    }
  }

  Widget framed(Widget child, double width) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1512),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: width >= 1240
              ? 54
              : width >= 650
              ? 30
              : 16,
        ),
        child: child,
      ),
    ),
  );

  /// Wide enough for the tab pills; narrower windows use a menu button.
  static const _tabsMinWidth = 1120.0;

  Widget _brand(double width) {
    final compact = width < 480;
    final brand = Material(
      color: white,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => navigate(WorkspaceTab.overview),
        child: Padding(
          padding: EdgeInsets.fromLTRB(6, 6, compact ? 14 : 18, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              BrandLogo(size: compact ? 34 : 40),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  brandName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: type(
                    width >= 1240
                        ? 18
                        : compact
                        ? 14.5
                        : 16,
                    weight: FontWeight.w700,
                    tracking: -.3,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    // On phones the name may shrink so the menu buttons always fit.
    return width < 700 ? Flexible(flex: 6, child: brand) : brand;
  }

  Widget _tabs() => Container(
    padding: const EdgeInsets.all(5),
    decoration: const ShapeDecoration(color: white, shape: StadiumBorder()),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Settings opens from the profile button, keeping the pills compact.
        for (final destination in WorkspaceTab.values.where(
          (item) => item != WorkspaceTab.settings,
        ))
          Material(
            color: tab == destination ? teal : Colors.transparent,
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => navigate(destination),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                child: Text(
                  destination.label,
                  style: type(
                    13,
                    color: tab == destination ? white : muted,
                    weight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _roundButton({
    required String tooltip,
    required Widget icon,
    required VoidCallback onPressed,
    required double size,
  }) => Tooltip(
    message: tooltip,
    child: Material(
      color: white,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: SizedBox.square(
          dimension: size,
          child: Center(child: icon),
        ),
      ),
    ),
  );

  Widget _header(double width) {
    final tabs = width >= _tabsMinWidth;
    final button = width < 700 ? 44.0 : 50.0;
    const gap = SizedBox(width: 10);
    return ColoredBox(
      color: canvas,
      child: framed(
        Padding(
          padding: EdgeInsets.only(top: width < 700 ? 12 : 20, bottom: 4),
          child: SizedBox(
            height: button + 2,
            child: Row(
              children: [
                _brand(width),
                if (tabs) ...[const SizedBox(width: 12), _tabs()],
                if (width >= headerSearchMinWidth)
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: SizedBox(
                        width: 230,
                        height: button,
                        child: TextField(
                          controller: search,
                          style: type(13),
                          onChanged: (_) => navigate(
                            WorkspaceTab.employees,
                            keepSearch: true,
                          ),
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: white,
                            prefixIcon: const Padding(
                              padding: EdgeInsets.only(left: 6),
                              child: Icon(Icons.search, size: 19, color: muted),
                            ),
                            prefixIconConstraints: BoxConstraints(
                              minWidth: 40,
                              minHeight: button,
                            ),
                            hintText: 'Search employees',
                            hintStyle: type(13, color: faint),
                            contentPadding: EdgeInsets.zero,
                            enabledBorder: const OutlineInputBorder(
                              borderRadius: BorderRadius.all(
                                Radius.circular(99),
                              ),
                              borderSide: BorderSide.none,
                            ),
                            focusedBorder: const OutlineInputBorder(
                              borderRadius: BorderRadius.all(
                                Radius.circular(99),
                              ),
                              borderSide: BorderSide(color: teal, width: 1.6),
                            ),
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  const Spacer(),
                gap,
                if (!tabs) ...[
                  PopupMenuButton<WorkspaceTab>(
                    tooltip: 'Navigate',
                    onSelected: navigate,
                    itemBuilder: (_) => [
                      for (final item in WorkspaceTab.values)
                        PopupMenuItem(
                          value: item,
                          child: Row(
                            children: [
                              Icon(
                                item.icon,
                                color: item == tab ? teal : muted,
                                size: 19,
                              ),
                              const SizedBox(width: 10),
                              Text(item.label),
                            ],
                          ),
                        ),
                    ],
                    child: Container(
                      height: button,
                      padding: EdgeInsets.symmetric(
                        horizontal: width < 700 ? 12 : 16,
                      ),
                      decoration: const ShapeDecoration(
                        color: white,
                        shape: StadiumBorder(),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.menu_rounded, color: ink, size: 20),
                          if (width >= 700) ...[
                            const SizedBox(width: 8),
                            Text(
                              tab.label,
                              style: type(13, weight: FontWeight.w600),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  gap,
                ],
                if (width >= 930) ...[
                  _roundButton(
                    tooltip: 'Device status',
                    size: button,
                    onPressed: () => navigate(WorkspaceTab.devices),
                    icon: const Icon(Icons.sensors, color: ink, size: 21),
                  ),
                  gap,
                ],
                if (width >= 480) ...[
                  _roundButton(
                    tooltip: 'Open attendance display',
                    size: button,
                    onPressed: openDisplay,
                    icon: const Icon(Icons.tv_outlined, color: ink, size: 21),
                  ),
                  gap,
                ],
                _roundButton(
                  tooltip: 'Workspace settings',
                  size: button,
                  onPressed: () => navigate(WorkspaceTab.settings),
                  icon: CircleAvatar(
                    radius: button * .34,
                    backgroundColor: teal,
                    child: Text(
                      'AD',
                      style: type(11, color: white, weight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        width,
      ),
    );
  }

  Widget _departmentSelect() => _select<String?>(
    value: department,
    icon: Icons.apartment_outlined,
    options: [
      const (null, 'All departments'),
      for (final name in store.departments) (name, name),
    ],
    onChanged: (value) => setState(() => department = value),
  );

  Widget _select<T>({
    required T value,
    required List<(T, String)> options,
    required ValueChanged<T?> onChanged,
    required IconData icon,
  }) => Container(
    height: 42,
    padding: const EdgeInsets.only(left: 14, right: 10),
    decoration: const ShapeDecoration(
      color: white,
      shape: StadiumBorder(side: BorderSide(color: Color(0xffe2e6ec))),
    ),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<T>(
        value: value,
        hint: Text(options.first.$2),
        dropdownColor: white,
        icon: const Icon(
          Icons.keyboard_arrow_down_rounded,
          size: 18,
          color: muted,
        ),
        style: type(12.5, weight: FontWeight.w600),
        borderRadius: BorderRadius.circular(16),
        onChanged: onChanged,
        items: [
          for (final option in options)
            DropdownMenuItem(
              value: option.$1,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 16, color: muted),
                  const SizedBox(width: 7),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 145),
                    child: Text(option.$2, overflow: TextOverflow.ellipsis),
                  ),
                  const SizedBox(width: 8),
                ],
              ),
            ),
        ],
      ),
    ),
  );

  Widget _overview(double width, List<Employee> people) {
    final today = dayOf(DateTime.now());
    final stats = people.map((person) => store.workDay(person, today)).toList();
    final checkedIn = stats
        .where(
          (row) =>
              row.firstIn != null ||
              row.status == DayStatus.present ||
              row.status == DayStatus.late,
        )
        .length;
    final late = stats.where((row) => row.status == DayStatus.late).length;
    final absent = stats.where((row) => row.status == DayStatus.absent).length;
    final current = stats.where((row) => row.openSince != null).length;
    final metrics = [
      MetricCard(
        label: 'Total employees',
        value: '${people.length}',
        caption:
            '${people.map((person) => person.department).toSet().length} departments',
        icon: Icons.groups_2_outlined,
        color: const Color(0xff526cd1),
        onTap: () => navigate(WorkspaceTab.employees),
      ),
      MetricCard(
        label: 'Checked in',
        value: '$checkedIn',
        caption: '$current currently on site',
        icon: Icons.login_rounded,
        color: teal,
        featured: true,
        onTap: () =>
            navigate(WorkspaceTab.attendance, filter: DayStatus.present),
      ),
      MetricCard(
        label: 'Absent today',
        value: '$absent',
        caption: 'Scheduled without a check-in',
        icon: Icons.person_off_outlined,
        color: const Color(0xffbd586b),
        onTap: () =>
            navigate(WorkspaceTab.attendance, filter: DayStatus.absent),
      ),
      MetricCard(
        label: 'Late arrivals',
        value: '$late',
        caption: 'After the ${store.graceMinutes}-minute grace period',
        icon: Icons.schedule_rounded,
        color: const Color(0xffac7624),
        onTap: () => navigate(WorkspaceTab.attendance, filter: DayStatus.late),
      ),
    ];
    // Every date in the range, so quiet days show as zero rather than vanish.
    final chartDates = [
      for (var offset = range - 1; offset >= 0; offset--)
        shiftDay(today, -offset),
    ];
    final counts = [
      for (final date in chartDates)
        people
            .where((person) => store.workDay(person, date).firstIn != null)
            .length,
    ];
    final trend = Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PanelTitle(
            'Attendance trend',
            'Daily check-ins, last $range days',
            icon: Icons.show_chart_rounded,
            trailing: width < 470 ? null : const Tag('Check-ins', dot: true),
          ),
          const SizedBox(height: 13),
          AttendanceChart(
            labels: chartDates.map(shortDate).toList(),
            dates: chartDates
                .map(DateFormat('EEE, d MMM yyyy').format)
                .toList(),
            values: counts,
            offDays: [
              for (final date in chartDates)
                store.sharedDayOffReason(people, date),
            ],
          ),
        ],
      ),
    );
    final breakdown = DepartmentPanel(people: people);
    final definedIds = people.map((person) => person.id).toSet();
    final recent = store.latestPunches(
      4,
      where: (punch) => definedIds.contains(punch.id),
    );
    final payroll = people
        .map((person) => store.payroll(person, today))
        .toList();
    final projected = payroll.fold<double>(0, (sum, row) => sum + row.gross);

    return framed(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 26),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Tag(
                DateFormat('EEEE, d MMM yyyy').format(today),
                icon: Icons.calendar_today_outlined,
                background: white,
                foreground: muted,
              ),
              const Tag('Local workspace', dot: true),
            ],
          ),
          const SizedBox(height: 14),
          if (width >= 1060)
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: _intro()),
                _filters(),
              ],
            )
          else ...[
            _intro(),
            const SizedBox(height: 18),
            _filters(),
          ],
          const SizedBox(height: 24),
          LayoutBuilder(
            builder: (context, limits) {
              final columns = width >= 790 ? 4 : 2;
              const spacing = 16.0;
              final cardWidth =
                  (limits.maxWidth - (columns - 1) * spacing) / columns;
              return Wrap(
                spacing: spacing,
                runSpacing: 14,
                children: [
                  for (final metric in metrics)
                    SizedBox(
                      width: cardWidth,
                      height: width < 480 ? 148 : 136,
                      child: metric,
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 20),
          _clockInStation(),
          const SizedBox(height: 20),
          _panelPair(width, trend, breakdown),
          const SizedBox(height: 20),
          _panelPair(
            width,
            ActivityPanel(
              punches: recent,
              store: store,
              onOpen: () => navigate(WorkspaceTab.attendance),
            ),
            Surface(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PanelTitle(
                    'Payroll snapshot',
                    DateFormat('MMMM yyyy').format(today),
                    icon: Icons.account_balance_wallet_outlined,
                    trailing: const Tag(
                      'Estimate',
                      background: chip,
                      foreground: muted,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    money(projected),
                    style: type(28, weight: FontWeight.w700, tracking: -.8),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    'Gross pay accrued · ${payroll.where((row) => row.gross > 0).length} employees',
                    style: type(12.5, color: muted),
                  ),
                  const SizedBox(height: 18),
                  OutlinedButton.icon(
                    onPressed: () {
                      selectedMonth = DateTime(today.year, today.month);
                      navigate(WorkspaceTab.payroll);
                    },
                    icon: const Icon(Icons.arrow_forward, size: 15),
                    label: const Text('View payroll'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 28),
        ],
      ),
      width,
    );
  }

  Widget _intro() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        'Workforce overview',
        style: type(34, weight: FontWeight.w700, tracking: -1.1, height: 1.08),
      ),
      const SizedBox(height: 8),
      Text(
        'Track employee attendance, working hours and payroll.',
        style: type(14, color: muted, height: 1.35),
      ),
    ],
  );

  Widget _filters() => Wrap(
    spacing: 8,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      _departmentSelect(),
      _select<int>(
        value: range,
        icon: Icons.date_range_outlined,
        options: const [
          (7, 'Last 7 days'),
          (14, 'Last 14 days'),
          (30, 'Last 30 days'),
        ],
        onChanged: (value) {
          if (value != null) setState(() => range = value);
        },
      ),
      FilledButton.icon(
        onPressed: editEmployee,
        icon: const Icon(Icons.add, size: 18),
        label: const Text('Add employee'),
      ),
    ],
  );

  Widget _panelPair(double width, Widget left, Widget right) => width >= 910
      ? Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 7, child: left),
            const SizedBox(width: 17),
            Expanded(flex: 4, child: right),
          ],
        )
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [left, const SizedBox(height: 16), right],
        );

  Widget _clockInStation({bool viewingHistory = false}) => displayOpen
      ? const SizedBox.shrink()
      : FingerprintStation(
          key: clockInKey,
          store: store,
          clockInPage: true,
          viewingHistory: viewingHistory,
          onOpenDisplay: openDisplay,
        );

  Widget _pages(double width, List<Employee> people) {
    final today = dayOf(DateTime.now());
    final Widget page = switch (tab) {
      WorkspaceTab.employees => EmployeesPage(
        people: people,
        onReport: (employee) => viewEmployeeReport(employee, today),
        onEdit: editEmployee,
        onAdd: editEmployee,
        filter: _departmentSelect(),
        search: search,
        onSearch: () => setState(() {}),
      ),
      WorkspaceTab.attendance => AttendancePage(
        store: store,
        people: people,
        day: selectedDay ?? today,
        onReport: (employee) =>
            viewEmployeeReport(employee, selectedDay ?? today),
        filter: _departmentSelect(),
        status: statusFilter,
        onStatus: (status) => setState(() => statusFilter = status),
        onDay: (day) => setState(() => selectedDay = day == today ? null : day),
        scanner: _clockInStation(
          viewingHistory: selectedDay != null && selectedDay != today,
        ),
      ),
      WorkspaceTab.payroll => PayrollPage(
        store: store,
        people: people,
        month: selectedMonth,
        onReport: (employee) => viewEmployeeReport(employee, selectedMonth),
        filter: _departmentSelect(),
        onMonth: (month) => setState(() => selectedMonth = month),
      ),
      WorkspaceTab.leave => LeavePage(store: store, notice: notice),
      WorkspaceTab.devices => DevicesPage(
        store: store,
        notice: notice,
        onRegister: (id) => _employeeForm(deviceId: id),
      ),
      WorkspaceTab.settings => SettingsPage(store: store, notice: notice),
      WorkspaceTab.overview => const SizedBox.shrink(),
    };
    return framed(
      Padding(padding: const EdgeInsets.symmetric(vertical: 26), child: page),
      width,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) => LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        if (department != null && !store.departments.contains(department)) {
          department = null;
        }
        final people = store.employees
            .where(
              (employee) =>
                  department == null || employee.department == department,
            )
            .toList();
        return Scaffold(
          body: Column(
            children: [
              _header(width),
              Expanded(
                child: Scrollbar(
                  controller: scroll,
                  child: SingleChildScrollView(
                    controller: scroll,
                    child: tab == WorkspaceTab.overview
                        ? _overview(width, people)
                        : _pages(width, people),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}
