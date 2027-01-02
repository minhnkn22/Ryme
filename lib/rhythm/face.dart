import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'day.dart';
import 'parity_copy.dart';

// [tile] is WHOOP 5.84.0's deep obsidian card, the same surface the Health
// landing's cards use, so Home and Health read as one app.
const sheet = Color(0xff101416),
    tile = Color(0xff181e24),
    subtle = Color(0xffabb5bd),
    white = Colors.white;

/// The crisp 1 px rim every [tile] card carries.
const hairline = Color(0xff263038);

/// Bottom padding for a scrolling Rhythm page, so its last card clears the
/// floating bottom bar. Inside the dark shell the body runs under that bar and
/// its bottom inset already includes the bar and the home indicator.
double floatingBarClearance(BuildContext context) =>
    math.max(116, MediaQuery.paddingOf(context).bottom + 24);
const sky = BoxDecoration(
  gradient: LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    stops: [0, .38, 1],
    colors: [Color(0xff29353d), sheet, sheet],
  ),
);
const curve = BorderRadius.all(Radius.circular(18));
const micro = TextStyle(
  fontSize: 11,
  letterSpacing: 1.1,
  fontWeight: FontWeight.w800,
  color: white,
);
const body = TextStyle(
  fontSize: 15,
  height: 1.34,
  color: Color(0xffe0e5e9),
  fontWeight: FontWeight.w500,
);
const title = TextStyle(
  fontSize: 20,
  color: white,
  fontWeight: FontWeight.w700,
);
const logo = Text(
  'R Y M E',
  style: TextStyle(
    fontSize: 14,
    letterSpacing: 1.1,
    fontWeight: FontWeight.w800,
    fontStyle: FontStyle.italic,
    color: white,
  ),
);

class Panel extends StatelessWidget {
  final Widget child;
  final VoidCallback? tap;
  final Color color;
  final EdgeInsetsGeometry padding;
  const Panel(
    this.child, {
    super.key,
    this.tap,
    this.color = tile,
    this.padding = const EdgeInsets.all(17),
  });
  @override
  Widget build(BuildContext context) => Material(
    color: color,
    shape: RoundedRectangleBorder(
      borderRadius: curve,
      side: color == tile ? const BorderSide(color: hairline) : BorderSide.none,
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: tap,
      child: Padding(padding: padding, child: child),
    ),
  );
}

class Dial extends StatelessWidget {
  final Score score;
  final bool big;
  final num? target;
  final VoidCallback? onTap;

  /// The ring's share of the available width. Home draws WHOOP's smaller,
  /// wider-spaced rings while the label keeps the whole column.
  final double ringScale;
  const Dial(
    this.score, {
    super.key,
    this.big = false,
    this.onTap,
    this.target,
    this.ringScale = 1,
  });
  @override
  Widget build(BuildContext context) {
    final muted = _unsettled(score);
    final ring = FractionallySizedBox(
      widthFactor: ringScale,
      child: AspectRatio(
        aspectRatio: 1,
        child: CustomPaint(
          painter: _Arc(
            score.fraction,
            muted ? subtle : score.color,
            target,
            hero: !big,
          ),
          child: Center(
            child: FractionallySizedBox(
              widthFactor: big ? .70 : .72,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  children: [
                    if (big) ...[
                      const Opacity(opacity: .58, child: logo),
                      const SizedBox(height: 6),
                    ],
                    Text.rich(
                      TextSpan(
                        text: score.number,
                        children: [
                          TextSpan(
                            text: score.unit,
                            style: TextStyle(fontSize: big ? 42 : 20),
                          ),
                        ],
                      ),
                      style: TextStyle(
                        fontSize: big ? 76 : 32,
                        fontWeight: FontWeight.w800,
                        height: 1.12,
                        letterSpacing: big ? -2 : -.9,
                        color: muted ? subtle : white,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (big) ...[
                      const SizedBox(height: 6),
                      Text(
                        score.detail.toUpperCase(),
                        style: micro.copyWith(fontSize: 15),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return Semantics(
      button: onTap != null,
      label: '${score.detail} ${score.number}${score.unit} ${score.note}',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ring,
            if (!big) ...[
              const SizedBox(height: 8),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  children: [
                    Text(score.label.toUpperCase(), style: micro),
                    const Icon(
                      LucideIcons.chevronRight,
                      size: 12,
                      color: subtle,
                    ),
                  ],
                ),
              ),
            ],
            if (score.note.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(
                score.note,
                style: body.copyWith(color: subtle, fontSize: 11),
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The compact ring row pinned under the status bar once the three dials have
/// scrolled away. Anything that is not a plain native score says so.
class MiniRings extends StatelessWidget {
  const MiniRings(this.data, {super.key, required this.open});
  final DayReadings data;
  final ValueChanged<Score> open;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: [0, .8, 1],
        colors: [Color(0xff232d34), Color(0xf2182024), Color(0x00101416)],
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 14),
      child: Row(
        children: [
          for (final score in data.scores)
            Expanded(
              child: Semantics(
                button: true,
                label:
                    '${score.detail} ${score.number}${score.unit} ${score.note}',
                excludeSemantics: true,
                child: InkWell(
                  onTap: () => open(score),
                  borderRadius: curve,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox.square(
                                  dimension: 24,
                                  child: CustomPaint(
                                    painter: _Arc(
                                      score.fraction,
                                      _unsettled(score) ? subtle : score.color,
                                      null,
                                      stroke: 3,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(score.label.toUpperCase(), style: micro),
                              ],
                            ),
                            ?_tag(score),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );

  Widget? _tag(Score score) {
    final text = switch (score.note) {
      _ when score.route == Destination.recovery && data.seeded => data.seedTag,
      ParityCopy.inclMuscular => ParityCopy.inclMuscular,
      'Open model' ||
      'Fitted model' ||
      'Personal estimate' => ParityCopy.estimateBadge,
      _ => null,
    };
    return text == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: 3),
            child: EstimateTag(text),
          );
  }
}

/// Marks a figure that is an estimate standing in for, or added to, a reading.
class EstimateTag extends StatelessWidget {
  const EstimateTag(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const ShapeDecoration(
      color: Color(0xff1a2126),
      shape: StadiumBorder(side: BorderSide(color: Color(0xff2b353c))),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      child: Text(
        text,
        style: micro.copyWith(fontSize: 10, letterSpacing: .3),
      ),
    ),
  );
}

bool _unsettled(Score score) =>
    score.note == 'Syncing' || score.note == 'Provisional';

/// A green tick for a reading inside the person's usual range, an arrow for
/// one outside it, and a plain dash when it cannot be assessed.
class RangeBadge extends StatelessWidget {
  const RangeBadge(this.direction, {super.key, this.size = 24});
  final int? direction;
  final double size;
  @override
  Widget build(BuildContext context) {
    final (label, icon, color) = switch (direction) {
      null => (ParityCopy.noReadingYet, Icons.remove, subtle),
      0 => ('Within usual range', Icons.check, mint),
      > 0 => ('Above usual', Icons.arrow_upward, amber),
      _ => ('Below usual', Icons.arrow_downward, amber),
    };
    return Semantics(
      label: label,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color.withValues(alpha: .2),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Icon(icon, color: color, size: size * .68),
      ),
    );
  }
}

/// The five-column Health Monitor card of the Health landing.
class HealthMonitorCard extends StatelessWidget {
  const HealthMonitorCard(this.data, {super.key, this.onTap});
  final DayReadings data;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final columns = data.monitor;
    final pass = data.assessed == columns.length && data.withinRange == data.assessed;
    return Panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  ParityCopy.healthMonitorTitle,
                  style: micro.copyWith(fontSize: 14, letterSpacing: 1.8),
                ),
              ),
              const Icon(LucideIcons.chevronRight, color: subtle, size: 20),
            ],
          ),
          const SizedBox(height: 20),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, c) in columns.indexed) ...[
                  if (i > 0) const VerticalDivider(width: 1, color: Colors.white12),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Column(
                        children: [
                          Icon(c.icon, color: subtle, size: 23),
                          const SizedBox(height: 10),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(c.label, style: micro),
                          ),
                          const SizedBox(height: 9),
                          RangeBadge(c.direction),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 18),
          DecoratedBox(
            decoration: BoxDecoration(
              color: sheet.withValues(alpha: .55),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.all(11),
              child: Row(
                children: [
                  if (pass) ...[
                    const Icon(Icons.check_box, color: mint, size: 21),
                    const SizedBox(width: 11),
                  ],
                  Expanded(
                    child: Text(
                      data.monitorSummary,
                      style: body.copyWith(fontSize: 14),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      tap: onTap,
    );
  }
}

/// WHOOP 5.84.0's ring track: a faint white over whatever card it sits on.
const _track = Color(0x21ffffff);

class _Arc extends CustomPainter {
  final double? value;
  final Color color;
  final num? target;
  final double? stroke;

  /// A Home-size ring: WHOOP's sleek ~7 pt stroke, never heavier.
  final bool hero;
  const _Arc(
    this.value,
    this.color,
    this.target, {
    this.stroke,
    this.hero = false,
  });
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero),
        width =
            stroke ??
            (hero ? math.min(7.0, size.width * .075) : size.width * .065),
        r = (size.width - width) / 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = _track;
    canvas.drawCircle(c, r, paint);
    if (value != null && value! > 0) {
      paint
        ..color = color
        ..strokeCap = StrokeCap.round;
      final angle = 2 * math.pi * value!.clamp(0, 1);
      if (value! >= .999) {
        canvas.drawCircle(c, r, paint);
      } else {
        canvas.drawArc(
          Rect.fromCircle(center: c, radius: r),
          -math.pi / 2 + width * .45 / r,
          math.max(.001, angle - width * .9 / r),
          false,
          paint,
        );
      }
    }
    if (target != null && target! > 0 && target! <= 21) {
      final a = 2 * math.pi * target! / 21 - math.pi / 2;
      final dir = Offset(math.cos(a), math.sin(a));
      // A thin ring still needs a tick that reads at a glance.
      final reach = width * (hero ? .8 : .55);
      canvas.drawLine(
        c + dir * (r - reach),
        c + dir * (r + reach),
        paint
          ..color = white
          ..strokeCap = StrokeCap.butt
          ..strokeWidth = hero ? math.max(2.0, width * .28) : width * .22,
      );
    }
  }

  @override
  bool shouldRepaint(_Arc old) =>
      value != old.value ||
      color != old.color ||
      target != old.target ||
      stroke != old.stroke ||
      hero != old.hero;
}

class HealthMetrics extends StatelessWidget {
  const HealthMetrics(this.data, this.date, {super.key});
  final DayReadings data;
  final String date;
  @override
  Widget build(BuildContext context) => Metrics(
    data.vitals,
    comparisons: data.comparisons,
    footer:
        '$date  •  ${data.measured} of ${data.vitals.length} recorded. '
        'A dash means no reading. Personal ranges require at least 14 qualifying nights.',
  );
}

class Metrics extends StatelessWidget {
  const Metrics(
    this.rows, {
    super.key,
    this.footer,
    this.comparisons = const [],
  });
  final List<Comparison?> comparisons;
  final List<Stat> rows;
  final String? footer;
  @override
  Widget build(BuildContext c) => Panel(
    Column(
      children: [
        for (final (i, row) in rows.indexed) ...[
          if (i > 0) const Divider(height: 1, color: Colors.white12),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(
              children: [
                Icon(row.$1, size: 19, color: subtle),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        row.$2.toUpperCase(),
                        style: micro.copyWith(letterSpacing: .7),
                      ),
                      if (i < comparisons.length &&
                          (comparisons[i]?.range.isNotEmpty ?? false))
                        Text(
                          'Usual  ${comparisons[i]!.range}',
                          style: body.copyWith(fontSize: 12, color: subtle),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(row.$3, style: title.copyWith(fontSize: 17)),
                if (i < comparisons.length && comparisons[i] != null)
                  _RangeMark(comparisons[i]!.direction),
              ],
            ),
          ),
        ],
        if (footer != null)
          Panel(
            Text(footer!, style: body.copyWith(fontSize: 12, color: subtle)),
            padding: const EdgeInsets.all(11),
            color: sheet,
          ),
      ],
    ),
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
  );
}

class _RangeMark extends StatelessWidget {
  final int direction;
  const _RangeMark(this.direction);
  @override
  Widget build(BuildContext context) {
    final (label, icon, color) = switch (direction) {
      1 => ('Above usual', Icons.arrow_drop_up, amber),
      -1 => ('Below usual', Icons.arrow_drop_down, amber),
      _ => ('Within usual range', Icons.circle, mint),
    };
    return Tooltip(
      message: label,
      child: SizedBox(
        width: 20,
        child: Icon(icon, color: color, size: direction == 0 ? 7 : 20),
      ),
    );
  }
}

class Breakdown extends StatelessWidget {
  final Score score;
  final DayReadings data;
  final String date;
  final VoidCallback onMore;

  /// Sits right under the dial, e.g. the seeded-Recovery pill.
  final Widget? badge;

  /// Sections under the contributors: the Sleep Coach, the behavior insights
  /// or the Strain composition. On Sleep they replace the stage split and
  /// schedule drawn here, which show the same night.
  final Widget? details;
  const Breakdown({
    super.key,
    required this.score,
    required this.data,
    required this.date,
    required this.onMore,
    this.badge,
    this.details,
  });
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: sheet,
    body: Container(
      decoration: sky,
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 36),
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const BackButton(color: white),
                Text(date.toUpperCase(), style: micro),
                IconButton(
                  tooltip: 'About this score',
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (c) => AlertDialog(
                      title: Text(score.detail),
                      content: Text(
                        data.exported(score.route)
                            ? score.explanation
                            : '${score.explanation}\n\nRhythm uses OpenStrap estimates for fitness tracking. These scores may differ from WHOOP.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(c),
                          child: const Text('Done'),
                        ),
                      ],
                    ),
                  ),
                  icon: const Icon(LucideIcons.info, color: subtle),
                ),
              ],
            ),
            const SizedBox(height: 19),
            Center(
              child: FractionallySizedBox(
                widthFactor: .72,
                child: Dial(
                  score,
                  big: true,
                  target:
                      score.route == Destination.strain && !data.strainBlended
                      ? data.target
                      : null,
                ),
              ),
            ),
            if (badge != null) ...[
              const SizedBox(height: 14),
              Center(child: badge!),
            ],
            const SizedBox(height: 26),
            Metrics(
              score.stats,
              comparisons: score.route == Destination.recovery
                  ? data.comparisons.take(data.coreVitals.length).toList()
                  : const [],
              footer: switch (score.route) {
                _ when data.exported(score.route) =>
                  'Score imported from your WHOOP export.',
                Destination.sleep =>
                  'Sleep stages are estimates from wrist data.',
                Destination.recovery =>
                  data.comparisons.nonNulls.isNotEmpty
                      ? 'Arrows show readings above or below your usual range. Dots mark readings inside it.'
                      : 'Personal ranges require at least 14 qualifying nights.',
                _ => 'Zone durations are hours and minutes.',
              },
            ),
            const SizedBox(height: 16),
            DecoratedBox(
              decoration: const BoxDecoration(
                borderRadius: curve,
                gradient: LinearGradient(
                  colors: [Color(0xff8d71df), Color(0xff4988b2)],
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.all(1),
                child: Panel(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(score.explanation, style: body),
                      const SizedBox(height: 16),
                      Text(
                        'EXPLORE MY ${score.label.toUpperCase()}  →',
                        style: micro.copyWith(color: ice),
                      ),
                    ],
                  ),
                  color: sheet,
                  tap: onMore,
                ),
              ),
            ),
            if (details != null) ...[const SizedBox(height: 18), details!],
            if (score.route == Destination.sleep &&
                details == null &&
                data.stages != null)
              TimeSplit('SLEEP STAGES', [
                ('Awake', data.stages!.awake, subtle),
                ('Light', data.stages!.light, ice),
                ('Deep', data.stages!.deep, blue),
                ('REM', data.stages!.rem, const Color(0xffac9af5)),
              ]),
            if (score.route == Destination.strain && data.zones?.length == 5)
              TimeSplit('TIME IN HEART RATE ZONES', [
                for (int i = 0; i < 5; i++)
                  (
                    'Zone ${i + 1}',
                    data.zones![i],
                    [ice, blue, mint, amber, red][i],
                  ),
              ]),
            if (data.week.isNotEmpty) ...[
              const SizedBox(height: 18),
              WeekChart(
                data.week,
                score,
                estimates: score.route == Destination.recovery
                    ? data.weekSeeds
                    : const {},
                estimateTag: data.seedTag,
              ),
              if (score.route == Destination.sleep &&
                  details == null &&
                  data.nights.isNotEmpty)
                NightSchedule(data.week, data.nights),
            ],
          ],
        ),
      ),
    ),
  );
}

class PulsePlot extends StatelessWidget {
  final List<double?> samples;
  final int? midnight;
  const PulsePlot(this.samples, this.midnight, {super.key});
  @override
  Widget build(BuildContext context) {
    final values = samples.whereType<double>();
    if (values.isEmpty || midnight == null) return const SizedBox.shrink();
    final low = values.reduce(math.min), high = values.reduce(math.max);
    return Column(
      children: [
        Row(
          children: [
            const Icon(LucideIcons.heartPulse, size: 17, color: red),
            const SizedBox(width: 8),
            const Expanded(child: Text('HEART RATE', style: micro)),
            Text(
              '${low.round()}–${high.round()} bpm',
              style: body.copyWith(color: subtle, fontSize: 13),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          height: 84,
          child: CustomPaint(painter: _Pulse(samples, low, high)),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (int i = 0; i <= 4; i++)
              Text(
                '${DateTime.fromMillisecondsSinceEpoch((midnight! + samples.length * 15 * i) * 1000).hour.toString().padLeft(2, '0')}h',
                style: micro.copyWith(color: subtle, fontSize: 10),
              ),
          ],
        ),
      ],
    );
  }
}

class _Pulse extends CustomPainter {
  final List<double?> samples;
  final double low, high;
  const _Pulse(this.samples, this.low, this.high);
  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..strokeWidth = 1
      ..color = Colors.white10;
    for (int i = 0; i <= 4; i++) {
      canvas.drawLine(
        Offset(size.width * i / 4, 0),
        Offset(size.width * i / 4, size.height),
        line,
      );
    }
    line
      ..strokeWidth = 1.45
      ..strokeCap = StrokeCap.round
      ..color = ice;
    Offset? last;
    for (final (i, v) in samples.indexed) {
      if (v == null) {
        last = null;
        continue;
      }
      final next = Offset(
        i * size.width / samples.length,
        high == low ? size.height / 2 : size.height * (high - v) / (high - low),
      );
      canvas.drawLine(last ?? next, next, line);
      last = next;
    }
  }

  @override
  bool shouldRepaint(_Pulse old) => samples != old.samples;
}

class WeekChart extends StatefulWidget {
  final List<TrendDay> week;
  final Score score;

  /// Labelled estimates for days with no stored value. Drawn hollow, and only
  /// where [week] itself has nothing.
  final Map<String, double> estimates;
  final String estimateTag;
  const WeekChart(
    this.week,
    this.score, {
    super.key,
    this.estimates = const {},
    this.estimateTag = ParityCopy.estimateBadge,
  });
  @override
  State<WeekChart> createState() => _WeekChartState();
}

class _WeekChartState extends State<WeekChart> {
  int? active;
  @override
  Widget build(BuildContext c) {
    final week = widget.week;
    final sleep = widget.score.route == Destination.sleep;
    final recovery = widget.score.route == Destination.recovery;
    final stored = [
      for (final d in week)
        sleep
            ? d.sleep
            : recovery
            ? d.recovery
            : d.strain,
    ];
    final data = [
      for (final (j, d) in week.indexed) stored[j] ?? widget.estimates[d.day],
    ];
    if (data.nonNulls.isEmpty) return const SizedBox.shrink();
    final high = sleep
        ? math.max(1.0, data.nonNulls.map((v) => v.toDouble()).reduce(math.max))
        : recovery
        ? 100.0
        : 21.0;
    final i = active != null && active! < data.length
        ? active!
        : data.lastIndexWhere((v) => v != null);
    final value = data[i];
    return Panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            sleep
                ? 'TIME ASLEEP'
                : recovery
                ? 'RECOVERY'
                : 'DAY STRAIN',
            style: micro,
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                value == null
                    ? '—'
                    : sleep
                    ? hours(value)
                    : recovery
                    ? '${figure(value)}%'
                    : figure(value, 1),
                style: title.copyWith(fontSize: 28),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    week[i].day,
                    style: body.copyWith(color: subtle),
                  ),
                ),
              ),
            ],
          ),
          if (value != null && stored[i] == null) EstimateTag(widget.estimateTag),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final (j, d) in week.indexed)
                Expanded(
                  child: Semantics(
                    button: true,
                    label: d.day,
                    selected: j == i,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => active = j),
                      child: Column(
                        children: [
                          if (data[j] == null)
                            const Text('—', style: micro)
                          else
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              width: 20,
                              height: math.max(
                                2.0,
                                80 * (data[j]! / high).clamp(0, 1),
                              ),
                              decoration: () {
                                final tint =
                                    (recovery
                                            ? recoveryTint(data[j])
                                            : widget.score.color)
                                        .withValues(alpha: i == j ? 1 : .55);
                                return BoxDecoration(
                                  color: stored[j] == null ? null : tint,
                                  border: stored[j] == null
                                      ? Border.all(color: tint, width: 1.5)
                                      : null,
                                  borderRadius: BorderRadius.circular(5),
                                );
                              }(),
                            ),
                          const SizedBox(height: 8),
                          Text(
                            d.day.substring(8),
                            style: micro.copyWith(
                              color: i == j ? white : subtle,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Saved values  •  Tap a day to inspect it',
            style: body.copyWith(color: subtle, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

/// Each row is aligned to local midnight on the date of waking. The strip
/// compares clock times only. The time-asleep chart excludes awake minutes.
class NightSchedule extends StatelessWidget {
  final List<TrendDay> week;
  final Map<String, NightTiming> nights;
  const NightSchedule(this.week, this.nights, {super.key});
  @override
  Widget build(BuildContext context) {
    final positions = <String, (int, int)>{};
    for (final d in week) {
      final n = nights[d.day];
      if (n == null) continue;
      final a = DateTime.fromMillisecondsSinceEpoch(n.onset * 1000);
      final b = DateTime.fromMillisecondsSinceEpoch(n.wake * 1000);
      final x = a.hour * 60 + a.minute - (DateUtils.isSameDay(a, b) ? 0 : 1440);
      final y = b.hour * 60 + b.minute;
      if (y > x) positions[d.day] = (x, y);
    }
    if (positions.isEmpty) return const SizedBox.shrink();
    final start = positions.values.map((p) => p.$1).reduce(math.min);
    final end = positions.values.map((p) => p.$2).reduce(math.max);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('SLEEP SCHEDULE', style: micro),
            const SizedBox(height: 10),
            for (final d in week)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  children: [
                    Text(
                      d.day.substring(8),
                      style: micro.copyWith(color: subtle),
                    ),
                    const SizedBox(width: 12),
                    if (positions[d.day] case (final x, final y)) ...[
                      Text(
                        clockAt(nights[d.day]!.onset),
                        style: body.copyWith(fontSize: 12),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Row(
                          children: [
                            if (x > start) Spacer(flex: x - start),
                            Expanded(
                              flex: y - x,
                              child: Container(
                                height: 10,
                                decoration: BoxDecoration(
                                  color: d == week.last
                                      ? ice
                                      : ice.withValues(alpha: .57),
                                  borderRadius: curve,
                                ),
                              ),
                            ),
                            if (y < end) Spacer(flex: end - y),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        clockAt(nights[d.day]!.wake),
                        style: body.copyWith(fontSize: 12),
                      ),
                    ] else
                      const Text('—', style: body),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            Text(
              'Local sleep and wake times, including any awake periods. Each row ends on the date shown.',
              style: body.copyWith(color: subtle, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

class TimeSplit extends StatelessWidget {
  final List<(String, int?, Color)> rows;
  final String heading;
  const TimeSplit(this.heading, this.rows, {super.key});
  @override
  Widget build(BuildContext c) {
    if (!rows.any((row) => row.$2 != null)) return const SizedBox.shrink();
    final total = rows.fold<int>(0, (t, row) => t + (row.$2 ?? 0));
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(heading, style: micro),
            if (total > 0 && rows.every((r) => r.$2 != null)) ...[
              const SizedBox(height: 16),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Row(
                  children: [
                    for (final row in rows)
                      if (row.$2! > 0)
                        Expanded(
                          flex: row.$2!,
                          child: Container(color: row.$3, height: 12),
                        ),
                  ],
                ),
              ),
            ],
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Row(
                  children: [
                    Icon(Icons.circle, size: 9, color: row.$3),
                    const SizedBox(width: 12),
                    Expanded(child: Text(row.$1, style: body)),
                    Text(hours(row.$2), style: title.copyWith(fontSize: 16)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
