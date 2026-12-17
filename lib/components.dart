import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'brand.dart';
import 'workforce.dart';

export 'brand.dart';

const navy = Color(0xff131d2b);
const ink = Color(0xff111827);
const muted = Color(0xff6b7280);
const faint = Color(0xff9aa1ad);
const canvas = Color(0xffeceff3);
const chip = Color(0xfff2f4f7);
const line = Color(0xffeef0f3);
const green = Color(0xff3cc98b);
const teal = Color(0xff046344);
const tealLight = Color(0xff35a77a);
const mint = Color(0xffdcf5e9);
const white = Colors.white;

/// The soft shadow under every white card.
const cardShadow = [
  BoxShadow(color: Color(0x0d111827), blurRadius: 30, offset: Offset(0, 10)),
];

/// The green gradient of highlighted cards.
const brandGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [teal, tealLight],
);

/// Below this window width the top bar has no room for the employee search,
/// so the Employees page shows its own search field instead.
const headerSearchMinWidth = 1320.0;

/// The company logo on a white rounded tile, so its white background reads as
/// part of the mark on dark headers.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.size = 40});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    padding: EdgeInsets.all(size * .08),
    decoration: BoxDecoration(
      color: white,
      borderRadius: BorderRadius.circular(size * .22),
    ),
    child: Image.asset(
      brandLogoAsset,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      semanticLabel: '$brandName logo',
    ),
  );
}

TextStyle type(
  double size, {
  Color color = ink,
  FontWeight weight = FontWeight.w500,
  double? tracking,
  double? height,
}) => TextStyle(
  fontSize: size,
  color: color,
  fontWeight: weight,
  letterSpacing: tracking,
  height: height,
);

class Surface extends StatelessWidget {
  const Surface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(24),
  });
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: white,
      borderRadius: BorderRadius.circular(24),
      boxShadow: cardShadow,
    ),
    child: child,
  );
}

class Tag extends StatelessWidget {
  const Tag(
    this.label, {
    super.key,
    this.background = mint,
    this.foreground = teal,
    this.icon,
    this.dot = false,
  });
  final String label;
  final Color background, foreground;
  final IconData? icon;
  final bool dot;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(99),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (dot) ...[
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: foreground,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
        ],
        if (icon != null) ...[
          Icon(icon, size: 13, color: foreground),
          const SizedBox(width: 5),
        ],
        Text(
          label,
          style: type(11.5, color: foreground, weight: FontWeight.w600),
        ),
      ],
    ),
  );
}

class PersonAvatar extends StatelessWidget {
  const PersonAvatar(this.employee, {super.key, this.size = 34});
  final Employee employee;
  final double size;
  @override
  Widget build(BuildContext context) {
    const palette = [
      (Color(0xffe4f5ee), Color(0xff237557)),
      (Color(0xffeeeafd), Color(0xff694f9b)),
      (Color(0xffe4eefc), Color(0xff3b5b9b)),
      (Color(0xfffbefdf), Color(0xff8c612c)),
      (Color(0xfffbe8ef), Color(0xffa34a69)),
    ];
    final index = employee.id.codeUnits.fold<int>(0, (sum, code) => sum + code);
    final colors = palette[index % palette.length];
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: colors.$1,
      foregroundImage: employee.photo == null
          ? null
          : MemoryImage(employee.photo!),
      onForegroundImageError: employee.photo == null ? null : (_, _) {},
      child: Text(
        employee.initials,
        style: type(size * .34, color: colors.$2, weight: FontWeight.w800),
      ),
    );
  }
}

class PanelTitle extends StatelessWidget {
  const PanelTitle(
    this.title,
    this.subtitle, {
    super.key,
    this.trailing,
    this.icon,
    this.large = false,
  });
  final String title, subtitle;
  final Widget? trailing;

  /// Shown on a soft rounded tile before the title, as on the display cards.
  final IconData? icon;

  /// Page headings use a bigger title.
  final bool large;
  @override
  Widget build(BuildContext context) {
    // Phones keep the full width for the title.
    final tile = icon != null && MediaQuery.sizeOf(context).width >= 600;
    return Row(
      crossAxisAlignment: !tile
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        if (tile) ...[
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: chip,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(icon, size: 22, color: ink),
          ),
          const SizedBox(width: 13),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: large
                    ? type(28, weight: FontWeight.w700, tracking: -.7)
                    : type(19, weight: FontWeight.w600, tracking: -.3),
              ),
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: type(large ? 14 : 13, color: muted, height: 1.4),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 8), trailing!],
      ],
    );
  }
}

class MetricCard extends StatelessWidget {
  const MetricCard({
    super.key,
    required this.label,
    required this.value,
    required this.caption,
    required this.icon,
    required this.color,
    required this.onTap,
    this.featured = false,
  });

  final String label, value, caption;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final bool featured;

  @override
  Widget build(BuildContext context) {
    final foreground = featured ? white : ink;
    final soft = featured ? const Color(0xd9ffffff) : muted;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: featured ? null : white,
        gradient: featured ? brandGradient : null,
        borderRadius: BorderRadius.circular(24),
        boxShadow: featured
            ? const [
                BoxShadow(
                  color: Color(0x33046344),
                  blurRadius: 30,
                  offset: Offset(0, 12),
                ),
              ]
            : cardShadow,
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: featured
                            ? const Color(0x2effffff)
                            : color.withValues(alpha: .1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        icon,
                        size: 19,
                        color: featured ? white : color,
                      ),
                    ),
                    const Spacer(),
                    Icon(Icons.arrow_outward_rounded, size: 16, color: soft),
                  ],
                ),
                const SizedBox(height: 7),
                Row(
                  children: [
                    Text(
                      value,
                      style: type(
                        31,
                        tracking: -1.2,
                        height: 1,
                        color: foreground,
                        weight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 9),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: type(
                          12.5,
                          height: 1.2,
                          color: foreground,
                          weight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Flexible(
                  child: Text(
                    caption,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: type(11.5, height: 1.25, color: soft),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AttendanceChart extends StatefulWidget {
  const AttendanceChart({
    super.key,
    required this.labels,
    required this.values,
    List<String>? dates,
    List<String?>? offDays,
  }) : dates = dates ?? labels,
       offDays = offDays ?? const [];

  /// Short axis labels, one per point.
  final List<String> labels;

  /// Full dates for the hover label, one per point.
  final List<String> dates;
  final List<int> values;

  /// Why each day is off (shaded grey), or null for workdays.
  final List<String?> offDays;
  @override
  State<AttendanceChart> createState() => _AttendanceChartState();
}

class _AttendanceChartState extends State<AttendanceChart> {
  int? _selection;
  void _select(double x, double width) {
    final fraction =
        (x - _AttendancePainter.left) /
        math.max(1, width - _AttendancePainter.left - _AttendancePainter.right);
    setState(
      () => _selection = (fraction * (widget.values.length - 1)).round().clamp(
        0,
        widget.values.length - 1,
      ),
    );
  }

  String? _off(int index) => widget.offDays.elementAtOrNull(index);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final active = (_selection ?? widget.values.length - 1).clamp(
        0,
        widget.values.length - 1,
      );
      return Semantics(
        label:
            'Attendance counts. ${List.generate(widget.values.length, (i) => '${widget.dates[i]}: ${widget.values[i]}${_off(i) == null ? '' : ' (${_off(i)})'}').join(', ')}',
        child: MouseRegion(
          onHover: (event) =>
              _select(event.localPosition.dx, constraints.maxWidth),
          onExit: (_) => setState(() => _selection = null),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (event) =>
                _select(event.localPosition.dx, constraints.maxWidth),
            child: CustomPaint(
              size: Size(constraints.maxWidth, 218),
              painter: _AttendancePainter(
                widget.labels,
                widget.dates,
                widget.values,
                [for (var i = 0; i < widget.values.length; i++) _off(i)],
                active,
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _AttendancePainter extends CustomPainter {
  const _AttendancePainter(
    this.labels,
    this.dates,
    this.values,
    this.offDays,
    this.active,
  );
  static const left = 32.0, right = 15.0;
  final List<String> labels, dates;
  final List<int> values;
  final List<String?> offDays;
  final int active;

  TextPainter _layout(
    String value, {
    Color color = faint,
    double size = 10,
    FontWeight weight = FontWeight.w600,
  }) => TextPainter(
    text: TextSpan(
      text: value,
      style: type(size, color: color, weight: weight),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  void _text(
    Canvas canvas,
    String value,
    Offset position, {
    Color color = faint,
    double size = 10,
    bool centered = false,
    FontWeight weight = FontWeight.w600,
  }) {
    final text = _layout(value, color: color, size: size, weight: weight);
    text.paint(canvas, position - Offset(centered ? text.width / 2 : 0, 0));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final chart = Rect.fromLTRB(left, 18, size.width - right, size.height - 23);
    final count = values.length;
    final step = chart.width / math.max(1, count - 1);
    double xOf(int index) => chart.left + step * index;

    // Weekly offs and holidays as light grey columns behind the line.
    final shade = Paint()..color = const Color(0xfff0f2f5);
    for (var index = 0; index < count; index++) {
      if (offDays[index] == null) continue;
      final band = Rect.fromLTRB(
        math.max(chart.left - 6, xOf(index) - step / 2),
        chart.top - 8,
        math.min(chart.right + 6, xOf(index) + step / 2),
        chart.bottom,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(band, const Radius.circular(6)),
        shade,
      );
    }

    final highest = values.reduce(math.max);
    final interval = math.max(1, (highest * 1.1 / 4).ceil());
    final max = interval * 4;
    final grid = Paint()..color = const Color(0xffeaf0f3);
    for (var index = 0; index <= 4; index++) {
      final y = chart.bottom - chart.height * index / 4;
      canvas.drawLine(Offset(chart.left, y), Offset(chart.right, y), grid);
      _text(canvas, '${interval * index}', Offset(0, y - 6));
    }

    final points = List.generate(
      count,
      (i) => Offset(xOf(i), chart.bottom - chart.height * values[i] / max),
    );
    final curve = Path()..moveTo(points.first.dx, points.first.dy);
    for (var index = 1; index < points.length; index++) {
      final last = points[index - 1];
      final next = points[index];
      final mid = (last.dx + next.dx) / 2;
      curve.cubicTo(mid, last.dy, mid, next.dy, next.dx, next.dy);
    }
    final area = Path.from(curve)
      ..lineTo(points.last.dx, chart.bottom)
      ..lineTo(points.first.dx, chart.bottom)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x5333d79a), Color(0x0333d79a)],
        ).createShader(chart),
    );
    canvas.drawPath(
      curve,
      Paint()
        ..color = const Color(0xff1ab97d)
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke,
    );

    // Every point is plotted; labels are thinned to fit, counted back from
    // the latest day so today always has one.
    final fits = math.max(2, (chart.width / 52).floor());
    final stride = (count / fits).ceil();
    for (var index = 0; index < count; index++) {
      if ((count - 1 - index) % stride != 0) continue;
      _text(
        canvas,
        labels[index],
        Offset(points[index].dx, chart.bottom + 10),
        centered: true,
        color: offDays[index] == null ? faint : const Color(0xffb9bfc8),
      );
    }

    final point = points[active];
    for (var y = point.dy + 8; y < chart.bottom; y += 7) {
      canvas.drawLine(
        Offset(point.dx, y),
        Offset(point.dx, math.min(y + 3, chart.bottom)),
        Paint()..color = const Color(0xff8bdcba),
      );
    }
    canvas.drawCircle(point, 6, Paint()..color = white);
    canvas.drawCircle(point, 4, Paint()..color = const Color(0xff1ab97d));

    // Hover label: the date, the count and why the day is off.
    final value = values[active];
    final title = _layout(
      dates[active],
      color: white,
      size: 10.5,
      weight: FontWeight.w700,
    );
    final detail = _layout(
      ['$value check-in${value == 1 ? '' : 's'}', ?offDays[active]].join(' · '),
      color: const Color(0xffc9d3df),
      size: 10,
    );
    final bubbleWidth = math.max(title.width, detail.width) + 20;
    final bubbleHeight = title.height + detail.height + 12;
    final above = point.dy - 14 - bubbleHeight;
    final top = above >= 0 ? above : point.dy + 14;
    final bubbleLeft = (point.dx - bubbleWidth / 2)
        .clamp(0.0, math.max(0.0, size.width - bubbleWidth))
        .toDouble();
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(bubbleLeft, top, bubbleWidth, bubbleHeight),
        const Radius.circular(10),
      ),
      Paint()..color = navy,
    );
    title.paint(canvas, Offset(bubbleLeft + 10, top + 6));
    detail.paint(canvas, Offset(bubbleLeft + 10, top + 6 + title.height));
  }

  @override
  bool shouldRepaint(covariant _AttendancePainter oldDelegate) =>
      oldDelegate.active != active ||
      oldDelegate.values != values ||
      oldDelegate.labels != labels ||
      oldDelegate.offDays != offDays;
}

class EmptyState extends StatelessWidget {
  const EmptyState(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 28),
    child: Center(
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: type(13, color: muted),
      ),
    ),
  );
}

Tag statusTag(DayStatus status) => switch (status) {
  DayStatus.present => const Tag('Present', dot: true),
  DayStatus.late => const Tag(
    'Late',
    dot: true,
    background: Color(0xfffff1d9),
    foreground: Color(0xff906019),
  ),
  DayStatus.absent => const Tag(
    'Absent',
    dot: true,
    background: Color(0xfffdecee),
    foreground: Color(0xffa24758),
  ),
  DayStatus.paidLeave => const Tag(
    'Paid leave',
    dot: true,
    background: Color(0xffe7efff),
    foreground: Color(0xff365a99),
  ),
  DayStatus.pending => const Tag(
    'Shift pending',
    background: canvas,
    foreground: muted,
  ),
  DayStatus.off => const Tag(
    'Off schedule',
    background: canvas,
    foreground: muted,
  ),
};
