part of 'screens.dart';

class EmployeeReportDialog extends StatefulWidget {
  const EmployeeReportDialog({
    super.key,
    required this.store,
    required this.employeeId,
    required this.month,
    this.pickPhoto = _pickEmployeePhoto,
  });

  final Workforce store;
  final String employeeId;
  final DateTime month;
  final Future<Uint8List?> Function() pickPhoto;

  @override
  State<EmployeeReportDialog> createState() => _EmployeeReportDialogState();
}

class _EmployeeReportDialogState extends State<EmployeeReportDialog> {
  static const _railWidth = 222.0;
  static const _monthHeight = 67.0;
  static const _monthWidth = 152.0;

  late DateTime month = payrollMonth(widget.month);
  late final historyScroll = ScrollController(
    initialScrollOffset:
        _monthsSince(
          DateTime(month.year, month.month + 4),
          payrollMonth(DateTime.now()),
        ) *
        _monthHeight,
  );
  late final compactHistoryScroll = ScrollController(
    initialScrollOffset:
        _monthsSince(
          DateTime(month.year, month.month + 1),
          payrollMonth(DateTime.now()),
        ) *
        _monthWidth,
  );
  final reportScroll = ScrollController();
  bool showPunches = false;
  bool saving = false;
  bool recording = false;
  bool savingPhoto = false;
  String? photoError;
  String? exportError;
  String? checkoutError;

  @override
  void dispose() {
    historyScroll.dispose();
    compactHistoryScroll.dispose();
    reportScroll.dispose();
    super.dispose();
  }

  int _monthsSince(DateTime earlier, DateTime later) =>
      ((later.year - earlier.year) * 12 + later.month - earlier.month).clamp(
        0,
        120000,
      );

  void _selectMonth(DateTime value) {
    setState(() {
      month = value;
      exportError = null;
      checkoutError = null;
    });
    if (reportScroll.hasClients) reportScroll.jumpTo(0);
  }

  Future<void> _changePhoto() async {
    if (savingPhoto) return;
    setState(() {
      savingPhoto = true;
      photoError = null;
    });
    try {
      final photo = await widget.pickPhoto();
      if (photo != null && mounted) {
        await widget.store.saveEmployeePhoto(widget.employeeId, photo);
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => photoError = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => photoError = 'Could not save the employee photo.');
      }
    } finally {
      if (mounted) setState(() => savingPhoto = false);
    }
  }

  Future<void> _download(EmployeeReport report, {bool detailed = false}) async {
    setState(() {
      saving = true;
      exportError = null;
    });
    try {
      final bytes = detailed
          ? await buildEmployeeAttendancePdf(report)
          : await buildEmployeeReportPdf(report);
      if (!mounted) return;
      await FilePicker.saveFile(
        fileName: detailed ? report.attendanceFileName : report.fileName,
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: detailed
            ? 'Save attendance details'
            : 'Save salary statement',
        windowsOptions: const WindowsOptions(saveExtensions: ['pdf']),
        darwinOptions: const DarwinOptions(saveExtensions: ['pdf']),
        linuxOptions: const LinuxOptions(saveExtensions: ['pdf']),
      );
    } catch (_) {
      if (mounted) {
        setState(() => exportError = 'Could not save the PDF. Try again.');
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _reviewCheckout(EmployeeReport report) async {
    setState(() {
      recording = true;
      checkoutError = null;
    });
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Salary checkout'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${report.employee.name} · ${report.period}'),
              const SizedBox(height: 8),
              Text(
                money(report.pay.gross),
                style: type(26, weight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Text(
                '${hours(report.pay.workedHours)} worked · ${report.pay.paidLeaveDays} paid leave days',
              ),
              const SizedBox(height: 12),
              const Text(
                'Confirm after paying this amount. The payment is recorded on this computer.',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Record as paid'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await widget.store.recordSalaryCheckout(
        report.employee.id,
        report.month,
        reviewedGross: report.pay.gross,
      );
    } on FormatException catch (error) {
      if (mounted) setState(() => checkoutError = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => checkoutError = 'Could not save the salary checkout.');
      }
    } finally {
      if (mounted) setState(() => recording = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final employee = widget.store.employeeFor(widget.employeeId);
      if (employee == null) {
        return const AlertDialog(
          content: Text('Employee profile unavailable.'),
        );
      }
      final now = DateTime.now();
      final report = EmployeeReport(
        widget.store,
        employee,
        month,
        through: now,
      );
      return Dialog(
        backgroundColor: const Color(0xfff5f7fb),
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 1140,
          height: 780,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 760;
              final history = _history(employee, payrollMonth(now), wide: wide);
              final body = _reportBody(report, now);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(report, wide: wide),
                  if (photoError case final String error)
                    ColoredBox(
                      color: const Color(0xffffeef1),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 17,
                          vertical: 8,
                        ),
                        child: Text(
                          error,
                          style: type(12, color: const Color(0xffa33b52)),
                        ),
                      ),
                    ),
                  Expanded(
                    child: wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(width: _railWidth, child: history),
                              const VerticalDivider(width: 1),
                              Expanded(child: body),
                            ],
                          )
                        : Column(
                            children: [
                              SizedBox(height: 106, child: history),
                              const Divider(height: 1),
                              Expanded(child: body),
                            ],
                          ),
                  ),
                ],
              );
            },
          ),
        ),
      );
    },
  );

  Widget _header(EmployeeReport report, {required bool wide}) => ColoredBox(
    color: navy,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(17, 13, 10, 13),
      child: Row(
        children: [
          _editablePhoto(report.employee),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  report.employee.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: type(19, color: white, weight: FontWeight.w800),
                ),
                Text(
                  'Attendance and payroll',
                  style: type(12, color: const Color(0xffb5c5d8)),
                ),
              ],
            ),
          ),
          if (wide)
            OutlinedButton.icon(
              onPressed: saving ? null : () => _download(report),
              style: OutlinedButton.styleFrom(
                foregroundColor: white,
                side: const BorderSide(color: Color(0xff53667e)),
              ),
              icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
              label: Text(saving ? 'Preparing PDF…' : 'Download PDF'),
            )
          else
            IconButton(
              tooltip: 'Download PDF',
              onPressed: saving ? null : () => _download(report),
              icon: const Icon(Icons.picture_as_pdf_outlined, color: white),
            ),
          IconButton(
            tooltip: 'Close employee report',
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close, color: white),
          ),
        ],
      ),
    ),
  );

  Widget _editablePhoto(Employee employee) {
    final label = employee.photo == null
        ? 'Add employee photo'
        : 'Change employee photo';
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        enabled: !savingPhoto,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: savingPhoto ? null : _changePhoto,
          child: SizedBox.square(
            dimension: 54,
            child: Stack(
              alignment: Alignment.center,
              children: [
                ExcludeSemantics(child: PersonAvatar(employee, size: 54)),
                if (savingPhoto)
                  const SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: teal,
                    ),
                  )
                else
                  const Positioned(
                    bottom: 0,
                    right: 0,
                    child: CircleAvatar(
                      radius: 10,
                      backgroundColor: navy,
                      child: Icon(
                        Icons.photo_camera_outlined,
                        size: 12,
                        color: white,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _history(Employee employee, DateTime current, {required bool wide}) {
    final start = payrollMonth(employee.startDate);
    final first = widget.store.payrollHistoryStart(employee);
    final count = [
      6,
      _monthsSince(first, current) + 1,
      _monthsSince(month, current) + 1,
    ].reduce((a, b) => a > b ? a : b);
    return ColoredBox(
      color: white,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, wide ? 20 : 9, 10, wide ? 12 : 5),
            child: Text(
              'Month history',
              style: type(13, weight: FontWeight.w800),
            ),
          ),
          Expanded(
            child: ListView.builder(
              primary: false,
              controller: wide ? historyScroll : compactHistoryScroll,
              scrollDirection: wide ? Axis.vertical : Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: wide ? 10 : 8),
              itemExtent: wide ? _monthHeight : _monthWidth,
              itemCount: count,
              itemBuilder: (_, index) {
                final period = DateTime(current.year, current.month - index);
                final selected = period == month;
                final checkout = widget.store.salaryCheckoutFor(
                  employee.id,
                  period,
                );
                final label = checkout != null
                    ? 'Paid · ${money(checkout.gross)}'
                    : period.isBefore(start)
                    ? 'Before start date'
                    : index == 0
                    ? 'Current month'
                    : 'No checkout';
                return Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                  child: Material(
                    color: selected
                        ? const Color(0xffe5f4ef)
                        : const Color(0xfff5f7fb),
                    borderRadius: BorderRadius.circular(10),
                    child: InkWell(
                      key: ValueKey(
                        'payroll-month-${DateFormat('yyyy-MM').format(period)}',
                      ),
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => _selectMonth(period),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 6,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              DateFormat('MMMM yyyy').format(period),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: type(
                                12,
                                color: selected ? teal : ink,
                                weight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: type(11, color: muted),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _reportBody(EmployeeReport report, DateTime now) => CustomScrollView(
    controller: reportScroll,
    slivers: [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(17, 16, 17, 10),
        sliver: SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _salarySummary(report, now),
              if ((checkoutError ?? exportError) case final String error)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    error,
                    style: const TextStyle(color: Color(0xffa33b52)),
                  ),
                ),
              const SizedBox(height: 10),
              Card(
                margin: EdgeInsets.zero,
                elevation: 0,
                color: white,
                child: ExpansionTile(
                  title: Text(
                    'Employment details',
                    style: type(13, weight: FontWeight.w800),
                  ),
                  childrenPadding: const EdgeInsets.fromLTRB(15, 0, 15, 12),
                  children: [
                    _fieldGrid([
                      for (final (label, value) in report.details)
                        Text.rich(
                          TextSpan(
                            style: type(12),
                            children: [
                              TextSpan(
                                text: '$label  ',
                                style: type(12, color: muted),
                              ),
                              TextSpan(
                                text: value,
                                style: type(12, weight: FontWeight.w700),
                              ),
                            ],
                          ),
                        ),
                    ]),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => Navigator.pop(context, true),
                        icon: const Icon(Icons.edit_outlined, size: 16),
                        label: const Text('Edit profile'),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Daily attendance'),
                    selected: !showPunches,
                    onSelected: (_) => setState(() => showPunches = false),
                  ),
                  ChoiceChip(
                    label: Text('Punch history (${report.punches.length})'),
                    selected: showPunches,
                    onSelected: (_) => setState(() => showPunches = true),
                  ),
                  if (showPunches)
                    TextButton.icon(
                      onPressed: saving
                          ? null
                          : () => _download(report, detailed: true),
                      icon: const Icon(Icons.download_outlined, size: 16),
                      label: const Text('Download attendance details'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(17, 0, 17, 17),
        sliver: showPunches && report.punches.isNotEmpty
            ? SliverList.builder(
                itemCount: report.punches.length,
                itemBuilder: (context, index) {
                  final punch =
                      report.punches[report.punches.length - 1 - index];
                  return Card(
                    elevation: 0,
                    color: white,
                    child: ListTile(
                      leading: Icon(
                        punch.kind == PunchKind.entry
                            ? Icons.login
                            : Icons.logout,
                        color: teal,
                      ),
                      title: Text(
                        '${reportDate(punch.time)} · ${reportPunchTime(punch.time)}',
                      ),
                      subtitle: Text('${punch.kind.label} · ${punch.source}'),
                    ),
                  );
                },
              )
            : SliverToBoxAdapter(
                child: Surface(
                  padding: const EdgeInsets.all(8),
                  child: showPunches
                      ? const EmptyState('No punches recorded for this period.')
                      : _dailyAttendance(report),
                ),
              ),
      ),
    ],
  );

  Widget _salarySummary(EmployeeReport report, DateTime now) {
    final checkout = report.pay.checkout;
    final lastDay = payrollMonthEnd(report.month);
    final beforeMonthEnd = now.isBefore(lastDay);
    final started = !dayOf(report.employee.startDate).isAfter(lastDay);
    final ready =
        checkout == null && started && !beforeMonthEnd && report.pay.gross > 0;
    final label = checkout != null
        ? 'Recorded paid'
        : !started
        ? 'Before employment'
        : beforeMonthEnd
        ? 'Month in progress'
        : report.pay.gross > 0
        ? 'Ready to review'
        : 'No salary due';
    return Surface(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 5,
            children: [
              Text(report.period, style: type(16, weight: FontWeight.w800)),
              Tag(
                label,
                dot: true,
                background: ready || checkout != null ? mint : canvas,
                foreground: ready || checkout != null ? teal : muted,
              ),
            ],
          ),
          const SizedBox(height: 11),
          Text(
            money(report.pay.gross),
            style: type(31, weight: FontWeight.w800),
          ),
          const SizedBox(height: 2),
          Text(
            checkout != null
                ? 'Salary recorded as paid'
                : 'Estimated gross pay',
            style: type(12, color: muted),
          ),
          if (checkout != null || started) ...[
            const SizedBox(height: 12),
            if (checkout != null)
              Text(
                'Payment recorded ${DateFormat('d MMM yyyy · h:mm a').format(checkout.recordedAt)}',
                style: type(12, color: muted),
              )
            else if (beforeMonthEnd)
              Text(
                'Salary checkout opens ${longDate(lastDay)}.',
                style: type(12, color: muted),
              ),
            if (checkout == null && (beforeMonthEnd || ready))
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: ready && !recording
                      ? () => _reviewCheckout(report)
                      : null,
                  icon: const Icon(
                    Icons.account_balance_wallet_outlined,
                    size: 16,
                  ),
                  label: const Text('Review salary checkout'),
                ),
              ),
          ],
          const Divider(height: 24),
          Wrap(
            spacing: 22,
            runSpacing: 9,
            children: [
              for (final (label, value) in report.metrics.skip(1).take(6))
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(value, style: type(16, weight: FontWeight.w800)),
                    Text(label, style: type(11, color: muted)),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _dailyAttendance(EmployeeReport report) => report.attendance.isEmpty
      ? const EmptyState('No attendance days for this period.')
      : _table(
          ['Date', 'Status', 'First in', 'Last out', 'Hours', 'Punch review'],
          [
            for (final (date, record) in report.attendance.reversed)
              DataRow(
                cells: [
                  DataCell(Text(reportDate(date))),
                  DataCell(statusTag(record.status)),
                  DataCell(
                    Text(
                      record.firstIn == null ? '—' : clockTime(record.firstIn!),
                    ),
                  ),
                  DataCell(
                    Text(
                      record.lastOut == null ? '—' : clockTime(record.lastOut!),
                    ),
                  ),
                  DataCell(Text(hours(record.minutes / 60))),
                  DataCell(Text(record.review.isEmpty ? '—' : record.review)),
                ],
              ),
          ],
        );
}

class _MonthControl extends StatelessWidget {
  const _MonthControl({required this.month, required this.onMonth});

  final DateTime month;
  final ValueChanged<DateTime> onMonth;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final current = DateTime(now.year, now.month);
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: line),
        borderRadius: BorderRadius.circular(9),
        color: white,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Previous month',
            onPressed: () => onMonth(DateTime(month.year, month.month - 1)),
            icon: const Icon(Icons.chevron_left, size: 19),
          ),
          Text(
            DateFormat('MMMM yyyy').format(month),
            style: type(12, weight: FontWeight.w800),
          ),
          IconButton(
            tooltip: 'Next month',
            onPressed: month.isBefore(current)
                ? () => onMonth(DateTime(month.year, month.month + 1))
                : null,
            icon: const Icon(Icons.chevron_right, size: 19),
          ),
        ],
      ),
    );
  }
}
