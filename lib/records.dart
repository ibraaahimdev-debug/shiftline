part of 'screens.dart';

class EmployeesPage extends StatelessWidget {
  const EmployeesPage({
    super.key,
    required this.people,
    required this.onReport,
    required this.onEdit,
    required this.onAdd,
    required this.filter,
    required this.search,
    required this.onSearch,
  });
  final List<Employee> people;
  final ValueChanged<Employee> onEdit, onReport;
  final VoidCallback onAdd, onSearch;
  final Widget filter;
  final TextEditingController search;

  @override
  Widget build(BuildContext context) {
    final query = search.text.trim().toLowerCase();
    final matches =
        people
            .where(
              (person) => [
                person.name,
                person.email,
                person.department,
                person.id,
                person.designation,
              ].any((value) => value.toLowerCase().contains(query)),
            )
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _pageHeader(
          'Employees',
          'Register staff and manage their attendance and pay settings.',
          [
            if (MediaQuery.sizeOf(context).width < headerSearchMinWidth)
              SizedBox(
                width: 195,
                child: TextField(
                  controller: search,
                  onChanged: (_) => onSearch(),
                  decoration: const InputDecoration(
                    hintText: 'Search employees',
                    prefixIcon: Icon(Icons.search, size: 18),
                  ),
                ),
              ),
            filter,
            FilledButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add, size: 17),
              label: const Text('Add employee'),
            ),
          ],
        ),
        Surface(
          child: matches.isEmpty
              ? const EmptyState('No employees match the current filters.')
              : _table(
                  [
                    'Employee',
                    'Department',
                    'Email',
                    'Device user ID',
                    'Enrolled fingers',
                    'Pay basis',
                    '',
                  ],
                  [
                    for (final employee in matches)
                      DataRow(
                        onSelectChanged: (_) => onReport(employee),
                        cells: [
                          DataCell(_person(employee)),
                          DataCell(Text(employee.department)),
                          DataCell(Text(employee.email)),
                          DataCell(Text(employee.id)),
                          DataCell(
                            Text(
                              employee.fingerprints.isEmpty
                                  ? 'None'
                                  : [
                                      for (
                                        var index = 0;
                                        index < employee.fingerprints.length;
                                        index++
                                      )
                                        employee.fingerprintLabel(index),
                                    ].join(' / '),
                            ),
                          ),
                          DataCell(Text(employee.basis.label)),
                          DataCell(
                            IconButton(
                              tooltip: 'Edit ${employee.name}',
                              onPressed: () => onEdit(employee),
                              icon: const Icon(Icons.edit_outlined, size: 18),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

class AttendancePage extends StatelessWidget {
  const AttendancePage({
    super.key,
    required this.store,
    required this.people,
    required this.onReport,
    required this.day,
    required this.onDay,
    required this.filter,
    required this.status,
    required this.onStatus,
    required this.scanner,
  });
  final Workforce store;
  final List<Employee> people;
  final ValueChanged<Employee> onReport;
  final DateTime day;
  final ValueChanged<DateTime> onDay;
  final Widget filter;
  final DayStatus? status;
  final ValueChanged<DayStatus?> onStatus;
  final Widget scanner;

  @override
  Widget build(BuildContext context) {
    final rows =
        people
            .map((person) => (person, store.workDay(person, day)))
            .where(
              (row) =>
                  status == null ||
                  (status == DayStatus.present
                      ? row.$2.firstIn != null
                      : row.$2.status == status),
            )
            .toList()
          ..sort((a, b) => a.$1.name.compareTo(b.$1.name));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _pageHeader(
          'Attendance',
          'Review check-ins, completed hours and missing punches.',
          [
            filter,
            OutlinedButton.icon(
              onPressed: () async {
                final date = await showDatePicker(
                  context: context,
                  initialDate: day,
                  firstDate: DateTime(2000),
                  lastDate: dayOf(DateTime.now()),
                );
                if (date != null) onDay(date);
              },
              icon: const Icon(Icons.calendar_today_outlined, size: 16),
              label: Text(longDate(day)),
            ),
          ],
        ),
        scanner,
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.only(bottom: 13),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final option in <DayStatus?>[null, ...DayStatus.values])
                ChoiceChip(
                  label: Text(
                    option == DayStatus.present
                        ? 'Checked in'
                        : option?.label ?? 'All statuses',
                  ),
                  selected: status == option,
                  onSelected: (_) => onStatus(option),
                ),
            ],
          ),
        ),
        Surface(
          child: rows.isEmpty
              ? const EmptyState('No attendance matches the selected filters.')
              : _table(
                  [
                    'Employee',
                    'Status',
                    'First in',
                    'Last out',
                    'Worked hours',
                    'Punch review',
                  ],
                  [
                    for (final (person, record) in rows)
                      DataRow(
                        onSelectChanged: (_) => onReport(person),
                        cells: [
                          DataCell(_person(person)),
                          DataCell(statusTag(record.status)),
                          DataCell(
                            Text(
                              record.firstIn == null
                                  ? '—'
                                  : clockTime(record.firstIn!),
                            ),
                          ),
                          DataCell(
                            Text(
                              record.lastOut == null
                                  ? '—'
                                  : clockTime(record.lastOut!),
                            ),
                          ),
                          DataCell(Text(hours(record.minutes / 60))),
                          DataCell(
                            Text(record.review.isEmpty ? '—' : record.review),
                          ),
                        ],
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

class PayrollPage extends StatelessWidget {
  const PayrollPage({
    super.key,
    required this.store,
    required this.people,
    required this.onReport,
    required this.month,
    required this.onMonth,
    required this.filter,
  });
  final Workforce store;
  final List<Employee> people;
  final ValueChanged<Employee> onReport;
  final DateTime month;
  final ValueChanged<DateTime> onMonth;
  final Widget filter;

  Future<void> _export(BuildContext context, List<PayLine> rows) async {
    String exportText(String value) =>
        RegExp(r'^[\s]*[=+\-@]').hasMatch(value) ? "'$value" : value;
    final csv = const ListToCsvConverter().convert([
      [
        'Employee',
        'Department',
        'Device user ID',
        'Pay basis',
        'Worked days',
        'Worked hours',
        'Gross pay PKR',
        'Paid leave days',
        'Salary status',
        'Payment recorded at',
      ],
      for (final row in rows)
        [
          exportText(row.employee.name),
          exportText(row.employee.department),
          exportText(row.employee.id),
          row.employee.basis.label,
          row.days,
          row.workedHours.toStringAsFixed(2),
          row.gross.toStringAsFixed(2),
          row.paidLeaveDays,
          row.checkout == null ? 'Estimated' : 'Recorded paid',
          row.checkout?.recordedAt.toIso8601String() ?? '',
        ],
    ]);
    try {
      await FilePicker.saveFile(
        fileName:
            '$brandFilePrefix-payroll-${DateFormat('yyyy-MM').format(month)}.csv',
        bytes: utf8.encode(csv),
      );
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not export the payroll file.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = people.map((person) => store.payroll(person, month)).toList()
      ..sort((a, b) => a.employee.name.compareTo(b.employee.name));
    final gross = rows.fold<double>(0, (sum, row) => sum + row.gross);
    final worked = rows.fold<double>(0, (sum, row) => sum + row.workedHours);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _pageHeader(
          'Payroll',
          'Review monthly payroll and open an employee to record salary payment.',
          [
            filter,
            _MonthControl(month: month, onMonth: onMonth),
            FilledButton.icon(
              onPressed: rows.isEmpty ? null : () => _export(context, rows),
              icon: const Icon(Icons.file_download_outlined, size: 17),
              label: const Text('Export CSV'),
            ),
          ],
        ),
        _fieldGrid([
          Surface(child: PanelTitle(money(gross), 'Monthly gross pay')),
          Surface(child: PanelTitle(hours(worked), 'Completed working hours')),
        ]),
        const SizedBox(height: 15),
        Surface(
          child: rows.isEmpty
              ? const EmptyState('Register employees to calculate payroll.')
              : _table(
                  [
                    'Employee',
                    'Pay basis',
                    'Rate',
                    'Worked days',
                    'Worked hours',
                    'Paid leave days',
                    'Gross pay',
                    'Salary status',
                  ],
                  [
                    for (final row in rows)
                      DataRow(
                        onSelectChanged: (_) => onReport(row.employee),
                        cells: [
                          DataCell(_person(row.employee)),
                          DataCell(Text(row.employee.basis.label)),
                          DataCell(Text(money(row.employee.rate))),
                          DataCell(Text('${row.days}')),
                          DataCell(Text(hours(row.workedHours))),
                          DataCell(Text('${row.paidLeaveDays}')),
                          DataCell(
                            Text(
                              money(row.gross),
                              style: type(
                                13,
                                color: teal,
                                weight: FontWeight.w800,
                              ),
                            ),
                          ),
                          DataCell(
                            row.checkout == null
                                ? const Text('Estimated')
                                : const Tag('Recorded paid', dot: true),
                          ),
                        ],
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 13),
        Text(
          'Approved paid leave gives full pay credit for each scheduled workday. '
          'Hours worked on the same date count toward that credit. '
          'Daily and monthly pay are prorated by expected hours on other workdays.',
          style: type(12, color: muted, height: 1.45),
        ),
      ],
    );
  }
}
