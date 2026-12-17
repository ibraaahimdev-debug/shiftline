part of 'screens.dart';

class LeavePage extends StatefulWidget {
  const LeavePage({super.key, required this.store, required this.notice});

  final Workforce store;
  final ValueChanged<String> notice;

  @override
  State<LeavePage> createState() => _LeavePageState();
}

class _LeavePageState extends State<LeavePage> {
  LeaveStatus? filter;
  final updating = <int>{};

  Future<void> _update(PaidLeave leave, LeaveStatus status) async {
    setState(() => updating.add(leave.id));
    try {
      await widget.store.updateLeaveStatus(leave.id, status);
      if (mounted) widget.notice('Paid leave ${status.label.toLowerCase()}.');
    } catch (_) {
      if (mounted) widget.notice('Could not update the leave record.');
    } finally {
      if (mounted) setState(() => updating.remove(leave.id));
    }
  }

  Future<void> _openForm({required bool approved}) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _PaidLeaveDialog(store: widget.store, approved: approved),
    );
    if (saved != true || !mounted) return;
    setState(
      () => filter = approved ? LeaveStatus.approved : LeaveStatus.pending,
    );
    widget.notice(
      approved ? 'Paid leave recorded.' : 'Leave request submitted.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.store.leaveRecords
        .where((leave) => filter == null || leave.status == filter)
        .toList();
    final hasEmployees = widget.store.employees.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _pageHeader(
          'Leave',
          'Request or record paid leave. Approved dates are credited in payroll.',
          [
            OutlinedButton.icon(
              onPressed: hasEmployees ? () => _openForm(approved: false) : null,
              icon: const Icon(Icons.send_outlined, size: 17),
              label: const Text('Request paid leave'),
            ),
            FilledButton.icon(
              onPressed: hasEmployees ? () => _openForm(approved: true) : null,
              icon: const Icon(Icons.event_available_outlined, size: 17),
              label: const Text('Mark paid leave'),
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 7,
          children: [
            for (final option in <LeaveStatus?>[null, ...LeaveStatus.values])
              ChoiceChip(
                label: Text(option?.label ?? 'All leave'),
                selected: option == filter,
                onSelected: (_) => setState(() => filter = option),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Surface(
          child: rows.isEmpty
              ? EmptyState(
                  hasEmployees
                      ? 'No leave records match this filter.'
                      : 'Add an employee to record paid leave.',
                )
              : _table(
                  ['Employee', 'Dates', 'Note', 'Status', 'Actions'],
                  [
                    for (final leave in rows)
                      DataRow(
                        cells: [
                          DataCell(_employees(leave)),
                          DataCell(Text(_leaveDates(leave.dates))),
                          DataCell(
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 250),
                              child: Text(
                                leave.note.isEmpty ? '—' : leave.note,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            onTap: leave.note.isEmpty
                                ? null
                                : () => showDialog<void>(
                                    context: context,
                                    builder: (context) => AlertDialog(
                                      title: const Text('Leave note'),
                                      scrollable: true,
                                      content: Text(leave.note),
                                      actions: [
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.pop(context),
                                          child: const Text('Close'),
                                        ),
                                      ],
                                    ),
                                  ),
                          ),
                          DataCell(
                            Tag(
                              leave.status.label,
                              dot: true,
                              background: leave.status == LeaveStatus.approved
                                  ? mint
                                  : canvas,
                              foreground: leave.status == LeaveStatus.approved
                                  ? teal
                                  : muted,
                            ),
                          ),
                          DataCell(_actions(leave)),
                        ],
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _employees(PaidLeave leave) {
    final names = [
      for (final id in leave.employeeIds)
        widget.store.employeeFor(id)?.name ?? id,
    ];
    if (names.length == 1) return Text(names.single);
    return Tooltip(
      message: names.join(', '),
      child: Text('${names.length} employees'),
    );
  }

  Widget _actions(PaidLeave leave) {
    final busy = updating.contains(leave.id);
    return switch (leave.status) {
      LeaveStatus.pending => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            onPressed: busy ? null : () => _update(leave, LeaveStatus.declined),
            child: const Text('Decline'),
          ),
          FilledButton(
            onPressed: busy ? null : () => _update(leave, LeaveStatus.approved),
            child: const Text('Approve'),
          ),
        ],
      ),
      LeaveStatus.approved => TextButton(
        onPressed: busy ? null : () => _update(leave, LeaveStatus.cancelled),
        child: const Text('Cancel leave'),
      ),
      _ => const Text('—'),
    };
  }
}

String _leaveDates(DateTimeRange dates) {
  final format = DateFormat('d MMM yyyy');
  final start = format.format(dates.start);
  return dates.start == dates.end
      ? start
      : '$start – ${format.format(dates.end)}';
}

class _PaidLeaveDialog extends StatefulWidget {
  const _PaidLeaveDialog({required this.store, required this.approved});
  final Workforce store;
  final bool approved;

  @override
  State<_PaidLeaveDialog> createState() => _PaidLeaveDialogState();
}

class _PaidLeaveDialogState extends State<_PaidLeaveDialog> {
  final note = TextEditingController();
  String? employeeId;
  DateTimeRange? dates;
  bool everyone = false;
  bool saving = false;
  String? error;

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final range = dates;
    final id = employeeId;
    if (range == null || (!everyone && id == null)) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final ids = everyone
          ? widget.store.employees.map((employee) => employee.id).toSet()
          : {id!};
      await widget.store.addPaidLeave(
        employeeIds: ids,
        dates: range,
        note: note.text,
        approved: widget.approved,
      );
      if (mounted) Navigator.pop(context, true);
    } on FormatException catch (failure) {
      if (mounted) setState(() => error = failure.message);
    } catch (_) {
      if (mounted) setState(() => error = 'Could not save paid leave.');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final people = widget.store.employees.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    final range = dates;
    return AlertDialog(
      scrollable: true,
      title: Text(widget.approved ? 'Mark paid leave' : 'Request paid leave'),
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.approved)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Apply to all employees'),
                controlAffinity: ListTileControlAffinity.leading,
                value: everyone,
                onChanged: saving
                    ? null
                    : (value) => setState(() => everyone = value ?? false),
              ),
            if (!everyone)
              DropdownButtonFormField<String>(
                initialValue: employeeId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Employee'),
                items: [
                  for (final employee in people)
                    DropdownMenuItem(
                      value: employee.id,
                      child: Text(employee.name),
                    ),
                ],
                onChanged: saving
                    ? null
                    : (value) => setState(() => employeeId = value),
              ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: saving
                  ? null
                  : () async {
                      final picked = await showDateRangePicker(
                        context: context,
                        initialDateRange: dates,
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                      if (mounted && picked != null) {
                        setState(() => dates = picked);
                      }
                    },
              icon: const Icon(Icons.date_range_outlined, size: 18),
              label: Text(
                range == null ? 'Choose leave dates' : _leaveDates(range),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: note,
              enabled: !saving,
              maxLength: 300,
              maxLines: 2,
              decoration: const InputDecoration(labelText: 'Note (optional)'),
            ),
            Text(
              widget.approved
                  ? 'Scheduled workdays in this range receive full pay credit.'
                  : 'Your scheduled workdays receive full pay credit once this request is approved.',
              style: type(12, color: muted),
            ),
            if (error case final String message) ...[
              const SizedBox(height: 8),
              Text(
                message,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed:
              saving || range == null || (!everyone && employeeId == null)
              ? null
              : _submit,
          child: Text(widget.approved ? 'Save paid leave' : 'Submit request'),
        ),
      ],
    );
  }
}
