// Healthspan UI (Slice U2): the Health tab hero and the full 9-pillar screen.
//
// Standalone and callback-driven. Nothing here reads the database or the
// clock except the lean mass sheet, which needs today's date. Every string
// comes from healthspan_copy.dart or from MaterialLocalizations.
//
// States, shared by both widgets:
//   data == null && !failed  loading
//   failed                   retryable error (wins over stale data)
//   vitalsOnly               pillar readings only, no age, pace or impact
//   otherwise                ready, and each missing figure says why
//
// The orb drifts for as long as it is on screen, so `pumpAndSettle` never
// returns in a test unless MediaQuery.disableAnimations is set.

import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../data/day_label.dart';
import '../ui2/theme.dart' show Motion, buildTheme;
import 'face.dart';
import 'healthspan.dart';
import 'healthspan_copy.dart';

const _gain =
        Color(0xff12d674), // younger, slower, lowers the age
    _cost =
        Color(0xfff5a623), // older, faster, adds to the age
    _dim = Color(0xff9aa4ab),
    _link = Color(0xff6db3ee),
    _card = Color(0xff262c2f),
    _cardOpen = Color(0xff1b2023);

const _tabular = [FontFeature.tabularFigures()];

/// The saved manual entry, as `readSavedLeanMass` returns it.
typedef LeanMassEntry = ({double kg, String day});

/// Matches `saveLeanMass`. A null [kg] clears the entry. Returns false when
/// nothing was stored.
typedef SaveLeanMass =
    Future<bool> Function({required double? kg, required String measuredDay});

enum _Tone {
  older(Color(0xff8f8860), Color(0xffe2951f), Color(0xfff3e39a)),
  younger(Color(0xff4f8f8c), Color(0xff12c377), Color(0xff8ff0c4)),
  neutral(Color(0xff59636a), Color(0xff8793a0), Color(0xffc4ccd2));

  const _Tone(this.top, this.bottom, this.ink);
  final Color top, bottom, ink;

  /// Judged at display precision, so the colour never contradicts the words.
  static _Tone of(double? offset) {
    if (offset == null || !offset.isFinite) return neutral;
    final shown = double.parse(offset.toStringAsFixed(1));
    return shown == 0
        ? neutral
        : shown < 0
        ? younger
        : older;
  }
}

/// Splits a locked `"3.1 YEARS OLDER"` into its figure and its words. A string
/// with no leading figure (`"MATCHES AGE"`, `"—"`) keeps its words only.
(String?, String) _figureAndWords(String text) {
  final cut = text.indexOf(' ');
  if (cut < 0 || double.tryParse(text.substring(0, cut)) == null) {
    return (null, text);
  }
  return (text.substring(0, cut), text.substring(cut + 1));
}

// ── Age orb ─────────────────────────────────────────────────────────────────

/// The particle orb. [detail] is how much of the "years younger/older" line is
/// showing: 1 in the hero, 0 in the pinned summary where it has its own column.
class _AgeOrb extends StatefulWidget {
  const _AgeOrb({
    required this.data,
    required this.size,
    this.detail = 1,
    this.onTap,
  });
  final Healthspan? data;
  final double size, detail;
  final VoidCallback? onTap;

  @override
  State<_AgeOrb> createState() => _AgeOrbState();
}

class _AgeOrbState extends State<_AgeOrb> with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 24),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!Motion.enabled(context)) {
      _clock
        ..stop()
        ..value = 0;
    } else if (!_clock.isAnimating) {
      _clock.repeat();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final tone = _Tone.of(data?.offsetYears);
    final age = HealthspanCopy.physiologicalAgeValue(data?.physiologicalAge);
    final delta = HealthspanCopy.ageDeltaText(data?.offsetYears);
    return Semantics(
      container: true,
      button: widget.onTap != null,
      onTap: widget.onTap,
      label: data == null
          ? HealthspanCopy.rymeAgeLabel
          : '${HealthspanCopy.rymeAgeLabel} $age, $delta',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: SizedBox.square(
          dimension: widget.size,
          child: Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                child: CustomPaint(
                  painter: _OrbPainter(
                    _clock,
                    tone,
                    healthspanPacePosition(data?.pace),
                  ),
                ),
              ),
              Center(
                child: SizedBox(
                  width: widget.size * .62,
                  child: data == null
                      ? const Center(
                          child: SizedBox.square(
                            dimension: 26,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: _dim,
                            ),
                          ),
                        )
                      : FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                age,
                                style: TextStyle(
                                  fontSize: widget.size * .19,
                                  height: 1.1,
                                  letterSpacing: -widget.size * .005,
                                  fontWeight: FontWeight.w800,
                                  color: white,
                                  fontFeatures: _tabular,
                                ),
                              ),
                              Text(
                                HealthspanCopy.rymeAgeLabel,
                                style: micro.copyWith(
                                  fontSize: 9 + widget.size * .018,
                                  color: const Color(0xffb9c1c7),
                                ),
                              ),
                              if (widget.detail > 0)
                                ClipRect(
                                  child: Align(
                                    heightFactor: widget.detail,
                                    child: Opacity(
                                      opacity: widget.detail,
                                      child: Padding(
                                        padding: const EdgeInsets.only(top: 8),
                                        child: Text(
                                          delta,
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w700,
                                            color: tone.ink,
                                            fontFeatures: _tabular,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

typedef _Mote = ({
  double angle,
  double reach,
  double size,
  double alpha,
  int spin,
});

/// Fixed seed: the cloud is decoration and must not look like data changing.
final List<_Mote> _motes = () {
  final r = math.Random(584);
  return [
    for (var i = 0; i < 230; i++)
      (
        angle: r.nextDouble() * 2 * math.pi,
        // Crowded at the rim, sparse behind the numeral.
        reach: 1 - .52 * math.pow(r.nextDouble(), 1.9).toDouble(),
        size: i % 9 == 0
            ? 2.6 + r.nextDouble() * 1.6
            : .5 + r.nextDouble() * 1.3,
        alpha: i % 9 == 0
            ? .22 + r.nextDouble() * .2
            : .4 + r.nextDouble() * .6,
        spin: r.nextBool() ? 1 : -1,
      ),
  ];
}();

/// An outline that is a circle at the slow end of the ruler and lopsided at
/// the fast end. [turn] is 0..1 and every term completes whole cycles, so the
/// loop has no seam.
Path _blob(Offset c, double radius, double pace, double turn) {
  final a = turn * 2 * math.pi, amp = .006 + .05 * pace;
  final path = Path();
  const steps = 90;
  for (var i = 0; i <= steps; i++) {
    final th = 2 * math.pi * i / steps;
    final wobble =
        .5 * math.sin(2 * th + a) +
        .34 * math.sin(3 * th - a + 1.3) +
        .16 * math.sin(5 * th + 2 * a + .4);
    final r = radius * (1 - amp + amp * wobble);
    final p = c + Offset(math.cos(th) * r, math.sin(th) * r);
    i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
  }
  return path..close();
}

class _OrbPainter extends CustomPainter {
  _OrbPainter(this.clock, this.tone, this.pace) : super(repaint: clock);
  final Animation<double> clock;
  final _Tone tone;

  /// 0..1 along the ruler, or null when there is no pace to show.
  final double? pace;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero), radius = size.width / 2;
    final box = Rect.fromCircle(center: c, radius: radius);
    final outline = _blob(c, radius, pace ?? 0, clock.value);

    // A dark surround, so rows passing under the pinned orb fade out, then
    // the glow. Gradients, because a blurred mask would be re-rasterised on
    // every frame.
    for (final (reach, color, mid) in [
      (1.3, Colors.black.withValues(alpha: .8), .7),
      (
        1.26,
        Color.lerp(tone.bottom, tone.top, .4)!.withValues(alpha: .26),
        .74,
      ),
    ]) {
      canvas.drawCircle(
        c,
        radius * reach,
        Paint()
          ..shader = RadialGradient(
            colors: [
              color,
              color.withValues(alpha: color.a * .3),
              color.withValues(alpha: 0),
            ],
            stops: [mid, (1 + mid) / 2, 1],
          ).createShader(Rect.fromCircle(center: c, radius: radius * reach)),
      );
    }

    final rim = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [tone.top, tone.bottom],
    ).createShader(box);
    canvas
      ..save()
      ..clipPath(outline)
      ..drawRect(box, Paint()..shader = rim)
      ..drawRect(
        box,
        Paint()
          ..shader = const RadialGradient(
            colors: [Colors.black, Colors.black, Color(0x59000000)],
            stops: [0, .56, 1],
          ).createShader(box),
      );
    final spark = Paint();
    for (final m in _motes) {
      final turn = clock.value * 2 * math.pi;
      final th = m.angle + .16 * math.sin(turn + m.angle * 3) * m.spin;
      final reach = m.reach + .025 * math.sin(2 * turn + m.angle * 5);
      spark.color = Color.lerp(
        tone.ink,
        tone.bottom,
        .35 * (math.sin(th) + 1) / 2,
      )!.withValues(alpha: m.alpha);
      canvas.drawCircle(
        c + Offset(math.cos(th), math.sin(th)) * radius * reach,
        m.size * size.width / 270,
        spark,
      );
    }
    canvas
      ..restore()
      ..drawPath(
        outline,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..shader = rim,
      );
  }

  @override
  bool shouldRepaint(_OrbPainter old) => tone != old.tone || pace != old.pace;
}

// ── Pace of Aging ───────────────────────────────────────────────────────────

/// One line of text centred on [x] and kept inside the available [width].
class _Anchored extends StatelessWidget {
  const _Anchored(this.span, {required this.x, required this.width});
  final InlineSpan span;
  final double x, width;

  @override
  Widget build(BuildContext context) {
    final w = TextPainter.computeWidth(
      text: TextSpan(
        style: DefaultTextStyle.of(context).style,
        children: [span],
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    final left = (x - w / 2).clamp(0.0, math.max(0.0, width - w)).toDouble();
    return Padding(
      padding: EdgeInsets.only(left: left),
      child: Text.rich(span),
    );
  }
}

class _PaceRuler extends StatelessWidget {
  const _PaceRuler(this.data);
  final Healthspan? data;

  @override
  Widget build(BuildContext context) {
    final at = healthspanPacePosition(data?.pace);
    final text = HealthspanCopy.paceValueText(
      data?.pace,
      clamped: data?.paceClamped ?? false,
    );
    final end = body.copyWith(fontSize: 13, color: _dim);
    final tick = end.copyWith(fontSize: 12, fontFeatures: _tabular);
    final slow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _PaceMark(0),
        const SizedBox(width: 5),
        Text(HealthspanCopy.paceSlow, style: end),
      ],
    );
    final fast = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(HealthspanCopy.paceFast, style: end),
        const SizedBox(width: 5),
        const _PaceMark(1),
      ],
    );
    return Semantics(
      container: true,
      label: data == null
          ? HealthspanCopy.paceOfAgingTitle
          : '${HealthspanCopy.paceOfAgingTitle} $text',
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          final value = data == null
              ? const SizedBox(height: 30)
              : _Anchored(
                  TextSpan(
                    text: text,
                    style: TextStyle(
                      fontSize: 24,
                      height: 1.25,
                      fontWeight: FontWeight.w800,
                      color: at == null ? _dim : white,
                      fontFeatures: _tabular,
                    ),
                  ),
                  x: w * (at ?? .5),
                  width: w,
                );
          // The figure shares the Slow / Fast line, as WHOOP draws it, until
          // it would run into one of those words.
          final shares =
              (at == null || at > .3 && at < .7) &&
              MediaQuery.textScalerOf(context).scale(10) <= 13;
          final ends = Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [slow, fast],
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (shares) Stack(children: [ends, value]) else ...[ends, value],
              const SizedBox(height: 4),
              RepaintBoundary(
                child: SizedBox(
                  height: 32,
                  child: CustomPaint(painter: _RulerPainter(at)),
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(HealthspanCopy.paceMinTick, style: tick),
                  ),
                  Text(HealthspanCopy.paceCenterTick, style: tick),
                  Expanded(
                    child: Text(
                      HealthspanCopy.paceMaxTick,
                      style: tick,
                      textAlign: TextAlign.end,
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The round Slow and lopsided Fast glyphs at the ends of the ruler.
class _PaceMark extends StatelessWidget {
  const _PaceMark(this.pace);
  final double pace;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 14,
    child: CustomPaint(painter: _MarkPainter(pace)),
  );
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.pace);
  final double pace;
  @override
  void paint(Canvas canvas, Size size) {
    // Pushed past the orb's range so the shape still reads at 14 px.
    final path = _blob(size.center(Offset.zero), 6.5, pace * 4, .12);
    canvas
      ..drawPath(path, Paint()..color = const Color(0xff4b5358))
      ..drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = _dim,
      );
  }

  @override
  bool shouldRepaint(_MarkPainter old) => pace != old.pace;
}

class _RulerPainter extends CustomPainter {
  const _RulerPainter(this.at);
  final double? at;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()..strokeWidth = 1.5;
    // One tick per 0.05x. Every 20th is a whole number on the scale.
    for (var i = 0; i <= 80; i++) {
      final x = .75 + (size.width - 1.5) * i / 80;
      pen.color = i % 20 == 0
          ? const Color(0xff8a949b)
          : const Color(0xff3c4449);
      canvas.drawLine(Offset(x, 4), Offset(x, size.height - 4), pen);
    }
    if (at case final at?) {
      final x = 1.25 + (size.width - 2.5) * at;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()
          ..color = white
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(_RulerPainter old) => at != old.at;
}

class _PaceSection extends StatelessWidget {
  const _PaceSection(this.data);
  final Healthspan? data;

  @override
  Widget build(BuildContext context) {
    final data = this.data;
    final direction = HealthspanCopy.paceDirectionText(
      pace: data?.pace,
      previousPace: data?.previousPace,
    );
    final slower = HealthspanCopy.paceIsSlower(
      pace: data?.pace,
      previousPace: data?.previousPace,
    );
    final tint = slower == true ? _gain : _cost;
    final note = body.copyWith(fontSize: 12, color: _dim);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 8,
          spacing: 8,
          children: [
            Text(
              HealthspanCopy.paceOfAgingTitle,
              style: micro.copyWith(fontSize: 13),
            ),
            if (direction != null)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: .16),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  child: Text(
                    direction,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: tint,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 18),
        _PaceRuler(data),
        if (data != null) ...[
          const SizedBox(height: 14),
          if (data.pace == null && data.paceReason != null) ...[
            Text(data.paceReason!, style: body.copyWith(fontSize: 13)),
            const SizedBox(height: 6),
          ],
          Text(HealthspanCopy.paceFormulaDisclosure, style: note),
        ],
      ],
    );
  }
}

// ── Shared message panels ───────────────────────────────────────────────────

class _Notice extends StatelessWidget {
  const _Notice(this.heading, this.text, {this.onRetry});
  final String heading, text;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => Panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(heading, style: title.copyWith(fontSize: 17)),
        const SizedBox(height: 6),
        Text(text, style: body.copyWith(fontSize: 14, color: subtle)),
        if (onRetry != null) ...[
          const SizedBox(height: 14),
          _WideButton(HealthspanCopy.retryAction, onRetry),
        ],
      ],
    ),
    color: _card,
  );
}

class _WideButton extends StatelessWidget {
  const _WideButton(this.label, this.onTap);
  final String label;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onTap,
    style: TextButton.styleFrom(
      backgroundColor: const Color(0xff3b4245),
      foregroundColor: white,
      minimumSize: const Size.fromHeight(44),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ),
    child: Text(
      label,
      style: micro.copyWith(fontSize: 13),
      textAlign: TextAlign.center,
    ),
  );
}

// ── Health tab hero ─────────────────────────────────────────────────────────

/// Age orb, Pace of Aging card and **GO TO HEALTHSPAN** for the Health tab.
/// Transparent, so it takes the page's own backdrop.
class HealthspanHeroCard extends StatelessWidget {
  const HealthspanHeroCard({
    super.key,
    required this.data,
    this.failed = false,
    this.vitalsOnly = false,
    this.onOpenDetail,
    this.onRetry,
  });

  /// Null while loading.
  final Healthspan? data;
  final bool failed, vitalsOnly;
  final VoidCallback? onOpenDetail, onRetry;

  @override
  Widget build(BuildContext context) {
    if (failed) {
      return _Notice(
        HealthspanCopy.loadErrorTitle,
        HealthspanCopy.loadErrorBody,
        onRetry: onRetry,
      );
    }
    final open = _WideButton(HealthspanCopy.goToHealthspan, onOpenDetail);
    if (vitalsOnly) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Notice(
            HealthspanCopy.vitalsOnlyTitle,
            HealthspanCopy.vitalsOnlyBody,
          ),
          const SizedBox(height: 10),
          open,
        ],
      );
    }
    final data = this.data;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 28),
        Center(
          child: LayoutBuilder(
            builder: (context, box) => _AgeOrb(
              data: data,
              size: math.min(box.maxWidth * .56, 232),
              onTap: onOpenDetail,
            ),
          ),
        ),
        const SizedBox(height: 24),
        if (data != null &&
            data.physiologicalAge == null &&
            data.ageReason != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Text(
              data.ageReason!,
              style: body.copyWith(fontSize: 13, color: subtle),
              textAlign: TextAlign.center,
            ),
          ),
        DecoratedBox(
          decoration: const BoxDecoration(
            borderRadius: curve,
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x00262c2f), _card],
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [_PaceSection(data), const SizedBox(height: 16), open],
            ),
          ),
        ),
      ],
    );
  }
}

// ── Full screen ─────────────────────────────────────────────────────────────

/// The full Healthspan screen. The caller owns loading, the selected week and
/// persistence, and passes new [data] after each change.
class HealthspanDetailScreen extends StatefulWidget {
  const HealthspanDetailScreen({
    super.key,
    required this.data,
    this.failed = false,
    this.vitalsOnly = false,
    this.through,
    this.onPreviousWindow,
    this.onNextWindow,
    this.onRefresh,
    this.onViewTrend,
    this.leanMass,
    this.hasProfileHeight = true,
    this.onSaveLeanMass,
  });

  /// Null while loading.
  final Healthspan? data;
  final bool failed, vitalsOnly;

  /// Last local day of the shown window (`YYYY-MM-DD`). Null hides the week
  /// switcher.
  final String? through;

  /// Null draws that arrow disabled.
  final VoidCallback? onPreviousWindow, onNextWindow;

  /// Runs on pull to refresh and on Try again.
  final Future<void> Function()? onRefresh;

  /// Null hides **VIEW TREND**.
  final ValueChanged<Pillar>? onViewTrend;

  final LeanMassEntry? leanMass;
  final bool hasProfileHeight;

  /// Null makes the Lean Body Mass row read-only.
  final SaveLeanMass? onSaveLeanMass;

  @override
  State<HealthspanDetailScreen> createState() => _HealthspanDetailScreenState();
}

class _HealthspanDetailScreenState extends State<HealthspanDetailScreen> {
  // WHOOP opens with its first row expanded.
  final _open = {kSleepPillars.first};

  Future<void> _sheet(Widget child) => showModalBottomSheet<void>(
    context: context,
    backgroundColor: tile,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => Theme(data: buildTheme(Brightness.dark), child: child),
  );

  void _editLeanMass() => _sheet(
    _LeanMassSheet(
      saved: widget.leanMass,
      hasProfileHeight: widget.hasProfileHeight,
      onSave: widget.onSaveLeanMass!,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final data = widget.failed ? null : widget.data;
    final showOrb = !widget.failed && !widget.vitalsOnly;
    final media = MediaQuery.of(context);
    Widget scroll = CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverPersistentHeader(
          pinned: true,
          delegate: _Header(
            data: data,
            showOrb: showOrb,
            safeTop: media.padding.top,
            fullOrb: math.min(media.size.width * .77, media.size.height * .42),
            week: _week(context),
            onPrevious: widget.onPreviousWindow,
            onNext: widget.onNextWindow,
            onInfo: () => _sheet(const _MethodSheet()),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 32 + media.padding.bottom),
          sliver: SliverList.list(
            children: [
              if (widget.failed)
                _Notice(
                  HealthspanCopy.loadErrorTitle,
                  HealthspanCopy.loadErrorBody,
                  onRetry: widget.onRefresh == null
                      ? null
                      : () => widget.onRefresh!(),
                )
              else ...[
                if (widget.vitalsOnly)
                  const _Notice(
                    HealthspanCopy.vitalsOnlyTitle,
                    HealthspanCopy.vitalsOnlyBody,
                  )
                else ...[
                  if (data != null &&
                      data.physiologicalAge == null &&
                      data.ageReason != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 20),
                      child: Text(
                        data.ageReason!,
                        style: body.copyWith(fontSize: 13, color: subtle),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  _PaceSection(data),
                ],
                for (final (group, pillars) in const [
                  (PillarGroup.sleep, kSleepPillars),
                  (PillarGroup.strain, kStrainPillars),
                  (PillarGroup.fitness, kFitnessPillars),
                ])
                  _group(group, pillars, data),
              ],
            ],
          ),
        ),
      ],
    );
    if (widget.onRefresh case final refresh?) {
      scroll = RefreshIndicator(
        onRefresh: refresh,
        edgeOffset: media.padding.top + 52,
        color: white,
        backgroundColor: tile,
        child: scroll,
      );
    }
    return Scaffold(backgroundColor: sheet, body: scroll);
  }

  /// `"DEC 21 - DEC 27"`, or null without a valid [HealthspanDetailScreen.through].
  String? _week(BuildContext context) {
    final through = widget.through;
    final from = through == null ? null : dayLabelBefore(through, 6);
    if (from == null) return null;
    final l = MaterialLocalizations.of(context);
    String show(String day) =>
        l.formatShortMonthDay(DateTime.parse(day)).toUpperCase();
    return '${show(from)} - ${show(through!)}';
  }

  Widget _group(PillarGroup group, List<Pillar> pillars, Healthspan? data) {
    PillarResult? find(List<PillarResult>? rows, Pillar p) =>
        rows?.where((r) => r.pillar == p).firstOrNull;
    final (six, thirty) = _legend;
    return Padding(
      padding: const EdgeInsets.only(top: 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Semantics(
                header: true,
                child: Text(
                  HealthspanCopy.groupTitle(group),
                  style: title.copyWith(fontSize: 23),
                ),
              ),
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: six),
                    const TextSpan(
                      text: '|',
                      style: TextStyle(color: Color(0xff4b5358)),
                    ),
                    TextSpan(
                      text: thirty,
                      style: const TextStyle(color: _dim),
                    ),
                  ],
                ),
                style: body.copyWith(fontSize: 13),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Material(
            color: _card,
            borderRadius: curve,
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, p) in pillars.indexed)
                  _PillarRow(
                    key: ValueKey(p),
                    pillar: p,
                    baseline: find(data?.baseline, p),
                    recent: find(data?.recent, p),
                    loading: data == null,
                    vitalsOnly: widget.vitalsOnly,
                    divider: i > 0,
                    open: data != null && _open.contains(p),
                    onToggle: () => setState(
                      () => _open.contains(p) ? _open.remove(p) : _open.add(p),
                    ),
                    leanMass: p == Pillar.leanMass ? widget.leanMass : null,
                    onEdit:
                        p == Pillar.leanMass && widget.onSaveLeanMass != null
                        ? _editLeanMass
                        : null,
                    onViewTrend: widget.onViewTrend == null
                        ? null
                        : () => widget.onViewTrend!(p),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The two halves of the locked legend, glyphs included.
final (String, String) _legend = () {
  final cut = HealthspanCopy.groupLegend.indexOf('|');
  return (
    HealthspanCopy.groupLegend.substring(0, cut),
    HealthspanCopy.groupLegend.substring(cut + 1),
  );
}();

/// `"6 Month avg."` and `"30 Day avg."`, without the glyphs.
final _sixMonth = _legend.$1.replaceFirst('▼', '').trim();
final _thirtyDay = _legend.$2.replaceFirst('▲', '').trim();

// ── Collapsing header ───────────────────────────────────────────────────────

class _Header extends SliverPersistentHeaderDelegate {
  const _Header({
    required this.data,
    required this.showOrb,
    required this.safeTop,
    required this.fullOrb,
    required this.week,
    required this.onPrevious,
    required this.onNext,
    required this.onInfo,
  });
  final Healthspan? data;
  final bool showOrb;
  final double safeTop, fullOrb;
  final String? week;
  final VoidCallback? onPrevious, onNext;
  final VoidCallback onInfo;

  static const _bar = 52.0, _switcher = 46.0, _miniOrb = 118.0, _miniTop = 26.0;

  double get _fullTop => safeTop + _bar + (week == null ? 20 : _switcher + 26);

  @override
  double get minExtent => showOrb
      ? safeTop + _miniTop + _miniOrb + 8
      : safeTop + _bar + (week == null ? 0 : _switcher);

  @override
  double get maxExtent => showOrb ? _fullTop + fullOrb + 20 : minExtent;

  @override
  Widget build(BuildContext context, double shrink, bool overlaps) {
    final range = maxExtent - minExtent;
    final t = range <= 0 ? 0.0 : (shrink / range).clamp(0.0, 1.0).toDouble();
    final leaving = showOrb ? (1 - t / .35).clamp(0.0, 1.0).toDouble() : 1.0;
    final arriving = ((t - .7) / .3).clamp(0.0, 1.0).toDouble();
    final canvasTop = showOrb ? Color.lerp(Colors.black, sheet, t)! : sheet;
    final subtitle = data == null || !showOrb
        ? null
        : HealthspanCopy.headerSubtitle(data!.scoredPillars);

    // A fixed-height bar, so type grows to 1.3x here and freely in the list.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Stack(
        children: [
          // Opaque behind the summary, clear behind the orb's overhang, so
          // rows fade out beneath it. Taps in the clear part reach the rows.
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      canvasTop,
                      if (showOrb) Color.lerp(Colors.black, sheet, t)!,
                      showOrb ? sheet.withValues(alpha: 1 - t) : sheet,
                    ],
                    stops: [0, if (showOrb) .72, 1],
                  ),
                ),
              ),
            ),
          ),
          if (showOrb) ...[
            Positioned(
              top: lerpDouble(_fullTop, safeTop + _miniTop, t),
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: _AgeOrb(
                    data: data,
                    size: lerpDouble(fullOrb, _miniOrb, t)!,
                    detail: 1 - arriving,
                  ),
                ),
              ),
            ),
            if (arriving > 0 && data != null) _summary(arriving),
          ],
          Positioned(
            top: safeTop,
            left: 4,
            right: 4,
            height: _bar,
            child: Row(
              children: [
                IconButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  onPressed: () => Navigator.maybePop(context),
                  icon: const Icon(
                    LucideIcons.chevronLeft,
                    color: white,
                    size: 30,
                  ),
                ),
                Expanded(
                  child: Opacity(
                    opacity: leaving,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        children: [
                          Text(
                            HealthspanCopy.healthspanTitle,
                            style: micro.copyWith(fontSize: 14),
                          ),
                          if (subtitle != null)
                            Text(
                              subtitle,
                              style: micro.copyWith(fontSize: 11, color: _dim),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: HealthspanCopy.methodInfoTooltip,
                  onPressed: onInfo,
                  icon: const Icon(LucideIcons.info, color: subtle),
                ),
              ],
            ),
          ),
          if (week case final week? when leaving > 0)
            Positioned(
              top: safeTop + _bar,
              left: 16,
              right: 16,
              height: _switcher,
              child: Opacity(
                opacity: leaving,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    children: [
                      _arrow(
                        HealthspanCopy.previousWindowTooltip,
                        LucideIcons.chevronLeft,
                        onPrevious,
                      ),
                      Text(week, style: micro.copyWith(fontSize: 13)),
                      _arrow(
                        HealthspanCopy.nextWindowTooltip,
                        LucideIcons.chevronRight,
                        onNext,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _arrow(String tooltip, IconData icon, VoidCallback? onTap) =>
      IconButton(
        tooltip: tooltip,
        onPressed: onTap,
        color: white,
        disabledColor: const Color(0xff4b5358),
        icon: Icon(icon, size: 20),
      );

  /// `3.1 YEARS OLDER | orb | 1.4× PACE OF AGING`.
  Widget _summary(double opacity) {
    final (figure, words) = _figureAndWords(
      HealthspanCopy.collapsedAgeDeltaText(data!.offsetYears),
    );
    final missing = words == HealthspanCopy.absentValue;
    Widget side(String? value, String? label, Color color) => Expanded(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          children: [
            if (value != null)
              Text(
                value,
                style: TextStyle(
                  fontSize: 20,
                  height: 1.2,
                  fontWeight: FontWeight.w800,
                  color: color,
                  fontFeatures: _tabular,
                ),
              ),
            if (label != null)
              Text(
                label,
                style: micro.copyWith(color: const Color(0xffb9c1c7)),
              ),
          ],
        ),
      ),
    );
    return Positioned(
      top: safeTop + _bar,
      left: 14,
      right: 14,
      height: 48,
      child: IgnorePointer(
        child: Opacity(
          opacity: opacity,
          child: Row(
            children: [
              side(
                missing ? words : figure,
                missing ? null : words,
                _Tone.of(data!.offsetYears).ink,
              ),
              const SizedBox(width: _miniOrb + 12),
              side(
                HealthspanCopy.paceValueText(
                  data!.pace,
                  clamped: data!.paceClamped,
                ),
                HealthspanCopy.paceOfAgingTitle,
                white,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(_Header old) => true;
}

// ── Pillar row ──────────────────────────────────────────────────────────────

class _PillarRow extends StatelessWidget {
  const _PillarRow({
    super.key,
    required this.pillar,
    required this.baseline,
    required this.recent,
    required this.loading,
    required this.vitalsOnly,
    required this.divider,
    required this.open,
    required this.onToggle,
    required this.leanMass,
    required this.onEdit,
    required this.onViewTrend,
  });
  final Pillar pillar;
  final PillarResult? baseline, recent;
  final bool loading, vitalsOnly, divider, open;
  final VoidCallback onToggle;
  final LeanMassEntry? leanMass;
  final VoidCallback? onEdit, onViewTrend;

  @override
  Widget build(BuildContext context) {
    final l = MaterialLocalizations.of(context);
    final row = InkWell(
      onTap: loading ? null : onEdit ?? onToggle,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    HealthspanCopy.pillarTitle(pillar),
                    style: micro.copyWith(fontSize: 13),
                  ),
                ),
                // Always present, so a row keeps its height once data lands.
                Transform.translate(
                  offset: const Offset(12, 0),
                  child: IconButton(
                    tooltip: open
                        ? l.expandedIconTapHint
                        : l.collapsedIconTapHint,
                    onPressed: loading ? null : onToggle,
                    color: subtle,
                    disabledColor: const Color(0xff4b5358),
                    icon: Icon(
                      open ? LucideIcons.chevronUp : LucideIcons.chevronDown,
                      size: 20,
                    ),
                  ),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: _PillarBar(
                    pillar: pillar,
                    six: baseline?.value,
                    thirty: recent?.value,
                    loading: loading,
                    plain: vitalsOnly,
                    open: open,
                    editable: onEdit != null,
                  ),
                ),
                if (!vitalsOnly) ...[
                  const SizedBox(width: 14),
                  _Impact(loading ? null : baseline),
                ],
              ],
            ),
          ],
        ),
      ),
    );
    final detail = open && baseline != null
        ? _explain(context, baseline!)
        : const SizedBox(width: double.infinity);
    return Material(
      color: open ? _cardOpen : _card,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (divider)
            const Divider(
              height: 1,
              indent: 16,
              endIndent: 16,
              color: Color(0xff3a4145),
            ),
          row,
          // Not a zero duration for reduced motion: RenderAnimatedSize then
          // finishes inside its own layout and throws.
          if (Motion.enabled(context))
            AnimatedSize(
              duration: Motion.base,
              curve: Curves.easeOut,
              alignment: Alignment.topCenter,
              child: detail,
            )
          else
            detail,
        ],
      ),
    );
  }

  Widget _explain(BuildContext context, PillarResult r) {
    final l = MaterialLocalizations.of(context);
    final note = body.copyWith(fontSize: 12, color: _dim);
    // Sleep hours and strength are the two pillars whose imported days enter
    // the score, and their validDays already include them (healthspan.dart,
    // `countsImported`).
    final counted = pillar == Pillar.sleepHours || pillar == Pillar.strength;
    final recentReason = recent?.value == null ? recent?.reason : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The headline judges the age effect, which vitals only mode hides.
          if (!vitalsOnly) ...[
            Text(
              HealthspanCopy.pillarStatusHeadline(r),
              style: title.copyWith(fontSize: 16),
            ),
            const SizedBox(height: 6),
          ],
          Text(
            HealthspanCopy.pillarExplanation(pillar),
            style: body.copyWith(color: const Color(0xffc4ccd2)),
          ),
          const SizedBox(height: 12),
          if (!r.scored && r.reason != null) Text(r.reason!, style: note),
          if (recentReason != null && recentReason != r.reason)
            Text('$_thirtyDay $recentReason', style: note),
          // A manual entry is not a day of wear, so lean mass shows the entry.
          if (pillar != Pillar.leanMass)
            Text(
              HealthspanCopy.dataCompositionText(
                nativeDays: counted
                    ? r.validDays - r.importedDays
                    : r.validDays,
                importedDays: r.importedDays,
                importedIncluded: counted,
              ),
              style: note,
            )
          else if (leanMass case final entry?) ...[
            Text(
              '${HealthspanCopy.leanMassKgLabel}: ${entry.kg.toStringAsFixed(1)}',
              style: note,
            ),
            Text(
              '${HealthspanCopy.leanMassDateLabel}: '
              '${l.formatShortDate(DateTime.parse(entry.day))}',
              style: note,
            ),
          ],
          if (onViewTrend != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: onViewTrend,
                style: TextButton.styleFrom(
                  foregroundColor: _link,
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(44, 44),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      HealthspanCopy.viewTrendAction,
                      style: micro.copyWith(fontSize: 13, color: _link),
                    ),
                    const SizedBox(width: 8),
                    const Icon(LucideIcons.arrowRight, size: 17),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// `-1.1` over `years`. Null while loading, which reserves the space.
class _Impact extends StatelessWidget {
  const _Impact(this.result);
  final PillarResult? result;

  @override
  Widget build(BuildContext context) {
    final text = result == null
        ? ''
        : HealthspanCopy.formatImpactYears(result!);
    final cut = text.lastIndexOf(' ');
    final counts = result != null && result!.scored && result!.verified;
    final color = switch (_Tone.of(counts ? result!.years : null)) {
      _Tone.younger => _gain,
      _Tone.older => _cost,
      _Tone.neutral => subtle,
    };
    return SizedBox(
      width: 50,
      child: cut < 0
          ? null
          : Semantics(
              label: text,
              excludeSemantics: true,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      text.substring(0, cut),
                      style: TextStyle(
                        fontSize: 20,
                        height: 1.2,
                        fontWeight: FontWeight.w800,
                        color: color,
                        fontFeatures: _tabular,
                      ),
                    ),
                    Text(
                      text.substring(cut + 1),
                      style: body.copyWith(fontSize: 13, color: _dim),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

/// Amber to emerald in ten steps, dim in the middle. [lowerIsBetter] mirrors
/// it. [grey] keeps the same ramp without a judgement.
@visibleForTesting
List<Color> pillarBarColors({
  required bool lowerIsBetter,
  required bool grey,
  Pillar? pillar,
}) {
  if (!grey && (pillar == Pillar.sleepHours || pillar == Pillar.strength)) {
    // The ten stops include 7 h and 40 min/week respectively. Sleep's
    // best value is neutral, and strength fades again beyond its minimum.
    final scale = HealthspanCopy.pillarScale(pillar!);
    final spec = kHealthspanAnchors[pillar]!;
    final years = [
      for (var i = 0; i < 10; i++)
        spec.yearsAt(scale.min + (scale.max - scale.min) * i / 9),
    ];
    final peak = years.map((v) => v.abs()).reduce(math.max);
    return [
      for (final v in years)
        switch (_Tone.of(v)) {
          _Tone.neutral => _dim,
          _Tone.older => _cost.withValues(alpha: .3 + .7 * v.abs() / peak),
          _Tone.younger => _gain.withValues(alpha: .3 + .7 * v.abs() / peak),
        },
    ];
  }
  const strength = [1.0, 1.0, .74, .58, .38, .38, .58, .74, 1.0, 1.0];
  return [
    for (final (i, a) in strength.indexed)
      (grey
              ? _dim
              : (i < 5) != lowerIsBetter
              ? _cost
              : _gain)
          .withValues(alpha: grey ? a * .7 : a),
  ];
}

class _PillarBar extends StatelessWidget {
  const _PillarBar({
    required this.pillar,
    required this.six,
    required this.thirty,
    required this.loading,
    required this.plain,
    required this.open,
    required this.editable,
  });
  final Pillar pillar;
  final double? six, thirty;
  final bool loading, plain, open, editable;

  @override
  Widget build(BuildContext context) {
    final scale = HealthspanCopy.pillarScale(pillar);
    double? at(double? v) => v == null || !v.isFinite
        ? null
        : ((v - scale.min) / (scale.max - scale.min))
              .clamp(0.0, 1.0)
              .toDouble();
    final a = at(six), b = at(thirty);
    // Lean mass never scores, and WHOOP draws its bar grey.
    final colors = pillarBarColors(
      pillar: pillar,
      lowerIsBetter: scale.lowerIsBetter,
      grey: plain || a == null && b == null || pillar == Pillar.leanMass,
    );
    final sixText = HealthspanCopy.formatPillarValue(pillar, six);
    final thirtyText = HealthspanCopy.formatPillarValue(pillar, thirty);
    final edge = TextStyle(
      fontSize: 12,
      height: 1.3,
      fontWeight: FontWeight.w700,
      fontFeatures: _tabular,
      color: colors.first.withValues(alpha: 1),
    );
    final labels = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(scale.low, style: edge),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            scale.high,
            textAlign: TextAlign.end,
            style: edge.copyWith(color: colors.last.withValues(alpha: 1)),
          ),
        ),
      ],
    );
    final caption = body.copyWith(fontSize: 13);

    return Semantics(
      label: loading ? null : '$_sixMonth $sixText, $_thirtyDay $thirtyText',
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          Widget line(InlineSpan span, double? at) =>
              _Anchored(span, x: w * (at ?? .5), width: w);
          final InlineSpan headline = six != null && a != null
              ? _valueSpan(sixText, 17, white)
              : editable
              ? TextSpan(
                  text: HealthspanCopy.optionalTapToEnter,
                  style: caption.copyWith(color: _link),
                )
              : TextSpan(
                  text: HealthspanCopy.absentValue,
                  style: caption.copyWith(fontSize: 17, color: _dim),
                );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (open) line(TextSpan(text: _sixMonth, style: caption), a),
              if (loading) const SizedBox(height: 23) else line(headline, a),
              const SizedBox(height: 2),
              CustomPaint(
                painter: _BarPainter(colors, six: a, thirty: b, tall: open),
                child: Padding(
                  padding: open
                      ? const EdgeInsets.fromLTRB(5, 17, 5, 12)
                      : const EdgeInsets.fromLTRB(4, 24, 4, 0),
                  child: labels,
                ),
              ),
              if (open) ...[
                line(_valueSpan(thirtyText, 15, b == null ? _dim : white), b),
                line(
                  TextSpan(
                    text: _thirtyDay,
                    style: caption.copyWith(color: _dim),
                  ),
                  b,
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  /// `42` in full strength, `ml/kg/min` dimmed. Durations stay whole.
  InlineSpan _valueSpan(String text, double size, Color color) {
    final cut = switch (pillar) {
      Pillar.sleepConsistency ||
      Pillar.vo2max ||
      Pillar.restingHr ||
      Pillar.leanMass => text.indexOf(' '),
      _ => -1,
    };
    return TextSpan(
      style: TextStyle(
        fontSize: size,
        height: 1.35,
        fontWeight: FontWeight.w800,
        color: color,
        fontFeatures: _tabular,
      ),
      children: [
        TextSpan(text: cut < 0 ? text : text.substring(0, cut)),
        if (cut >= 0)
          TextSpan(
            text: text.substring(cut),
            style: const TextStyle(fontWeight: FontWeight.w500, color: _dim),
          ),
      ],
    );
  }
}

/// Ten segments with the 6 month marker above and the 30 day marker below.
/// [tall] adds the tinted body that holds the scale labels in an open row.
class _BarPainter extends CustomPainter {
  const _BarPainter(
    this.colors, {
    required this.six,
    required this.thirty,
    required this.tall,
  });
  final List<Color> colors;
  final double? six, thirty;
  final bool tall;

  static const _top = 9.0, _strip = 4.5, _foot = 9.0;

  @override
  void paint(Canvas canvas, Size size) {
    final bottom = tall ? size.height - _foot : _top + _strip;
    final bar = Rect.fromLTRB(0, _top, size.width, bottom);
    final paint = Paint();
    canvas
      ..save()
      ..clipRRect(
        RRect.fromRectAndRadius(bar, Radius.circular(tall ? 4 : _strip / 2)),
      );
    final step = size.width / colors.length;
    for (final (i, color) in colors.indexed) {
      final left = step * i, right = left + step - (i < 9 ? 1 : 0);
      if (tall) {
        paint.color = color.withValues(alpha: .2);
        canvas.drawRect(Rect.fromLTRB(left, _top, right, bottom), paint);
      }
      paint.color = color;
      canvas.drawRect(Rect.fromLTRB(left, _top, right, _top + _strip), paint);
    }
    canvas.restore();

    void marker(double at, double tip, double half, double rise, Color color) {
      final x = (at * size.width).clamp(half, size.width - half).toDouble();
      final path = Path()
        ..moveTo(x, tip)
        ..lineTo(x - half, tip - rise)
        ..lineTo(x + half, tip - rise)
        ..close();
      canvas
        ..drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = 2.5
            ..color = _cardOpen,
        )
        ..drawPath(path, Paint()..color = color);
    }

    if (thirty case final at?) marker(at, bottom + 1, 5, -7, _dim);
    if (six case final at?) marker(at, _top + 2, 7, 10, white);
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      six != old.six ||
      thirty != old.thirty ||
      tall != old.tall ||
      colors.first != old.colors.first;
}

// ── Sheets ──────────────────────────────────────────────────────────────────

class _MethodSheet extends StatelessWidget {
  const _MethodSheet();

  @override
  Widget build(BuildContext context) {
    final small = body.copyWith(fontSize: 13, color: subtle);
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: .85,
      maxChildSize: .95,
      builder: (context, controller) => ListView(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(HealthspanCopy.methodSheetTitle, style: title),
              ),
              const CloseButton(color: subtle),
            ],
          ),
          const SizedBox(height: 8),
          const Text(HealthspanCopy.methodSheetIntro, style: body),
          const SizedBox(height: 12),
          const Text(HealthspanCopy.methodSheetCaps, style: body),
          const SizedBox(height: 12),
          const Text(HealthspanCopy.paceFormulaDisclosure, style: body),
          const SizedBox(height: 26),
          Text(
            HealthspanCopy.methodSheetSourcesHeading,
            style: title.copyWith(fontSize: 17),
          ),
          for (final p in const [
            ...kSleepPillars,
            ...kStrainPillars,
            ...kFitnessPillars,
          ])
            Padding(
              padding: const EdgeInsets.only(top: 18),
              child: Builder(
                builder: (context) {
                  final s = HealthspanCopy.methodSourceEntry(p);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.title, style: micro.copyWith(fontSize: 12)),
                      const SizedBox(height: 3),
                      Text(
                        s.status,
                        style: small.copyWith(
                          fontWeight: FontWeight.w700,
                          color: kHealthspanAnchors[p]!.verified
                              ? _gain
                              : const Color(0xffc4ccd2),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(s.citation, style: body.copyWith(fontSize: 14)),
                      const SizedBox(height: 3),
                      Text(s.details, style: small),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _LeanMassSheet extends StatefulWidget {
  const _LeanMassSheet({
    required this.saved,
    required this.hasProfileHeight,
    required this.onSave,
  });
  final LeanMassEntry? saved;
  final bool hasProfileHeight;
  final SaveLeanMass onSave;
  @override
  State<_LeanMassSheet> createState() => _LeanMassSheetState();
}

class _LeanMassSheetState extends State<_LeanMassSheet> {
  late final _kg = TextEditingController(
    text: widget.saved?.kg.toStringAsFixed(1),
  );
  late String _day = widget.saved?.day ?? todayLabel();
  bool _badKg = false, _busy = false;

  /// The action that stored nothing, whose button now offers Try again.
  String? _failed;

  bool get _future => _day.compareTo(todayLabel()) > 0;

  @override
  void dispose() {
    _kg.dispose();
    super.dispose();
  }

  Future<void> _pickDay() async {
    final today = DateTime.parse(todayLabel());
    final picked = await showDatePicker(
      context: context,
      initialDate: _future ? today : DateTime.parse(_day),
      firstDate: DateTime(1970),
      lastDate: today,
    );
    if (picked != null && mounted) setState(() => _day = dayLabelOf(picked));
  }

  Future<void> _save() async {
    final kg = double.tryParse(_kg.text.trim().replaceAll(',', '.'));
    // 300 kg is the typo guard `saveLeanMass` applies.
    final bad = kg == null || !kg.isFinite || kg <= 0 || kg > 300;
    setState(() => _badKg = bad);
    if (!bad && !_future) await _store(kg, HealthspanCopy.leanMassSaveAction);
  }

  Future<void> _store(double? kg, String action) async {
    if (_busy) return;
    setState(() => _busy = true);
    var ok = false;
    try {
      ok = await widget.onSave(kg: kg, measuredDay: _day);
    } catch (_) {
      // Same outcome as false: the sheet stays open with the entry intact.
    }
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() {
        _busy = false;
        _failed = action;
      });
    }
  }

  String _label(String action) =>
      _failed == action ? HealthspanCopy.retryAction : action;

  @override
  Widget build(BuildContext context) {
    final l = MaterialLocalizations.of(context);
    final error = body.copyWith(fontSize: 13, color: _cost);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(HealthspanCopy.leanMassSheetTitle, style: title),
          const SizedBox(height: 8),
          Text(
            HealthspanCopy.leanMassSheetSubtitle,
            style: body.copyWith(fontSize: 14, color: subtle),
          ),
          if (!widget.hasProfileHeight) ...[
            const SizedBox(height: 8),
            Text(
              HealthspanCopy.leanMassNeedsHeightHint,
              style: body.copyWith(fontSize: 14),
            ),
          ],
          const SizedBox(height: 18),
          TextField(
            controller: _kg,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: title,
            onChanged: (_) {
              if (_badKg) setState(() => _badKg = false);
            },
            decoration: InputDecoration(
              labelText: HealthspanCopy.leanMassKgLabel,
              hintText: HealthspanCopy.leanMassKgHint,
              errorText: _badKg ? HealthspanCopy.leanMassInvalidKgError : null,
              errorMaxLines: 3,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Panel(
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              children: [
                Text(
                  HealthspanCopy.leanMassDateLabel,
                  style: body.copyWith(color: subtle),
                ),
                Text(
                  l.formatShortDate(DateTime.parse(_day)),
                  style: body.copyWith(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            color: sheet,
            tap: _busy ? null : _pickDay,
          ),
          if (_future) ...[
            const SizedBox(height: 8),
            Text(HealthspanCopy.leanMassFutureDateError, style: error),
          ],
          const SizedBox(height: 18),
          FilledButton(
            onPressed: _busy ? null : _save,
            style: FilledButton.styleFrom(
              backgroundColor: white,
              foregroundColor: sheet,
              minimumSize: const Size.fromHeight(48),
            ),
            child: Text(_label(HealthspanCopy.leanMassSaveAction)),
          ),
          if (widget.saved != null)
            TextButton(
              onPressed: _busy
                  ? null
                  : () => _store(null, HealthspanCopy.leanMassClearAction),
              style: TextButton.styleFrom(
                foregroundColor: _cost,
                minimumSize: const Size.fromHeight(44),
              ),
              child: Text(_label(HealthspanCopy.leanMassClearAction)),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            style: TextButton.styleFrom(
              foregroundColor: subtle,
              minimumSize: const Size.fromHeight(44),
            ),
            child: const Text(HealthspanCopy.leanMassCancelAction),
          ),
        ],
      ),
    );
  }
}
