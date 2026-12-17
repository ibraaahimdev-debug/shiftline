import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'brand.dart';
import 'workforce.dart';

class EmployeeReport {
  EmployeeReport(
    Workforce store,
    this.employee,
    this.month, {
    DateTime? through,
  }) : graceMinutes = store.graceMinutes {
    final start = DateTime(month.year, month.month);
    final nextMonth = DateTime(month.year, month.month + 1);
    final cutoff = through ?? DateTime.now();
    final tomorrow = shiftDay(cutoff, 1);
    final end = tomorrow.isBefore(nextMonth) ? tomorrow : nextMonth;
    final startDate = dayOf(employee.startDate);
    attendance = [
      for (var day = start; day.isBefore(end); day = shiftDay(day, 1))
        if (!day.isBefore(startDate)) (day, store.workDay(employee, day)),
    ];
    punches = store.punchesFor(employee.id, start, end).toList();
    pay = store.payroll(employee, month, through: cutoff);
  }

  final Employee employee;
  final DateTime month;
  final int graceMinutes;
  late final List<(DateTime, WorkDay)> attendance;
  late final List<Punch> punches;
  late final PayLine pay;

  String get period => DateFormat('MMMM yyyy').format(month);

  String get fileName => _fileName('salary');
  String get attendanceFileName => _fileName('attendance');

  String _fileName(String kind) {
    final id = employee.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return '$brandFilePrefix-$kind-$id-${DateFormat('yyyy-MM').format(month)}.pdf';
  }

  List<(String, String)> get metrics {
    final late = attendance.where((day) => day.$2.status == DayStatus.late);
    final present = attendance.where(
      (day) => day.$2.status == DayStatus.present,
    );
    final absent = attendance.where((day) => day.$2.status == DayStatus.absent);
    return [
      (
        pay.checkout == null
            ? 'Estimated gross pay'
            : 'Salary recorded as paid',
        money(pay.gross),
      ),
      ('Completed hours', hours(pay.workedHours)),
      ('Worked days', '${pay.days}'),
      ('Present days', '${present.length + late.length}'),
      ('Late arrivals', '${late.length}'),
      ('Absent days', '${absent.length}'),
      ('Paid leave days', '${pay.paidLeaveDays}'),
      if (pay.checkout case final SalaryCheckout checkout)
        (
          'Payment recorded',
          DateFormat('d MMM yyyy · h:mm a').format(checkout.recordedAt),
        ),
    ];
  }

  List<(String, String)> get details => [
    ('Designation', employee.designation),
    ('Department', employee.department),
    ('Device user ID', employee.id),
    ('Start date', DateFormat('d MMM yyyy').format(employee.startDate)),
    ('Pay basis and rate', '${employee.basis.label} · ${money(employee.rate)}'),
    (
      'Shift start and daily hours',
      '${clockTime(DateTime(2000).add(Duration(minutes: employee.shiftStart)))} · ${hours(employee.dailyHours)}',
    ),
  ];
}

String reportDate(DateTime date) => DateFormat('EEE, d MMM').format(date);
String reportPunchTime(DateTime time) => DateFormat('h:mm:ss a').format(time);

Future<({pw.ThemeData theme, pw.Font bold, pw.MemoryImage logo})>
_reportAssets() async {
  final logo = pw.MemoryImage(
    (await rootBundle.load(brandLogoAsset)).buffer.asUint8List(),
  );
  final regular = pw.Font.ttf(
    await rootBundle.load('assets/report_fonts/NotoSans-Regular.ttf'),
  );
  final arabic = pw.Font.ttf(
    await rootBundle.load('assets/report_fonts/NotoSansArabic-Regular.ttf'),
  );
  final bold = pw.Font.ttf(
    await rootBundle.load('assets/report_fonts/NotoSans-Bold.ttf'),
  );
  return (
    theme: pw.ThemeData.withFont(
      base: regular,
      bold: bold,
      fontFallback: [arabic],
    ),
    bold: bold,
    logo: logo,
  );
}

/// The logo beside the company name, for report headers.
pw.Widget _brandMark(pw.MemoryImage logo, pw.Widget name) => pw.Row(
  mainAxisSize: pw.MainAxisSize.min,
  crossAxisAlignment: pw.CrossAxisAlignment.center,
  children: [pw.Image(logo, height: 24), pw.SizedBox(width: 8), name],
);

pw.MemoryImage? _portrait(Employee employee) {
  final bytes = employee.photo;
  if (bytes == null) return null;
  try {
    return pw.MemoryImage(bytes);
  } on PdfException {
    return null;
  }
}

/// Simple line icons for the salary statement, drawn as SVG so they do not
/// depend on the app's icon font (which release builds trim to used glyphs).
const _icons = {
  'wallet':
      '<rect x="3" y="6" width="18" height="13" rx="2.5"/><path d="M3 10h18M16 14.5h2"/>',
  'clock': '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>',
  'calendar':
      '<rect x="4" y="5" width="16" height="15" rx="2.5"/><path d="M4 10h16M9 3v4M15 3v4"/>',
  'sun':
      '<circle cx="12" cy="12" r="4"/><path d="M12 3v2M12 19v2M3 12h2M19 12h2M5.6 5.6l1.4 1.4M17 17l1.4 1.4M5.6 18.4L7 17M17 7l1.4-1.4"/>',
  'arrow': '<path d="M7 17L17 7M9 7h8v8"/>',
  'check': '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
  'cross':
      '<circle cx="12" cy="12" r="8.5"/><path d="M9.2 9.2l5.6 5.6M14.8 9.2l-5.6 5.6"/>',
  'receipt':
      '<path d="M6 3h12v18l-3-2-3 2-3-2-3 2z"/><path d="M9 8h6M9 12h6"/>',
  'person':
      '<circle cx="12" cy="8.5" r="3.5"/><path d="M5 20c1-3.6 3.6-5.5 7-5.5s6 1.9 7 5.5"/>',
};

pw.Widget _icon(String name, PdfColor color, {double size = 12}) {
  final hex = color.toHex().substring(1, 7);
  return pw.SvgImage(
    svg:
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><g fill="none" stroke="#$hex" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">${_icons[name]}</g></svg>',
    width: size,
    height: size,
  );
}

Future<Uint8List> buildEmployeeReportPdf(EmployeeReport report) async {
  final (:theme, :bold, :logo) = await _reportAssets();
  final employee = report.employee;
  final pay = report.pay;
  final checkout = pay.checkout;
  final photo = _portrait(employee);

  const cream = PdfColor.fromInt(0xfff5f3ee);
  const forest = PdfColor.fromInt(0xff0f3a2b);
  const green = PdfColor.fromInt(0xff1f6b4f);
  const bright = PdfColor.fromInt(0xff3cc98b);
  const mint = PdfColor.fromInt(0xffe2f1e9);
  const mintInk = PdfColor.fromInt(0xffa9dcc4);
  const yellow = PdfColor.fromInt(0xfff2b440);
  const yellowSoft = PdfColor.fromInt(0xfffcf0d4);
  const yellowInk = PdfColor.fromInt(0xff7a5200);
  const red = PdfColor.fromInt(0xffe57a68);
  const redSoft = PdfColor.fromInt(0xfffbe6e2);
  const blue = PdfColor.fromInt(0xff7c9be0);
  const blueSoft = PdfColor.fromInt(0xffe6edfb);
  const ink = PdfColor.fromInt(0xff1b201d);
  const muted = PdfColor.fromInt(0xff6d726c);
  const line = PdfColor.fromInt(0xffeeece6);
  const chip = PdfColor.fromInt(0xfff1efe9);
  const white = PdfColors.white;
  const faintWhite = PdfColor(1, 1, 1, .45);

  pw.Text text(
    String value,
    double size, {
    PdfColor color = ink,
    bool strong = false,
    int lines = 1,
    pw.TextAlign? align,
  }) => pw.Text(
    value,
    maxLines: lines,
    overflow: pw.TextOverflow.clip,
    textAlign: align,
    style: pw.TextStyle(
      fontSize: size,
      font: strong ? bold : null,
      color: color,
    ),
  );

  pw.Widget pill(
    String label, {
    PdfColor background = chip,
    PdfColor color = ink,
    double size = 8.5,
  }) => pw.Container(
    padding: const pw.EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: pw.BoxDecoration(
      color: background,
      borderRadius: pw.BorderRadius.circular(size * .9),
    ),
    child: text(label, size, strong: true, color: color),
  );

  pw.Widget card(pw.Widget child, {PdfColor color = white}) => pw.Container(
    padding: const pw.EdgeInsets.all(14),
    decoration: pw.BoxDecoration(
      color: color,
      borderRadius: pw.BorderRadius.circular(16),
    ),
    child: child,
  );

  pw.Widget row(
    String icon,
    PdfColor tint,
    PdfColor soft,
    String label,
    String value, {
    String? note,
    bool last = false,
    PdfColor valueColor = ink,
  }) => pw.Container(
    padding: const pw.EdgeInsets.symmetric(vertical: 6.5),
    decoration: last
        ? null
        : const pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(color: line)),
          ),
    child: pw.Row(
      children: [
        pw.Container(
          width: 24,
          height: 24,
          alignment: pw.Alignment.center,
          decoration: pw.BoxDecoration(
            color: soft,
            borderRadius: pw.BorderRadius.circular(7),
          ),
          child: _icon(icon, tint),
        ),
        pw.SizedBox(width: 9),
        pw.Expanded(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              text(label, 10),
              if (note != null) text(note, 7.5, color: muted),
            ],
          ),
        ),
        pw.SizedBox(width: 6),
        text(value, 10.5, strong: true, color: valueColor),
      ],
    ),
  );

  // Every day of the month, with the status of those already reached.
  final statuses = {
    for (final (day, record) in report.attendance) day.day: record,
  };
  final lastDay = payrollMonthEnd(report.month).day;
  final days = [for (var day = 1; day <= lastDay; day++) day];
  (PdfColor, PdfColor)? dayColors(WorkDay? record) => switch (record?.status) {
    DayStatus.present => (bright, white),
    DayStatus.late => (yellow, ink),
    DayStatus.absent => (red, white),
    DayStatus.paidLeave => (blue, white),
    _ => null,
  };

  final present = report.attendance
      .where((day) => day.$2.status == DayStatus.present)
      .length;
  final late = report.attendance
      .where((day) => day.$2.status == DayStatus.late)
      .length;
  final absent = report.attendance
      .where((day) => day.$2.status == DayStatus.absent)
      .length;
  final scheduled = present + late + absent;
  final rate = scheduled == 0 ? null : (present + late) / scheduled;

  final dailyHours = {
    for (final (day, record) in report.attendance) day.day: record.minutes / 60,
  };
  final worked = dailyHours.values.where((value) => value > 0).toList();
  final tallest = [
    employee.dailyHours,
    ...dailyHours.values,
  ].reduce((a, b) => a > b ? a : b);
  final average = worked.isEmpty
      ? 0.0
      : worked.reduce((a, b) => a + b) / worked.length;
  final short = worked
      .where((value) => value < employee.dailyHours - 0.01)
      .length;
  const barArea = 64.0;

  final rateLabel = switch (employee.basis) {
    PayBasis.hourly => '${money(employee.rate)} / hour',
    PayBasis.daily => '${money(employee.rate)} / day',
    PayBasis.monthly => '${money(employee.rate)} / month',
  };

  final document = pw.Document(
    title: 'Salary statement - ${report.period}',
    author: brandName,
    theme: theme,
  );
  document.addPage(
    pw.Page(
      pageTheme: pw.PageTheme(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(32, 30, 32, 26),
        theme: theme,
        buildBackground: (_) =>
            pw.FullPage(ignoreMargins: true, child: pw.Container(color: cream)),
      ),
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          // Brand and period.
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              _brandMark(logo, text(brandName, 13, strong: true, color: green)),
              pill(
                'Salary statement · ${report.period}',
                background: white,
                color: ink,
              ),
            ],
          ),
          pw.SizedBox(height: 18),

          // Employee.
          pw.Row(
            children: [
              pw.ClipRRect(
                horizontalRadius: 14,
                verticalRadius: 14,
                child: photo == null
                    ? pw.Container(
                        width: 50,
                        height: 50,
                        alignment: pw.Alignment.center,
                        color: mint,
                        child: text(
                          employee.initials,
                          17,
                          strong: true,
                          color: green,
                        ),
                      )
                    : pw.Image(
                        photo,
                        width: 50,
                        height: 50,
                        fit: pw.BoxFit.cover,
                      ),
              ),
              pw.SizedBox(width: 13),
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    text(employee.name, 21, strong: true),
                    pw.SizedBox(height: 2),
                    text(
                      '${employee.designation} · ${employee.department}',
                      10.5,
                      color: muted,
                    ),
                  ],
                ),
              ),
              pw.SizedBox(width: 10),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  text('Employee ID', 8, color: muted),
                  pw.SizedBox(height: 2),
                  text(employee.id, 12, strong: true),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 16),

          // Amount and day strip.
          pw.Container(
            padding: const pw.EdgeInsets.fromLTRB(18, 16, 18, 14),
            decoration: pw.BoxDecoration(
              color: forest,
              borderRadius: pw.BorderRadius.circular(18),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          text(
                            checkout == null
                                ? 'Estimated salary for ${report.period}'
                                : 'Salary paid for ${report.period}',
                            10,
                            color: mintInk,
                          ),
                          pw.SizedBox(height: 3),
                          text(
                            money(pay.gross),
                            32,
                            strong: true,
                            color: white,
                          ),
                        ],
                      ),
                    ),
                    if (checkout == null)
                      pill('ESTIMATE', background: yellow, color: ink)
                    else
                      pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.end,
                        children: [
                          pill('PAID', background: bright, color: forest),
                          pw.SizedBox(height: 5),
                          text(
                            DateFormat(
                              'd MMM yyyy · h:mm a',
                            ).format(checkout.recordedAt),
                            8,
                            color: mintInk,
                          ),
                        ],
                      ),
                  ],
                ),
                pw.SizedBox(height: 14),
                pw.Row(
                  children: [
                    for (final day in days)
                      pw.Expanded(
                        child: pw.Center(
                          child: pw.Container(
                            width: 14,
                            height: 14,
                            alignment: pw.Alignment.center,
                            decoration: pw.BoxDecoration(
                              color: dayColors(statuses[day])?.$1,
                              shape: pw.BoxShape.circle,
                            ),
                            child: text(
                              '$day',
                              6.5,
                              strong: dayColors(statuses[day]) != null,
                              color: dayColors(statuses[day])?.$2 ?? faintWhite,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                pw.SizedBox(height: 10),
                pw.Row(
                  children: [
                    for (final (label, color) in const [
                      ('Present', bright),
                      ('Late', yellow),
                      ('Absent', red),
                      ('Paid leave', blue),
                    ]) ...[
                      pw.Container(
                        width: 6,
                        height: 6,
                        decoration: pw.BoxDecoration(
                          color: color,
                          shape: pw.BoxShape.circle,
                        ),
                      ),
                      pw.SizedBox(width: 4),
                      text(label, 7.5, color: mintInk),
                      pw.SizedBox(width: 12),
                    ],
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 12),

          // Daily hours.
          card(
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    text('Hours worked each day', 12, strong: true),
                    text(
                      worked.isEmpty ? 'No hours yet' : 'Avg ${hours(average)}',
                      9,
                      color: muted,
                    ),
                  ],
                ),
                pw.SizedBox(height: 10),
                pw.SizedBox(
                  height: barArea,
                  child: pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      for (final day in days)
                        pw.Expanded(
                          child: pw.Center(
                            child: pw.Container(
                              width: 9,
                              height: switch (dailyHours[day] ?? 0) {
                                <= 0 => 2.5,
                                final value =>
                                  (value / tallest * barArea)
                                      .clamp(4, barArea)
                                      .toDouble(),
                              },
                              decoration: pw.BoxDecoration(
                                color: switch (dailyHours[day] ?? 0) {
                                  <= 0 => line,
                                  final value
                                      when value < employee.dailyHours - 0.01 =>
                                    yellow,
                                  _ => green,
                                },
                                borderRadius: pw.BorderRadius.circular(3),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                pw.SizedBox(height: 4),
                pw.Row(
                  children: [
                    for (final day in days)
                      pw.Expanded(
                        child: text(
                          '$day',
                          6,
                          color: muted,
                          align: pw.TextAlign.center,
                        ),
                      ),
                  ],
                ),
                pw.SizedBox(height: 7),
                text(
                  short == 0
                      ? 'Every worked day met the ${hours(employee.dailyHours)} shift.'
                      : 'Yellow days fell short of the ${hours(employee.dailyHours)} shift ($short ${short == 1 ? 'day' : 'days'}).',
                  8,
                  color: muted,
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 12),

          // Pay and attendance lists.
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: card(
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                    children: [
                      text('PAY BREAKDOWN', 8, strong: true, color: muted),
                      pw.SizedBox(height: 4),
                      row(
                        'wallet',
                        green,
                        mint,
                        'Pay rate',
                        rateLabel,
                        note: '${employee.basis.label} basis',
                      ),
                      row(
                        'clock',
                        green,
                        mint,
                        'Completed hours',
                        hours(pay.workedHours),
                        note: 'Shift ${hours(employee.dailyHours)} a day',
                      ),
                      row(
                        'calendar',
                        green,
                        mint,
                        'Worked days',
                        '${pay.days}',
                      ),
                      row(
                        'sun',
                        blue,
                        blueSoft,
                        'Paid leave days',
                        '${pay.paidLeaveDays}',
                      ),
                      row(
                        'arrow',
                        white,
                        green,
                        'Gross pay',
                        money(pay.gross),
                        valueColor: green,
                        last: true,
                      ),
                    ],
                  ),
                ),
              ),
              pw.SizedBox(width: 12),
              pw.Expanded(
                child: card(
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                    children: [
                      text('ATTENDANCE', 8, strong: true, color: muted),
                      pw.SizedBox(height: 4),
                      row(
                        'check',
                        green,
                        mint,
                        'Present days',
                        '${present + late}',
                        note: 'Including late arrivals',
                      ),
                      row(
                        'clock',
                        yellowInk,
                        yellowSoft,
                        'Late arrivals',
                        '$late',
                        note:
                            'After the ${report.graceMinutes}-minute grace period',
                      ),
                      row('cross', red, redSoft, 'Absent days', '$absent'),
                      row(
                        'person',
                        green,
                        mint,
                        'Start date',
                        DateFormat('d MMM yyyy').format(employee.startDate),
                      ),
                      row(
                        'receipt',
                        checkout == null ? yellowInk : green,
                        checkout == null ? yellowSoft : mint,
                        'Payment',
                        checkout == null ? 'Not yet paid' : 'Recorded',
                        valueColor: checkout == null ? yellowInk : green,
                        last: true,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 12),

          // Attendance rate.
          pw.Container(
            padding: const pw.EdgeInsets.fromLTRB(14, 11, 14, 12),
            decoration: pw.BoxDecoration(
              color: rate == null || rate >= .8 ? mint : yellowSoft,
              borderRadius: pw.BorderRadius.circular(16),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                pw.Row(
                  children: [
                    _icon(
                      'check',
                      rate == null || rate >= .8 ? green : yellowInk,
                    ),
                    pw.SizedBox(width: 6),
                    text(
                      rate == null
                          ? 'No scheduled workdays yet this month'
                          : 'Attended ${(rate * 100).round()}% of scheduled workdays',
                      10.5,
                      strong: true,
                      color: rate == null || rate >= .8 ? forest : yellowInk,
                    ),
                  ],
                ),
                pw.SizedBox(height: 8),
                pw.Stack(
                  children: [
                    pw.Container(
                      height: 6,
                      decoration: pw.BoxDecoration(
                        color: white,
                        borderRadius: pw.BorderRadius.circular(3),
                      ),
                    ),
                    pw.LayoutBuilder(
                      builder: (_, constraints) => pw.Container(
                        width: (constraints?.maxWidth ?? 0) * (rate ?? 0),
                        height: 6,
                        decoration: pw.BoxDecoration(
                          color: rate == null || rate >= .8 ? green : yellow,
                          borderRadius: pw.BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          pw.Spacer(),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Expanded(
                child: text(
                  checkout == null
                      ? 'Estimated pay includes completed sessions and approved paid leave. Open check-ins are not counted until checkout.'
                      : 'Payroll totals were saved when the salary was recorded as paid.',
                  8,
                  color: muted,
                  lines: 2,
                ),
              ),
              pw.SizedBox(width: 16),
              text(
                'Generated ${DateFormat('d MMM yyyy').format(DateTime.now())}',
                8,
                color: muted,
              ),
            ],
          ),
        ],
      ),
    ),
  );
  return document.save();
}

Future<Uint8List> buildEmployeeAttendancePdf(EmployeeReport report) async {
  final (:theme, :bold, :logo) = await _reportAssets();
  const ink = PdfColor.fromInt(0xff172336);
  const teal = PdfColor.fromInt(0xff087b5a);
  const light = PdfColor.fromInt(0xfff0f4f6);
  const muted = PdfColor.fromInt(0xff52627a);
  final document = pw.Document(
    title: '$brandName attendance details - ${report.period}',
    author: brandName,
    theme: theme,
  );
  pw.Widget heading(String title) => pw.Padding(
    padding: const pw.EdgeInsets.only(top: 20, bottom: 8),
    child: pw.Text(
      title,
      style: pw.TextStyle(font: bold, fontSize: 13, color: ink),
    ),
  );
  pw.Widget table(List<String> headers, Iterable<List<String>> rows) =>
      pw.TableHelper.fromTextArray(
        headers: headers,
        data: rows.toList(),
        headerStyle: pw.TextStyle(
          font: bold,
          color: PdfColors.white,
          fontSize: 9,
        ),
        headerDecoration: const pw.BoxDecoration(color: ink),
        cellStyle: const pw.TextStyle(fontSize: 9),
        cellPadding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 6),
        oddRowDecoration: const pw.BoxDecoration(color: light),
        border: null,
      );
  document.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      maxPages: 20 + (report.punches.length / 12).ceil(),
      margin: const pw.EdgeInsets.all(34),
      header: (_) => pw.Container(
        padding: const pw.EdgeInsets.only(bottom: 8),
        margin: const pw.EdgeInsets.only(bottom: 12),
        decoration: const pw.BoxDecoration(
          border: pw.Border(bottom: pw.BorderSide(color: light, width: 2)),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            _brandMark(
              logo,
              pw.Text(
                brandName,
                style: pw.TextStyle(font: bold, color: teal, fontSize: 14),
              ),
            ),
            pw.Text(
              report.period,
              style: const pw.TextStyle(color: muted, fontSize: 9),
            ),
          ],
        ),
      ),
      footer: (context) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          '${context.pageNumber} / ${context.pagesCount}',
          style: const pw.TextStyle(fontSize: 8, color: muted),
        ),
      ),
      build: (_) => [
        pw.Text(
          'Employee attendance and payroll',
          style: const pw.TextStyle(fontSize: 11, color: muted),
        ),
        pw.SizedBox(height: 4),
        pw.Text(
          report.employee.name,
          style: const pw.TextStyle(fontSize: 24, color: ink),
        ),
        pw.SizedBox(height: 12),
        table([
          'Employee details',
          'Value',
        ], report.details.map((item) => [item.$1, item.$2])),
        heading('Monthly totals'),
        table([
          'Metric',
          'Value',
        ], report.metrics.map((item) => [item.$1, item.$2])),
        pw.SizedBox(height: 8),
        pw.Text(
          report.pay.checkout == null
              ? 'Estimated pay includes completed sessions and approved paid leave. Open check-ins are excluded from completed hours.'
              : 'Payroll totals were saved at checkout. The attendance log reflects the current punch records.',
          style: const pw.TextStyle(fontSize: 9, color: muted),
        ),
        heading('Daily attendance'),
        if (report.attendance.isEmpty)
          pw.Text('No attendance days for this period.')
        else
          table(
            ['Date', 'Status', 'First in', 'Last out', 'Hours', 'Punch review'],
            report.attendance.map((item) {
              final (day, record) = item;
              return [
                reportDate(day),
                record.status.label,
                record.firstIn == null ? '-' : clockTime(record.firstIn!),
                record.lastOut == null ? '-' : clockTime(record.lastOut!),
                hours(record.minutes / 60),
                record.review.isEmpty ? '-' : record.review,
              ];
            }),
          ),
        heading('Punch history (${report.punches.length})'),
        if (report.punches.isEmpty)
          pw.Text('No punches recorded for this period.')
        else
          table(
            ['Date', 'Time', 'Direction', 'Source'],
            report.punches.reversed.map(
              (punch) => [
                reportDate(punch.time),
                reportPunchTime(punch.time),
                punch.kind.label,
                punch.source,
              ],
            ),
          ),
      ],
    ),
  );
  return document.save();
}
