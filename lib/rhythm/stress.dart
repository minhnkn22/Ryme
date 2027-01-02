// Stress Monitor screen and the Health tab Stress preview card (Slice U3).
//
// Layout follows WHOOP 5.84.0 (`42_stress_monitor_*`, `10_nav2_Health_*`):
// a semicircular 0.0–3.0 gauge, a full-day colour-graded trace with shaded
// workout / high-movement spans, and a TOTAL DAY stacked bar with a
// LOW / MEDIUM / HIGH duration breakdown.
//
// Design notes:
// - The 0.0–3.0 curve only ever comes from five-minute beat-timing windows
//   (cached `StressDay` slots or the RAM-only live window). The 0–100
//   overnight index is shown in the footer text only and never drawn on the
//   gauge or the trace.
// - No observed slots means absent stress ("—"), never 0:00 of high stress.
//   WHOOP's "vs. typical weekday" pills are omitted: there is no typical-day
//   reference yet, so each pill shows the band's share of observed time.
// - Every user-facing string comes from `stress_copy.dart`.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../data/day_label.dart';
import 'day.dart';
import 'face.dart';
import 'stress_copy.dart';
import 'stress_day.dart';

// WHOOP 5.84.0 stress tokens (UX_BLUEPRINT §0).
const stressLowColor = Color(0xff5ca6e8),
    stressMediumColor = Color(0xff00d48a),
    stressHighColor = Color(0xfff5a623);
const _card = Color(0xff181e24),
    _hairline = Color(0xff263038),
    _workout = Color(0xff0093e7),
    _motion = Color(0xff8a96a0);

/// Plot height of the monitor trace in logical pixels.
const double _traceHeight = 170;

Color _hue(double x) => x < 1
    ? stressLowColor
    : x < 2
    ? stressMediumColor
    : stressHighColor;

String _bandLabel(double score) => score < 1
    ? stressBandLow
    : score < 2
    ? stressBandMedium
    : stressBandHigh;

/// Vertical colour grade for a 0.0–3.0 trace: blue low, green medium, amber
/// high, blended only around the band boundaries.
Shader _grade(Rect plot) => const LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [
    stressHighColor,
    stressHighColor,
    stressMediumColor,
    stressMediumColor,
    stressLowColor,
    stressLowColor,
  ],
  stops: [0, .2667, .4, .6, .7333, 1],
).createShader(plot);

/// One contiguous excluded run of effective `-1` workout or `-2` motion slots.
typedef StressMask = ({int start, int end, bool workout});

/// Typed excluded runs from a [StressDay]'s effective slots. Workout and
/// high-movement runs stay separate so each is labelled honestly.
List<StressMask> stressMasksOf(StressDay day) {
  final out = <StressMask>[];
  int? runStart;
  int? kind;
  for (var i = 0; i <= day.slots.length; i++) {
    final v = i < day.slots.length ? day.slots[i] : null;
    final k = v == kStressSlotWorkout || v == kStressSlotMotion ? v : null;
    if (k == kind) continue;
    if (kind != null && runStart != null) {
      out.add((
        start: day.start + runStart * kStressSlotSec,
        end: math.min(day.end, day.start + i * kStressSlotSec),
        workout: kind == kStressSlotWorkout,
      ));
    }
    runStart = k == null ? null : i;
    kind = k;
  }
  return out;
}

/// A plotted sample: [t] is the x-axis instant, [at] the labelled instant.
typedef _Plot = ({int t, int at, double score, bool live});

List<_Plot> _plotsOf(List<StressPoint> points, StressPoint? live, int half) => [
  for (final p in points)
    (t: p.at + half, at: p.at, score: p.score, live: false),
  if (live != null) (t: live.at, at: live.at, score: live.score, live: true),
]..sort((a, b) => a.t.compareTo(b.t));

class _Card extends StatelessWidget {
  final Widget child;
  final VoidCallback? tap;
  final EdgeInsetsGeometry padding;
  const _Card(
    this.child, {
    this.tap,
    this.padding = const EdgeInsets.fromLTRB(18, 18, 18, 18),
  });
  @override
  Widget build(BuildContext context) => Material(
    color: _card,
    clipBehavior: Clip.antiAlias,
    shape: const RoundedRectangleBorder(
      borderRadius: curve,
      side: BorderSide(color: _hairline),
    ),
    child: InkWell(
      onTap: tap,
      child: Padding(padding: padding, child: child),
    ),
  );
}

/// Shared by the mobile screen and the separate sample app.
///
/// When [day] is provided it is the single source of truth for the trace,
/// excluded spans and durations, and the x axis spans its saved local-day
/// bounds. [points] is the legacy points-only input kept for the sample app.
class StressView extends StatefulWidget {
  final String date;
  final List<StressPoint> points;
  final StressDay? day;
  final StressPoint? live;
  final String? status;
  final num? overnight;
  final bool failed;
  final VoidCallback breathe;
  final VoidCallback? previous, next, reload;
  const StressView({
    super.key,
    required this.date,
    required this.points,
    this.day,
    this.live,
    this.status,
    this.overnight,
    this.failed = false,
    required this.breathe,
    this.previous,
    this.next,
    this.reload,
  });
  @override
  State<StressView> createState() => _StressViewState();
}

class _StressViewState extends State<StressView> {
  int? selectedAt;
  _Plot? selectedPlot;
  bool zoom = false;

  @override
  void didUpdateWidget(StressView old) {
    super.didUpdateWidget(old);
    if (old.date != widget.date || old.day?.day != widget.day?.day) {
      selectedAt = null;
      selectedPlot = null;
      zoom = false;
    }
  }

  void _latest() => setState(() {
    selectedAt = null;
    selectedPlot = null;
  });

  void _info() => showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text(stressInfoTitle),
      content: const SingleChildScrollView(child: Text(stressInfoBody)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text(stressDoneAction),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final day = widget.day;
    final all = day?.points ?? widget.points;
    final live = widget.live;
    final half = day == null ? 0 : kStressSlotSec ~/ 2;
    final slot = day == null ? 0 : kStressSlotSec;
    final lastPoint = all.lastOrNull;

    // One day domain for rendering, gaps, zoom and scrubbing.
    final int domainStart, domainEnd;
    if (day != null) {
      domainStart = day.start;
      domainEnd = day.end;
    } else {
      domainStart = all.firstOrNull?.at ?? live?.at ?? 0;
      domainEnd = math.max(lastPoint?.at ?? domainStart, live?.at ?? 0);
    }
    final int dataEnd =
        (day == null
                ? domainEnd
                : day.isFinal
                ? (lastPoint == null ? day.end : lastPoint.at + slot)
                : math.max(day.throughTs, live?.at ?? 0))
            .clamp(domainStart, math.max(domainStart, domainEnd));
    final viewEnd = zoom ? dataEnd : domainEnd;
    final viewStart = zoom
        ? math.max(domainStart, dataEnd - 3 * 3600)
        : domainStart;
    final span = math.max(viewEnd - viewStart, 1);
    final edge = day != null && !day.isFinal && dataEnd < domainEnd
        ? dataEnd
        : null;

    final plots = _plotsOf(
      all,
      live,
      half,
    ).where((p) => p.t >= viewStart && p.t <= viewEnd).toList();
    final masks = day == null ? const <StressMask>[] : stressMasksOf(day);
    final visibleMasks = [
      for (final m in masks)
        if (m.end > viewStart && m.start < viewEnd) m,
    ];

    // Focus: the latest reading, or the scrubbed instant. A scrub over a gap
    // or an excluded span shows no reading instead of snapping across it.
    final latest = live != null
        ? (t: live.at, at: live.at, score: live.score, live: true)
        : lastPoint == null
        ? null
        : (
            t: lastPoint.at + half,
            at: lastPoint.at,
            score: lastPoint.score,
            live: false,
          );
    final _Plot? focus = selectedAt == null ? latest : selectedPlot;
    final focusMask = selectedAt != null && selectedPlot == null
        ? masks
              .where((m) => m.start <= selectedAt! && selectedAt! < m.end)
              .firstOrNull
        : null;
    final value = focus?.score;

    void inspect(double dx, double width) {
      if (width <= 0) return;
      final inner = math.max(width - 8, 1);
      final t = viewStart + (span * ((dx - 4) / inner).clamp(0.0, 1.0)).round();
      _Plot? nearest;
      for (final p in plots) {
        if (nearest == null || (p.t - t).abs() < (nearest.t - t).abs()) {
          nearest = p;
        }
      }
      // Four pixels of finger slop, never less than one five-minute window.
      final reach = math.max(390, (span / inner * 4).round());
      setState(() {
        if (nearest != null && (nearest.t - t).abs() <= reach) {
          selectedPlot = nearest;
          selectedAt = nearest.at;
        } else {
          selectedPlot = null;
          selectedAt = t;
        }
      });
    }

    final caption = focus != null
        ? stressTimestampCaption(
            selected: selectedAt != null,
            live: focus.live,
            clock: clockAt(focus.at),
          )
        : selectedAt != null
        ? stressTimestampCaption(
            selected: true,
            live: false,
            clock: clockAt(selectedAt!),
          )
        : stressWaitingForBeats;
    final bandText = value != null
        ? _bandLabel(value).toUpperCase()
        : focusMask != null
        ? (focusMask.workout ? stressWorkoutMaskLabel : stressMotionMaskLabel)
              .toUpperCase()
        : stressNoReadingUpper;

    final hasChart =
        plots.isNotEmpty || visibleMasks.isNotEmpty || edge != null;
    final empty = all.isEmpty && live == null;
    final savedBoundsDiffer =
        day != null &&
        (localDayStartSec(day.day) != day.start ||
            localDayEndSec(day.day) != day.end);

    return Scaffold(
      backgroundColor: sheet,
      body: Container(
        decoration: sky,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
            children: [
              Row(
                children: [
                  const BackButton(color: white),
                  Expanded(
                    child: Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          stressMonitorTitle,
                          style: micro.copyWith(fontSize: 14, letterSpacing: 2),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 48),
                ],
              ),
              _DaySwitcher(
                label: widget.date.toUpperCase(),
                previous: widget.previous,
                next: widget.next,
              ),
              const SizedBox(height: 10),
              _GaugeBlock(
                value: value,
                live: focus?.live ?? false,
                band: bandText,
                bandColor: value == null ? subtle : _hue(value),
                caption: caption,
                onInfo: _info,
              ),
              if (widget.status != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 4),
                  child: Text(
                    widget.status!,
                    textAlign: TextAlign.center,
                    style: body.copyWith(fontSize: 12, color: subtle),
                  ),
                ),
              if (widget.reload != null && (widget.failed || empty))
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Center(
                    child: OutlinedButton(
                      onPressed: widget.reload,
                      child: Text(
                        widget.failed
                            ? stressRetryAction
                            : stressCheckAgainAction,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ),
              if (hasChart) ...[
                const SizedBox(height: 14),
                SizedBox(
                  height: 44,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          selectedAt != null
                              ? stressInspectingHeader(clockAt(selectedAt!))
                              : zoom
                              ? stressLastThreeHoursHeading
                              : stressRecordedHeading,
                          style: micro,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (selectedAt != null)
                        TextButton(
                          onPressed: _latest,
                          child: const Text(stressLatestAction),
                        ),
                    ],
                  ),
                ),
                _TraceChart(
                  plots: plots,
                  masks: visibleMasks,
                  start: viewStart,
                  span: span,
                  edge: edge,
                  selectedT: selectedPlot?.t ?? selectedAt,
                  selectedScore: selectedAt == null
                      ? null
                      : selectedPlot?.score,
                  zoom: zoom,
                  onInspect: inspect,
                  onZoom: () => setState(() {
                    zoom = !zoom;
                    selectedAt = null;
                    selectedPlot = null;
                  }),
                ),
                if (visibleMasks.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  _MaskLegend(
                    workout: visibleMasks.any((m) => m.workout),
                    motion: visibleMasks.any((m) => !m.workout),
                  ),
                ],
              ],
              const SizedBox(height: 22),
              _TotalDay(day: day, points: all),
              if (masks.isNotEmpty) ...[
                const SizedBox(height: 14),
                _ExcludedCard(masks: masks, motionEstimate: day!.motionMasked),
              ],
              if (day != null && (!day.motionMasked || savedBoundsDiffer)) ...[
                const SizedBox(height: 14),
                _Notes([
                  if (!day.motionMasked) stressMotionNotFilteredNote,
                  if (savedBoundsDiffer) stressSavedTimezoneNote,
                ]),
              ],
              const SizedBox(height: 14),
              _Card(
                Row(
                  children: [
                    const Icon(LucideIcons.wind, color: stressMediumColor),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(stressGuidedBreathingTitle, style: title),
                          Text(
                            stressGuidedBreathingSubtitle,
                            style: body.copyWith(color: subtle, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                    const Icon(LucideIcons.chevronRight, color: white),
                  ],
                ),
                tap: widget.breathe,
              ),
              const SizedBox(height: 16),
              Text(
                stressFooterEstimate(overnight: widget.overnight),
                textAlign: TextAlign.center,
                style: body.copyWith(fontSize: 12, color: subtle),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DaySwitcher extends StatelessWidget {
  final String label;
  final VoidCallback? previous, next;
  const _DaySwitcher({required this.label, this.previous, this.next});
  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      IconButton(
        onPressed: previous,
        tooltip: stressPreviousDayTooltip,
        color: white,
        disabledColor: Colors.white24,
        icon: const Icon(LucideIcons.chevronLeft),
      ),
      Flexible(
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: micro.copyWith(fontSize: 14, letterSpacing: 1.8),
        ),
      ),
      IconButton(
        onPressed: next,
        tooltip: stressNextDayTooltip,
        color: white,
        disabledColor: Colors.white24,
        icon: const Icon(LucideIcons.chevronRight),
      ),
    ],
  );
}

class _GaugeBlock extends StatelessWidget {
  final double? value;
  final bool live;
  final String band, caption;
  final Color bandColor;
  final VoidCallback onInfo;
  const _GaugeBlock({
    required this.value,
    required this.live,
    required this.band,
    required this.bandColor,
    required this.caption,
    required this.onInfo,
  });
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final w = math.min(box.maxWidth, 300.0);
      final r = w / 2 - 12;
      final h = r + 12 + r * .36 + 30;
      final v = value;
      return Center(
        child: SizedBox(
          width: w,
          height: h,
          child: Stack(
            children: [
              Positioned.fill(child: CustomPaint(painter: _Gauge(v, r))),
              Positioned(
                left: w / 2 - r * .62,
                right: w / 2 - r * .62,
                top: 12 + r * .34,
                bottom: 24,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        v?.toStringAsFixed(1) ?? stressAbsentValue,
                        style: title.copyWith(
                          fontSize: 60,
                          height: 1.08,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        band,
                        style: micro.copyWith(
                          fontSize: 15,
                          letterSpacing: 2.2,
                          color: bandColor,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (live) ...[
                            const _LiveDot(),
                            const SizedBox(width: 6),
                          ],
                          Text(
                            caption,
                            style: body.copyWith(fontSize: 12, color: subtle),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: w / 2 - r * .94 - 14,
                bottom: 0,
                child: _axisText(context, stressScaleMin),
              ),
              Positioned(
                right: w / 2 - r * .94 - 14,
                bottom: 0,
                child: _axisText(context, stressScaleMax),
              ),
              Positioned(
                right: 0,
                top: 0,
                child: IconButton(
                  tooltip: stressInfoTooltip,
                  onPressed: onInfo,
                  icon: const Icon(LucideIcons.info, color: subtle, size: 22),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

Widget _axisText(BuildContext context, String text, {bool strong = false}) =>
    MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        style: micro.copyWith(
          fontSize: 11,
          color: strong ? white : subtle,
          fontWeight: strong ? FontWeight.w800 : FontWeight.w700,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );

/// Static freshness marker for a live estimate (no ticking animation).
class _LiveDot extends StatelessWidget {
  const _LiveDot();
  @override
  Widget build(BuildContext context) => Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(
      color: stressMediumColor,
      shape: BoxShape.circle,
      boxShadow: [
        BoxShadow(
          color: stressMediumColor.withValues(alpha: .6),
          blurRadius: 6,
        ),
      ],
    ),
  );
}

class _Gauge extends CustomPainter {
  final double? value;
  final double radius;
  const _Gauge(this.value, this.radius);
  static const start = math.pi * .89, sweep = math.pi * 1.22;
  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, radius + 12);
    final rect = Rect.fromCircle(center: c, radius: radius);
    final shader = const SweepGradient(
      startAngle: 0,
      endAngle: sweep,
      colors: [stressLowColor, stressMediumColor, stressHighColor],
      transform: GradientRotation(start),
    ).createShader(rect);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 14
      ..color = Colors.white.withValues(alpha: .05);
    canvas.drawArc(rect, start, sweep, false, p);
    // Dim full-scale grade, then the bright grade up to the reading.
    p
      ..strokeWidth = 8
      ..shader = shader
      ..color = Colors.white;
    canvas.saveLayer(
      rect.inflate(20),
      Paint()..color = Colors.white.withValues(alpha: .28),
    );
    canvas.drawArc(rect, start, sweep, false, p);
    canvas.restore();
    final v = value;
    if (v == null) return;
    final f = (v / 3).clamp(0.0, 1.0);
    canvas.drawArc(rect, start, math.max(sweep * f, .001), false, p);
    final a = start + sweep * f;
    final knob = c + Offset(math.cos(a), math.sin(a)) * radius;
    canvas.drawCircle(knob, 9, Paint()..color = sheet);
    canvas.drawCircle(knob, 6, Paint()..color = white);
  }

  @override
  bool shouldRepaint(_Gauge old) => old.value != value || old.radius != radius;
}

class _TraceChart extends StatelessWidget {
  final List<_Plot> plots;
  final List<StressMask> masks;
  final int start, span;
  final int? edge, selectedT;
  final double? selectedScore;
  final bool zoom;
  final void Function(double dx, double width) onInspect;
  final VoidCallback onZoom;
  const _TraceChart({
    required this.plots,
    required this.masks,
    required this.start,
    required this.span,
    required this.edge,
    required this.selectedT,
    required this.selectedScore,
    required this.zoom,
    required this.onInspect,
    required this.onZoom,
  });

  @override
  Widget build(BuildContext context) {
    final ticks = span < 600 ? 0 : 3;
    return Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 28,
              height: _traceHeight,
              child: Stack(
                children: [
                  for (int i = 3; i >= 0; i--)
                    Positioned(
                      left: 0,
                      top: 6 + (3 - i) / 3 * (_traceHeight - 12) - 7,
                      child: _axisText(context, '$i.0'),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: LayoutBuilder(
                builder: (c, b) => Stack(
                  children: [
                    GestureDetector(
                      key: const Key('stress-trace'),
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (d) =>
                          onInspect(d.localPosition.dx, b.maxWidth),
                      onHorizontalDragUpdate: (d) =>
                          onInspect(d.localPosition.dx, b.maxWidth),
                      child: RepaintBoundary(
                        child: CustomPaint(
                          size: Size(b.maxWidth, _traceHeight),
                          painter: _Trace(
                            plots: plots,
                            masks: masks,
                            start: start,
                            span: span,
                            edge: edge,
                            selectedT: selectedT,
                            selectedScore: selectedScore,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 4,
                      bottom: 10,
                      child: Material(
                        color: Colors.black,
                        borderRadius: BorderRadius.circular(10),
                        child: IconButton(
                          tooltip: zoom
                              ? stressFullDayTooltip
                              : stressThreeHoursTooltip,
                          onPressed: onZoom,
                          icon: Icon(
                            zoom ? LucideIcons.zoomOut : LucideIcons.zoomIn,
                            color: white,
                            size: 20,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(left: 34, top: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (int i = 0; i <= ticks; i++)
                Flexible(
                  child: _axisText(
                    context,
                    clockAt(start + span * i ~/ math.max(ticks, 1)),
                    strong: ticks > 0 && i == ticks,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Trace extends CustomPainter {
  final List<_Plot> plots;
  final List<StressMask> masks;
  final int start, span;
  final int? edge, selectedT;
  final double? selectedScore;
  final bool compact;
  const _Trace({
    required this.plots,
    required this.masks,
    required this.start,
    required this.span,
    this.edge,
    this.selectedT,
    this.selectedScore,
    this.compact = false,
  });

  @override
  void paint(Canvas c, Size s) {
    final inset = compact ? 4.0 : 6.0;
    double x(int t) => ((t - start) / span).clamp(0.0, 1.0) * (s.width - 8) + 4;
    double y(double v) =>
        inset + (1 - v.clamp(0.0, 3.0) / 3) * (s.height - 2 * inset);
    final grid = Paint()
      ..color = Colors.white.withValues(alpha: .1)
      ..strokeWidth = 1;
    for (int i = compact ? 1 : 0; i <= 3; i++) {
      c.drawLine(
        Offset(0, y(i.toDouble())),
        Offset(s.width, y(i.toDouble())),
        grid,
      );
    }
    for (final m in masks) {
      final l = x(m.start), r = math.max(x(m.end), l + 1.5);
      final tint = m.workout ? _workout : _motion;
      c.drawRect(
        Rect.fromLTRB(l, y(3), r, y(0)),
        Paint()..color = tint.withValues(alpha: .12),
      );
      c.drawRect(Rect.fromLTRB(l, y(3) - 3, r, y(3)), Paint()..color = tint);
    }
    final e = edge;
    if (e != null) {
      final ex = x(e);
      final dash = Paint()
        ..color = Colors.white54
        ..strokeWidth = 1.2;
      for (double yy = 0; yy < s.height; yy += 7) {
        c.drawLine(
          Offset(ex, yy),
          Offset(ex, math.min(yy + 4, s.height)),
          dash,
        );
      }
    }
    final plot = Rect.fromLTRB(0, y(3), s.width, y(0));
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = compact ? 1.8 : 2
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..shader = _grade(plot);
    final path = Path();
    for (final (i, p) in plots.indexed) {
      final o = Offset(x(p.t), y(p.score));
      final joined = i > 0 && p.t - plots[i - 1].t <= 390;
      final nextJoined = i + 1 < plots.length && plots[i + 1].t - p.t <= 390;
      if (joined) {
        path.lineTo(o.dx, o.dy);
      } else {
        path.moveTo(o.dx, o.dy);
        if (!nextJoined) {
          c.drawCircle(o, compact ? 1.4 : 1.8, Paint()..color = _hue(p.score));
        }
      }
    }
    c.drawPath(path, stroke);
    if (compact && plots.isNotEmpty) {
      final last = plots.last;
      final lx = x(last.t);
      final dash = Paint()
        ..color = Colors.white38
        ..strokeWidth = 1;
      for (double yy = 0; yy < s.height; yy += 6) {
        c.drawLine(
          Offset(lx, yy),
          Offset(lx, math.min(yy + 3, s.height)),
          dash,
        );
      }
      final o = Offset(lx, y(last.score));
      c.drawCircle(o, 6, Paint()..color = _card);
      c.drawCircle(o, 4.5, Paint()..color = white);
    }
    final t = selectedT;
    if (t != null) {
      final sx = x(t);
      c.drawLine(
        Offset(sx, 0),
        Offset(sx, s.height),
        Paint()
          ..color = Colors.white38
          ..strokeWidth = 1.2,
      );
      final score = selectedScore;
      if (score != null) {
        final o = Offset(sx, y(score));
        c.drawCircle(o, 7, Paint()..color = sheet);
        c.drawCircle(o, 4.5, Paint()..color = _hue(score));
      }
    }
  }

  @override
  bool shouldRepaint(_Trace old) =>
      old.plots != plots ||
      old.masks != masks ||
      old.start != start ||
      old.span != span ||
      old.edge != edge ||
      old.selectedT != selectedT ||
      old.selectedScore != selectedScore;
}

class _Swatch extends StatelessWidget {
  final Color color;
  const _Swatch(this.color);
  @override
  Widget build(BuildContext context) => Container(
    width: 10,
    height: 10,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(2),
    ),
  );
}

class _MaskLegend extends StatelessWidget {
  final bool workout, motion;
  const _MaskLegend({required this.workout, required this.motion});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 34),
    child: Wrap(
      spacing: 16,
      runSpacing: 6,
      children: [
        for (final (on, label, color) in [
          (workout, stressWorkoutMaskLabel, _workout),
          (motion, stressMotionMaskLabel, _motion),
        ])
          if (on)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Swatch(color),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    style: body.copyWith(fontSize: 12, color: subtle),
                  ),
                ),
              ],
            ),
      ],
    ),
  );
}

class _TotalDay extends StatelessWidget {
  final StressDay? day;
  final List<StressPoint> points;
  const _TotalDay({required this.day, required this.points});
  @override
  Widget build(BuildContext context) {
    final d = day;
    final List<int> minutes;
    if (d != null) {
      minutes = [d.lowMin, d.mediumMin, d.highMin];
    } else {
      // Legacy points are five-minute windows each.
      minutes = [0, 0, 0];
      for (final p in points) {
        minutes[p.score.floor().clamp(0, 2)] += 5;
      }
    }
    final observed = minutes.fold<int>(0, (a, b) => a + b);
    const colors = [stressLowColor, stressMediumColor, stressHighColor];
    const labels = [stressBandLow, stressBandMedium, stressBandHigh];
    return _Card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(LucideIcons.gauge, color: subtle, size: 18),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  stressTotalDayHeading,
                  style: micro.copyWith(fontSize: 13, letterSpacing: 1.6),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (observed > 0) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: SizedBox(
                height: 14,
                child: Row(
                  children: [
                    for (final (i, m) in minutes.indexed)
                      if (m > 0) ...[
                        if (minutes.take(i).any((v) => v > 0))
                          const SizedBox(width: 3),
                        Expanded(
                          flex: m,
                          child: ColoredBox(color: colors[i]),
                        ),
                      ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (i, m) in minutes.indexed)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(right: i < 2 ? 8 : 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              formatStressMinutes(m),
                              style: title.copyWith(
                                fontSize: 26,
                                fontWeight: FontWeight.w700,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: .08),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '${(m * 100 / observed).round()}%',
                                style: body.copyWith(
                                  fontSize: 13,
                                  color: white,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Row(
                              children: [
                                _Swatch(colors[i]),
                                const SizedBox(width: 6),
                                Text(
                                  labels[i].toUpperCase(),
                                  style: micro.copyWith(
                                    color: subtle,
                                    fontSize: 12,
                                    letterSpacing: 1.4,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
          ],
          Text(
            d != null
                ? stressCoverageSummary(
                    observedMin: observed,
                    excludedMin: d.excludedMin,
                    noReadingMin: d.noReadingMin,
                  )
                : observed > 0
                ? stressRecordedWindowsCount(points.length)
                : stressNoObservedSummary,
            style: body.copyWith(color: subtle, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

class _ExcludedCard extends StatelessWidget {
  final List<StressMask> masks;
  final bool motionEstimate;
  const _ExcludedCard({required this.masks, required this.motionEstimate});
  @override
  Widget build(BuildContext context) => _Card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          stressExcludedSpansHeading,
          style: micro.copyWith(fontSize: 13, letterSpacing: 1.6),
        ),
        const SizedBox(height: 8),
        for (final m in masks)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                _Swatch(m.workout ? _workout : _motion),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    m.workout ? stressWorkoutMaskLabel : stressMotionMaskLabel,
                    style: body.copyWith(fontSize: 14),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    formatStressSpan(clockAt(m.start), clockAt(m.end)),
                    textAlign: TextAlign.end,
                    style: body.copyWith(
                      fontSize: 14,
                      color: white,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        Text(
          stressMaskedSpansNote,
          style: body.copyWith(color: subtle, fontSize: 12),
        ),
        if (motionEstimate) ...[
          const SizedBox(height: 6),
          Text(
            stressMotionEstimateNote,
            style: body.copyWith(color: subtle, fontSize: 12),
          ),
        ],
      ],
    ),
  );
}

class _Notes extends StatelessWidget {
  final List<String> notes;
  const _Notes(this.notes);
  @override
  Widget build(BuildContext context) => _Card(
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 2),
          child: Icon(LucideIcons.info, color: subtle, size: 16),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, n) in notes.indexed) ...[
                if (i > 0) const SizedBox(height: 6),
                Text(n, style: body.copyWith(color: subtle, fontSize: 12)),
              ],
            ],
          ),
        ),
      ],
    ),
    padding: const EdgeInsets.all(14),
  );
}

/// Health tab Stress Monitor preview (`10_nav2_Health_scroll2.png`):
/// TODAY'S HIGH STRESS duration on the left, a live colour-graded 0–3
/// sparkline on the right. Absent observations show "—", never 0:00 hrs.
class StressPreviewCard extends StatelessWidget {
  final StressDay? day;
  final StressPoint? live;
  final VoidCallback? onTap;
  const StressPreviewCard({
    super.key,
    required this.day,
    this.live,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final d = day;
    final observed = d == null ? 0 : d.lowMin + d.mediumMin + d.highMin;
    final text = healthHighStressText(
      observedMin: observed,
      highMin: d?.highMin ?? 0,
    );
    const unit = ' hrs';
    final hasUnit = text.endsWith(unit);
    final number = hasUnit
        ? text.substring(0, text.length - unit.length)
        : text;
    final plots = d == null
        ? const <_Plot>[]
        : _plotsOf(d.points, live, kStressSlotSec ~/ 2);
    final start = d?.start ?? 0;
    final end = d == null
        ? 1
        : [
            d.throughTs,
            if (plots.isNotEmpty) plots.last.t,
            start + 3600,
          ].reduce(math.max);
    return Semantics(
      button: onTap != null,
      label: '$healthStressPreviewTitle. $healthTodaysHighStressHeading $text',
      excludeSemantics: true,
      child: _Card(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    healthStressPreviewTitle,
                    style: micro.copyWith(fontSize: 14, letterSpacing: 1.8),
                  ),
                ),
                const Icon(LucideIcons.chevronRight, color: subtle, size: 20),
              ],
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  flex: 5,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        healthTodaysHighStressHeading,
                        style: micro.copyWith(
                          color: subtle,
                          fontSize: 12,
                          letterSpacing: 1.4,
                        ),
                      ),
                      const SizedBox(height: 4),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text.rich(
                          TextSpan(
                            text: number,
                            children: [
                              if (hasUnit)
                                TextSpan(
                                  text: unit,
                                  style: body.copyWith(
                                    fontSize: 18,
                                    color: subtle,
                                  ),
                                ),
                            ],
                          ),
                          style: title.copyWith(
                            fontSize: 38,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      if (observed <= 0)
                        Text(
                          healthHighStressEmptyNote,
                          style: body.copyWith(color: subtle, fontSize: 12),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 6,
                  child: SizedBox(
                    height: 84,
                    child: RepaintBoundary(
                      child: CustomPaint(
                        key: const Key('stress-preview-trace'),
                        painter: _Trace(
                          plots: plots,
                          masks: const [],
                          start: start,
                          span: math.max(end - start, 1),
                          compact: true,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
        tap: onTap,
      ),
    );
  }
}
