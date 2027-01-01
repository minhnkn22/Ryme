// Five-section Sleep breakdown + Sleep Coach (Slice U4).
//
// Standalone dark widgets that match the WHOOP 5.84.0 Sleep breakdown
// hierarchy (Stages → Hours vs. needed → Consistency → Efficiency → Stress)
// with Ryme branding. Pure presentation: every figure comes from the E4/E5
// models (`SleepCoach`, `SleepStagesSummary`, `SleepStress`) or the existing
// `NightSchedule` inputs (`TrendDay` week + `NightTiming` map). Nothing here
// computes a metric. User-facing strings come verbatim from
// `sleep_journal_copy.dart` / `stress_copy.dart`; section headings are only
// upper-cased for the WHOOP caps style.
//
// Honesty rules (AGENTS.md §3.3, §4.1) applied here:
// * A typical range, optimal bed/wake line, wake-event row, 30-day average,
//   need segment or Sleep Coach row is drawn ONLY when its input is present.
//   Absent inputs never render a placeholder bar or an invisible gap.
// * The healthy-minimum segment is labelled only when `minimumMin` was
//   measured; the un-itemized part of the need bar stays an unlabelled base
//   (never a subtraction-inferred "healthy minimum").
// * Nap credit is subtractive, so it is listed as a `−H:MM` row (hatched
//   swatch) rather than drawn as extra length on the need bar.
// * Sleep stress abstains (`sleepStressMissing`) when `SleepStress` is null or
//   its coverage is below `kSleepStressMinCoverage`.
// * Optimal bed/wake lines are separate optional inputs: tonight's Sleep Coach
//   plan is never projected onto past nights.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'day.dart' show NightTiming, StressPoint, TrendDay, clockAt;
import 'face.dart' show body, micro, subtle, title, white;
import 'sleep_coach.dart' show SleepCoach, SleepStagesSummary;
import 'sleep_journal_copy.dart';
import 'stress_copy.dart' show sleepStressCoverageText;
import 'stress_day.dart'
    show
        SleepStress,
        kSleepStressMinCoverage,
        kStressSlotSec,
        sleepStressBandShares;

// ── Inputs beyond the E4/E5 contracts (all optional, all nullable) ───────────

/// A typical-range bracket as a share of the night on 0–100.
typedef StageRange = ({double lowPct, double highPct});

/// Personal typical ranges per stage. Any null entry is simply not drawn.
typedef SleepTypicalRanges = ({
  StageRange? awake,
  StageRange? light,
  StageRange? deep,
  StageRange? rem,
  num? restorativeMin,
});

/// 30-day averages for each section headline. Null entries hide the
/// comparison line and arrow.
typedef SleepSectionAverages = ({
  num? hoursVsNeededPct,
  num? consistencyPct,
  num? efficiencyPct,
  num? highStressPct,
});

// ── Visual tokens (UX_BLUEPRINT §0) ──────────────────────────────────────────

const _card = Color(0xff1a2026);
const _cardEdge = Color(0xff263038);
const _inset = Color(0xff12171b);
const _trackBase = Color(0xff242b31);
const _trackStripe = Color(0xff353e45);
const _sleepBlue = Color(0xff7ca6c4);
const _awakeColor = Color(0xffc4cdd5);
const _lightColor = Color(0xff9ea8f8);
const _deepColor = Color(0xffee8ad8);
const _remColor = Color(0xff9e63eb);
const _strainBlue = Color(0xff0093e7);
const _debtGray = Color(0xffc4cdd5);
const _stressLow = Color(0xff5ca6e8);
const _stressMedium = Color(0xff00d48a);
const _stressHigh = Color(0xfff5a623);
const _better = Color(0xff24dfb2);
const _worse = Color(0xfff5a623);

const _tabular = [FontFeature.tabularFigures()];
final _heading = micro.copyWith(fontSize: 13, letterSpacing: 1.6);
final _figure = title.copyWith(
  fontSize: 18,
  fontWeight: FontWeight.w800,
  fontFeatures: _tabular,
);
final _note = body.copyWith(fontSize: 12, color: subtle);

// ── Top-level breakdown ──────────────────────────────────────────────────────

/// The five Sleep breakdown sections, stacked in WHOOP order. Not scrollable
/// on its own; mount it inside the screen's scroll view.
class SleepCoachView extends StatelessWidget {
  final SleepCoach coach;
  final SleepStagesSummary? stages;
  final SleepStress? stress;
  final List<TrendDay> week;
  final Map<String, NightTiming> nights;
  final VoidCallback? onOpenPlanner;
  final SleepTypicalRanges? typical;
  final SleepSectionAverages? averages;

  /// Optimal bedtime / wake as local minute-of-day (0–1439). Only drawn when
  /// supplied; never taken from tonight's plan.
  final int? optimalBedMin, optimalWakeMin;

  /// Sleep window + interior awake spans (epoch seconds) for the efficiency
  /// timeline. Without them the card shows proportional shares only.
  final NightTiming? window;
  final List<({int start, int end})> awakeSpans;

  /// `false` for a historical date: shows [historicalPlanNote].
  final bool isToday;

  /// Insights were withheld or built for another day.
  final bool planStale;

  /// Need/consistency came from the user's WHOOP data.
  final bool imported;

  const SleepCoachView({
    super.key,
    required this.coach,
    required this.stages,
    this.stress,
    this.week = const [],
    this.nights = const {},
    this.onOpenPlanner,
    this.typical,
    this.averages,
    this.optimalBedMin,
    this.optimalWakeMin,
    this.window,
    this.awakeSpans = const [],
    this.isToday = true,
    this.planStale = false,
    this.imported = false,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SleepStagesCard(stages: stages, typical: typical),
      const SizedBox(height: 16),
      HoursVsNeededCard(
        coach: coach,
        asleepMin: stages?.durationMin,
        averagePct: averages?.hoursVsNeededPct,
        onOpenPlanner: onOpenPlanner,
        isToday: isToday,
        planStale: planStale,
        imported: imported,
      ),
      const SizedBox(height: 16),
      SleepConsistencyCard(
        coach: coach,
        week: week,
        nights: nights,
        averagePct: averages?.consistencyPct,
        optimalBedMin: optimalBedMin,
        optimalWakeMin: optimalWakeMin,
        imported: imported,
      ),
      const SizedBox(height: 16),
      SleepEfficiencyCard(
        stages: stages,
        averagePct: averages?.efficiencyPct,
        window: window,
        awakeSpans: awakeSpans,
      ),
      const SizedBox(height: 16),
      SleepStressCard(stress: stress, averagePct: averages?.highStressPct),
    ],
  );
}

// ── Section 1: Stages ────────────────────────────────────────────────────────

class SleepStagesCard extends StatelessWidget {
  final SleepStagesSummary? stages;
  final SleepTypicalRanges? typical;
  const SleepStagesCard({super.key, required this.stages, this.typical});

  @override
  Widget build(BuildContext context) {
    final s = stages;
    final values = <num?>[s?.awakeMin, s?.lightMin, s?.deepMin, s?.remMin];
    if (s == null || values.every((v) => v == null)) {
      return _SectionCard(
        key: const Key('stages-absent'),
        heading: stagesHeading,
        children: [Text(stagesMissing, style: body.copyWith(color: subtle))],
      );
    }
    // Percent basis: the four-stage partition when complete, else time in bed.
    final num? basis = values.every((v) => v != null)
        ? values.fold<num>(0, (t, v) => t + v!)
        : s.inBedMin;
    final okBasis = basis != null && basis > 0 ? basis : null;
    final ranges = <StageRange?>[
      _validRange(typical?.awake),
      _validRange(typical?.light),
      _validRange(typical?.deep),
      _validRange(typical?.rem),
    ];
    final anyRange = ranges.any((r) => r != null);
    const labels = [
      stageAwakeLabel,
      stageLightLabel,
      stageDeepLabel,
      stageRemLabel,
    ];
    const colors = [_awakeColor, _lightColor, _deepColor, _remColor];
    const ids = ['awake', 'light', 'deep', 'rem'];
    final typicalRestorative = _positive(typical?.restorativeMin);

    return _SectionCard(
      heading: stagesHeading,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            if (anyRange)
              Row(
                key: const Key('typical-range-legend'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(width: 14, height: 16, child: _RangeBracket()),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      typicalRangeLegend.toUpperCase(),
                      style: micro.copyWith(color: subtle, letterSpacing: 1.4),
                    ),
                  ),
                ],
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    durationLabel.toUpperCase(),
                    style: micro.copyWith(color: subtle, letterSpacing: 1.4),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  formatSleepDuration(okBasis ?? s.durationMin),
                  style: _figure,
                ),
              ],
            ),
          ],
        ),
        for (var i = 0; i < 4; i++) ...[
          const SizedBox(height: 16),
          _StageRow(
            id: ids[i],
            label: labels[i],
            color: colors[i],
            minutes: values[i],
            basis: okBasis,
            range: ranges[i],
          ),
        ],
        const SizedBox(height: 18),
        const Divider(height: 1, color: Colors.white12),
        const SizedBox(height: 16),
        Row(
          children: [
            Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(3),
                gradient: const LinearGradient(
                  begin: Alignment.bottomLeft,
                  end: Alignment.topRight,
                  stops: [.5, .5],
                  colors: [_remColor, _deepColor],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    restorativeSleepLabel.toUpperCase(),
                    style: micro.copyWith(fontSize: 12, letterSpacing: 1.4),
                  ),
                  Text(restorativeSleepSubtitle, style: _note),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      formatSleepDuration(s.restorativeMin),
                      style: _figure.copyWith(fontSize: 22),
                    ),
                    if (typicalRestorative != null && s.restorativeMin != null)
                      _TrendArrow(
                        current: s.restorativeMin!,
                        average: typicalRestorative,
                        higherIsBetter: true,
                      ),
                  ],
                ),
                if (typicalRestorative != null)
                  Text(
                    formatSleepDuration(typicalRestorative),
                    key: const Key('typical-restorative'),
                    style: _note.copyWith(fontFeatures: _tabular),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(stagesConfidenceNote, style: _note),
        if (s.hasUnknownSpans) ...[
          const SizedBox(height: 6),
          Text(unknownSpansNote, style: _note),
        ],
      ],
    );
  }
}

class _StageRow extends StatelessWidget {
  final String id, label;
  final Color color;
  final num? minutes, basis;
  final StageRange? range;
  const _StageRow({
    required this.id,
    required this.label,
    required this.color,
    required this.minutes,
    required this.basis,
    required this.range,
  });

  @override
  Widget build(BuildContext context) {
    final m = minutes;
    final b = basis;
    final pct = m != null && b != null ? m * 100 / b : null;
    return Column(
      key: Key('stage-$id'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: white, width: 2),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Wrap(
                spacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    label.toUpperCase(),
                    style: micro.copyWith(fontSize: 13, letterSpacing: 1.4),
                  ),
                  if (pct != null)
                    Text(
                      formatSleepPercent(pct),
                      style: micro.copyWith(
                        fontSize: 13,
                        color: color,
                        fontFeatures: _tabular,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(formatSleepDuration(m), style: _figure),
          ],
        ),
        const SizedBox(height: 8),
        _ShareBar(
          fraction: pct == null ? null : pct / 100,
          color: color,
          range: range,
          rangeKey: Key('typical-range-$id'),
        ),
      ],
    );
  }
}

/// A hatched track with an optional solid fill and optional typical-range
/// bracket. A null [fraction] draws the empty track only.
class _ShareBar extends StatelessWidget {
  final double? fraction;
  final Color color;
  final StageRange? range;
  final Key? rangeKey;
  const _ShareBar({
    required this.fraction,
    required this.color,
    this.range,
    this.rangeKey,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 24,
    child: LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final f = fraction?.clamp(0.0, 1.0);
        final r = range;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            const Positioned.fill(top: 4, bottom: 4, child: _HatchTrack()),
            if (f != null && f > 0)
              Positioned(
                left: 0,
                top: 4,
                bottom: 4,
                width: math.max(6.0, w * f),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
              ),
            if (r != null)
              Positioned(
                key: rangeKey,
                left: w * r.lowPct / 100,
                width: math.max(4.0, w * (r.highPct - r.lowPct) / 100),
                top: 0,
                bottom: 0,
                child: const _RangeBracket(),
              ),
          ],
        );
      },
    ),
  );
}

// ── Section 2: Hours vs. needed + Sleep Coach ───────────────────────────────

class HoursVsNeededCard extends StatelessWidget {
  final SleepCoach coach;
  final num? asleepMin;
  final num? averagePct;
  final VoidCallback? onOpenPlanner;
  final bool isToday, planStale, imported;
  const HoursVsNeededCard({
    super.key,
    required this.coach,
    required this.asleepMin,
    this.averagePct,
    this.onOpenPlanner,
    this.isToday = true,
    this.planStale = false,
    this.imported = false,
  });

  @override
  Widget build(BuildContext context) {
    final need = _positive(coach.needMin);
    final asleep = _nonNeg(asleepMin);
    final pct = need != null && asleep != null ? asleep * 100 / need : null;
    final strain = _nonNeg(coach.strainMin);
    final debt = _nonNeg(coach.appliedDebtMin);
    final minimum = _positive(coach.minimumMin);
    final nap = _nonNeg(coach.napCreditMin);
    final hasBreakdown =
        minimum != null || strain != null || debt != null || nap != null;

    return _SectionCard(
      heading: hoursVsNeededHeading,
      children: [
        if (pct != null) ...[
          _Headline(
            value: formatSleepPercent(pct),
            current: pct,
            average: _pct(averagePct),
            higherIsBetter: true,
          ),
          const SizedBox(height: 14),
        ],
        if (need == null) ...[
          Text(
            sleepNeedMissing,
            key: const Key('need-absent'),
            style: body.copyWith(color: subtle),
          ),
          const SizedBox(height: 12),
        ],
        if (asleep != null || need != null)
          LayoutBuilder(
            builder: (context, box) {
              final w = box.maxWidth;
              final axis = math.max(asleep ?? 0, need ?? 0);
              if (axis <= 0) return const SizedBox.shrink();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _LabelValue(hoursOfSleepLabel, formatSleepDuration(asleep)),
                  const SizedBox(height: 8),
                  if (asleep != null && asleep > 0)
                    Container(
                      key: const Key('hours-bar'),
                      width: w * asleep / axis,
                      height: 18,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        gradient: LinearGradient(
                          colors: [_sleepBlue.withValues(alpha: 0), _sleepBlue],
                        ),
                      ),
                    ),
                  if (need != null) ...[
                    const SizedBox(height: 14),
                    SizedBox(
                      key: const Key('need-bar'),
                      width: w * need / axis,
                      height: 18,
                      child: _NeedBar(
                        need: need,
                        strain: strain,
                        debt: debt,
                        minimumMeasured: minimum != null,
                      ),
                    ),
                    const SizedBox(height: 8),
                    _LabelValue(sleepNeededLabel, formatSleepDuration(need)),
                  ],
                ],
              );
            },
          ),
        if (hasBreakdown) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            decoration: BoxDecoration(
              color: _inset,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              children: [
                if (minimum != null)
                  _LegendRow(
                    key: const Key('need-row-minimum'),
                    swatch: const _Swatch(Color(0xff4a5258)),
                    label: healthyMinimumLabel,
                    value: formatSleepDuration(minimum),
                  ),
                if (strain != null)
                  _LegendRow(
                    key: const Key('need-row-strain'),
                    swatch: const _Swatch(_strainBlue),
                    label: recentStrainLabel,
                    value: formatSignedDuration(strain),
                  ),
                if (debt != null)
                  _LegendRow(
                    key: const Key('need-row-debt'),
                    swatch: const _Swatch(_debtGray),
                    label: appliedSleepDebtLabel,
                    value: formatSignedDuration(debt),
                  ),
                if (nap != null)
                  _LegendRow(
                    key: const Key('need-row-nap'),
                    swatch: const SizedBox(
                      width: 14,
                      height: 14,
                      child: ClipRRect(
                        borderRadius: BorderRadius.all(Radius.circular(3)),
                        child: _HatchTrack(stripe: Color(0xff8a949c)),
                      ),
                    ),
                    label: napCreditLabel,
                    value: formatSignedDuration(-nap),
                  ),
              ],
            ),
          ),
        ],
        if (imported && need != null) ...[
          const SizedBox(height: 10),
          Text(importedNeedFootnote, style: _note),
        ],
        const SizedBox(height: 18),
        const Divider(height: 1, color: Colors.white12),
        const SizedBox(height: 16),
        _SleepCoachBlock(
          coach: coach,
          onOpenPlanner: onOpenPlanner,
          isToday: isToday,
          planStale: planStale,
        ),
      ],
    );
  }
}

class _NeedBar extends StatelessWidget {
  final double need;
  final double? strain, debt;
  final bool minimumMeasured;
  const _NeedBar({
    required this.need,
    required this.strain,
    required this.debt,
    required this.minimumMeasured,
  });

  @override
  Widget build(BuildContext context) {
    final s = strain ?? 0, d = debt ?? 0;
    final itemized = s + d;
    // Scale itemized segments to the total if they somehow exceed it.
    final scale = itemized > need ? need / itemized : 1.0;
    final base = math.max(0.0, need - itemized);
    int flex(double v) => math.max(1, (v * 10).round());
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Row(
        children: [
          if (base > 0)
            Expanded(
              flex: flex(base),
              child: Container(
                key: Key(
                  minimumMeasured
                      ? 'need-segment-minimum'
                      : 'need-segment-base',
                ),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Color(0x004a5258), Color(0xff4a5258)],
                  ),
                ),
              ),
            ),
          if (s > 0)
            Expanded(
              flex: flex(s * scale),
              child: Container(
                key: const Key('need-segment-strain'),
                color: _strainBlue,
              ),
            ),
          if (d > 0)
            Expanded(
              flex: flex(d * scale),
              child: Container(
                key: const Key('need-segment-debt'),
                color: _debtGray,
              ),
            ),
        ],
      ),
    );
  }
}

class _SleepCoachBlock extends StatelessWidget {
  final SleepCoach coach;
  final VoidCallback? onOpenPlanner;
  final bool isToday, planStale;
  const _SleepCoachBlock({
    required this.coach,
    required this.onOpenPlanner,
    required this.isToday,
    required this.planStale,
  });

  @override
  Widget build(BuildContext context) {
    final need = _positive(coach.needMin);
    final debt = _nonNeg(coach.debtMin);
    final bed = coach.bedtime;
    final wake = coach.wake;
    final anyRow = need != null || debt != null || bed != null || wake != null;
    return Column(
      key: const Key('sleep-coach'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Icon(LucideIcons.moon, size: 16, color: _sleepBlue),
            const SizedBox(width: 8),
            Expanded(
              child: Text(sleepCoachTitle.toUpperCase(), style: _heading),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (planStale)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(sleepCoachStaleNotice, style: _note),
          ),
        if (!anyRow)
          Padding(
            key: const Key('sleep-coach-absent'),
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              sleepCoachUnavailable,
              style: body.copyWith(color: subtle),
            ),
          ),
        if (need != null)
          _CoachRow(
            sleepNeedLabel,
            formatSleepDuration(need),
            key: const Key('coach-need'),
          ),
        if (debt != null)
          _CoachRow(
            sleepDebtLabel,
            formatSleepDuration(debt),
            key: const Key('coach-debt'),
          ),
        if (bed != null)
          _CoachRow(
            recommendedBedtimeLabel,
            bed,
            key: const Key('coach-bedtime'),
          ),
        if (wake != null) ...[
          _CoachRow(suggestedWakeLabel, wake, key: const Key('coach-wake')),
          Text(suggestedWakeNote, style: _note),
        ],
        if (!isToday)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(historicalPlanNote, style: _note),
          ),
        if (onOpenPlanner != null) ...[
          const SizedBox(height: 14),
          Material(
            color: const Color(0xff2a3238),
            borderRadius: BorderRadius.circular(24),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const Key('open-planner'),
              onTap: onOpenPlanner,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 13,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        openSleepPlannerAction,
                        textAlign: TextAlign.center,
                        style: micro.copyWith(fontSize: 13, letterSpacing: .8),
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(
                      LucideIcons.chevronRight,
                      size: 14,
                      color: subtle,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _CoachRow extends StatelessWidget {
  final String label, value;
  const _CoachRow(this.label, this.value, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      children: [
        Expanded(child: Text(label, style: body)),
        const SizedBox(width: 8),
        Text(value, style: _figure.copyWith(fontSize: 16)),
      ],
    ),
  );
}

// ── Section 3: Consistency ───────────────────────────────────────────────────

class SleepConsistencyCard extends StatelessWidget {
  final SleepCoach coach;
  final List<TrendDay> week;
  final Map<String, NightTiming> nights;
  final num? averagePct;
  final int? optimalBedMin, optimalWakeMin;
  final bool imported;
  const SleepConsistencyCard({
    super.key,
    required this.coach,
    this.week = const [],
    this.nights = const {},
    this.averagePct,
    this.optimalBedMin,
    this.optimalWakeMin,
    this.imported = false,
  });

  @override
  Widget build(BuildContext context) {
    final pct = _pct(coach.consistencyPct);
    final sri = coach.sri;
    final validSri = sri != null && sri.isFinite && sri >= -100 && sri <= 100
        ? sri
        : null;
    final columns = _scheduleColumns(week, nights);
    final hasBars = columns.any((c) => c.span != null);
    final bed = _minuteOfDay(optimalBedMin);
    final wake = _minuteOfDay(optimalWakeMin);
    final hasMetric = pct != null || validSri != null;

    return _SectionCard(
      heading: consistencyHeading,
      children: [
        if (pct != null) ...[
          _Headline(
            value: formatSleepPercent(pct),
            current: pct,
            // A 4-night overlap is not the same quantity as a 30-day average.
            average: coach.consistencyIsOverlap ? null : _pct(averagePct),
            higherIsBetter: true,
          ),
          if (coach.consistencyIsOverlap)
            Padding(
              key: const Key('consistency-overlap'),
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                overlapApproximationLabel,
                style: body.copyWith(fontSize: 13, color: _worse),
              ),
            ),
        ] else if (validSri != null) ...[
          Text(
            formatSri(validSri),
            key: const Key('consistency-sri'),
            style: _bigFigure,
          ),
          Text(sriLabel, style: body.copyWith(fontSize: 13, color: subtle)),
        ] else
          Text(
            consistencyMissing,
            key: const Key('consistency-absent'),
            style: body.copyWith(color: subtle),
          ),
        if (hasBars) ...[
          if (bed != null || wake != null) ...[
            const SizedBox(height: 12),
            Wrap(
              key: const Key('optimal-legend'),
              alignment: WrapAlignment.end,
              spacing: 14,
              runSpacing: 6,
              children: [
                if (bed != null) _DashedLegend(optimalBedtimeLabel),
                if (wake != null) _DashedLegend(optimalWaketimeLabel),
              ],
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            key: const Key('consistency-chart'),
            height: 220,
            width: double.infinity,
            child: CustomPaint(
              painter: _FloatingBarsPainter(
                columns: columns,
                bedMin: bed,
                wakeMin: wake,
                scaler: MediaQuery.textScalerOf(
                  context,
                ).clamp(maxScaleFactor: 1.3),
              ),
            ),
          ),
        ],
        if (hasMetric) ...[
          const SizedBox(height: 12),
          if (pct != null && coach.consistencyIsOverlap)
            Text(overlapApproximationNote, style: _note)
          else if (pct != null && imported)
            Text(importedConsistencyNote, style: _note)
          else if (pct == null && validSri != null)
            Text(sriScaleNote, style: _note),
        ],
      ],
    );
  }
}

typedef _Column = ({
  String label,
  ({int onset, int wake, String onsetClock, String wakeClock})? span,
  bool latest,
});

/// Mirrors [NightSchedule]: each bar is aligned to local midnight of the
/// wake date; minutes before that midnight are negative.
List<_Column> _scheduleColumns(
  List<TrendDay> week,
  Map<String, NightTiming> nights,
) {
  final out = <_Column>[];
  var latest = -1;
  final spans =
      <({int onset, int wake, String onsetClock, String wakeClock})?>[];
  for (final d in week) {
    final n = nights[d.day];
    if (n == null || n.wake <= n.onset || n.wake - n.onset > 86400) {
      spans.add(null);
      continue;
    }
    final a = DateTime.fromMillisecondsSinceEpoch(n.onset * 1000);
    final b = DateTime.fromMillisecondsSinceEpoch(n.wake * 1000);
    final x = a.hour * 60 + a.minute - (DateUtils.isSameDay(a, b) ? 0 : 1440);
    final y = b.hour * 60 + b.minute;
    if (y <= x) {
      spans.add(null);
      continue;
    }
    spans.add((
      onset: x,
      wake: y,
      onsetClock: clockAt(n.onset),
      wakeClock: clockAt(n.wake),
    ));
    latest = spans.length - 1;
  }
  for (final (i, d) in week.indexed) {
    final parsed = DateTime.tryParse(d.day);
    out.add((
      label: parsed == null ? d.day : DateFormat.E().format(parsed),
      span: spans[i],
      latest: i == latest,
    ));
  }
  return out;
}

class _FloatingBarsPainter extends CustomPainter {
  final List<_Column> columns;
  final int? bedMin, wakeMin;
  final TextScaler scaler;
  const _FloatingBarsPainter({
    required this.columns,
    required this.bedMin,
    required this.wakeMin,
    required this.scaler,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final spans = columns.map((c) => c.span).nonNulls.toList();
    if (spans.isEmpty || columns.isEmpty) return;
    // Optimal lines map bedtime after noon to the previous evening.
    final bed = bedMin == null
        ? null
        : (bedMin! >= 720 ? bedMin! - 1440 : bedMin!);
    final wake = wakeMin;
    final values = [
      for (final s in spans) ...[s.onset, s.wake],
      ?bed,
      ?wake,
    ];
    var lo = ((values.reduce(math.min) - 60) / 60).floor() * 60;
    var hi = ((values.reduce(math.max) + 60) / 60).ceil() * 60;
    if (hi - lo < 240) hi = lo + 240;
    final hoursSpan = (hi - lo) ~/ 60;
    final step = math.max(1, (hoursSpan / 4).ceil());
    hi = lo + step * 60 * ((hoursSpan + step - 1) ~/ step);

    const left = 46.0, bottom = 26.0, top = 14.0;
    final plot = Rect.fromLTRB(left, top, size.width, size.height - bottom);
    double yOf(num m) => plot.top + (m - lo) / (hi - lo) * plot.height;

    final grid = Paint()
      ..color = Colors.white12
      ..strokeWidth = 1;
    for (var t = lo; t <= hi; t += step * 60) {
      final y = yOf(t);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
      final h = ((t ~/ 60) % 24 + 24) % 24;
      _label(
        canvas,
        '${h.toString().padLeft(2, '0')}:00',
        Offset(0, y),
        align: _Align.leftMiddle,
        color: subtle,
      );
    }

    final dash = Paint()
      ..color = Colors.white70
      ..strokeWidth = 1.4;
    for (final m in [?bed, ?wake]) {
      final y = yOf(m);
      for (var x = plot.left; x < plot.right; x += 8) {
        canvas.drawLine(
          Offset(x, y),
          Offset(math.min(x + 4, plot.right), y),
          dash,
        );
      }
    }

    final colW = plot.width / columns.length;
    final barW = math.min(18.0, colW * .45);
    for (final (i, c) in columns.indexed) {
      final cx = plot.left + colW * (i + .5);
      _label(
        canvas,
        c.label,
        Offset(cx, size.height - bottom / 2),
        align: _Align.center,
        color: c.latest ? white : subtle,
        fontSize: 12,
      );
      final s = c.span;
      if (s == null) continue;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTRB(cx - barW / 2, yOf(s.onset), cx + barW / 2, yOf(s.wake)),
        const Radius.circular(3),
      );
      canvas.drawRRect(
        rect,
        Paint()..color = c.latest ? _sleepBlue : const Color(0xff5c656c),
      );
      if (c.latest) {
        _label(
          canvas,
          s.onsetClock,
          Offset(cx, rect.top - 9),
          align: _Align.center,
          color: _sleepBlue,
          fontSize: 12,
          pill: true,
        );
        _label(
          canvas,
          s.wakeClock,
          Offset(cx, rect.bottom + 9),
          align: _Align.center,
          color: _sleepBlue,
          fontSize: 12,
          pill: true,
        );
      }
    }
  }

  void _label(
    Canvas canvas,
    String text,
    Offset at, {
    required _Align align,
    required Color color,
    double fontSize = 11,
    bool pill = false,
  }) => _paintLabel(
    canvas,
    text,
    at,
    align: align,
    color: color,
    fontSize: fontSize,
    pill: pill,
    scaler: scaler,
  );

  @override
  bool shouldRepaint(_FloatingBarsPainter old) =>
      old.columns != columns ||
      old.bedMin != bedMin ||
      old.wakeMin != wakeMin ||
      old.scaler != scaler;
}

class _DashedLegend extends StatelessWidget {
  final String label;
  const _DashedLegend(this.label);
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text('- - -', style: micro.copyWith(color: subtle)),
      const SizedBox(width: 6),
      Flexible(
        child: Text(
          label.toUpperCase(),
          style: micro.copyWith(color: subtle, letterSpacing: 1.2),
        ),
      ),
    ],
  );
}

// ── Section 4: Efficiency ────────────────────────────────────────────────────

class SleepEfficiencyCard extends StatelessWidget {
  final SleepStagesSummary? stages;
  final num? averagePct;
  final NightTiming? window;
  final List<({int start, int end})> awakeSpans;
  const SleepEfficiencyCard({
    super.key,
    required this.stages,
    this.averagePct,
    this.window,
    this.awakeSpans = const [],
  });

  @override
  Widget build(BuildContext context) {
    final s = stages;
    final eff = _pct(s?.efficiencyPct);
    final asleep = _nonNeg(s?.durationMin);
    final awake = _nonNeg(s?.awakeMin);
    final inBed = _positive(s?.inBedMin);
    final wakeEvents = s?.wakeEvents;
    if (eff == null && asleep == null && awake == null) {
      return _SectionCard(
        key: const Key('efficiency-absent'),
        heading: efficiencyHeading,
        children: [
          Text(efficiencyMissing, style: body.copyWith(color: subtle)),
        ],
      );
    }
    final total = (asleep ?? 0) + (awake ?? 0);
    final shares = asleep != null && awake != null && total > 0;
    final w = window;
    final spans = w == null
        ? const <({int start, int end})>[]
        : [
            for (final sp in awakeSpans)
              if (sp.end > sp.start && sp.end > w.onset && sp.start < w.wake)
                (
                  start: math.max(sp.start, w.onset),
                  end: math.min(sp.end, w.wake),
                ),
          ];
    final timeline = w != null && w.wake > w.onset && spans.isNotEmpty;

    return _SectionCard(
      heading: efficiencyHeading,
      children: [
        if (eff != null)
          _Headline(
            value: formatSleepPercent(eff),
            current: eff,
            average: _pct(averagePct),
            higherIsBetter: true,
          )
        else
          Text(efficiencyMissing, style: body.copyWith(color: subtle)),
        const SizedBox(height: 14),
        _LabelValue(asleepLabel, formatSleepDuration(asleep)),
        const SizedBox(height: 8),
        if (timeline)
          SizedBox(
            key: const Key('efficiency-timeline'),
            height: 58,
            width: double.infinity,
            child: CustomPaint(
              painter: _EfficiencyTimelinePainter(w.onset, w.wake, spans),
            ),
          )
        else ...[
          _SolidShare(
            key: const Key('asleep-share'),
            fraction: shares
                ? asleep / total
                : (asleep != null && asleep > 0 ? 1 : null),
            color: _sleepBlue,
            hatched: false,
          ),
          const SizedBox(height: 10),
          _SolidShare(
            key: const Key('awake-share'),
            fraction: shares ? awake / total : null,
            color: _awakeColor,
            hatched: true,
          ),
        ],
        const SizedBox(height: 8),
        _LabelValue(awakeTrackLabel, formatSleepDuration(awake)),
        if (inBed != null) ...[
          const SizedBox(height: 10),
          _LabelValue(inBedLabel, formatSleepDuration(inBed)),
        ],
        if (wakeEvents != null) ...[
          const SizedBox(height: 16),
          const Divider(height: 1, color: Colors.white12),
          const SizedBox(height: 14),
          Row(
            key: const Key('wake-events-row'),
            children: [
              const _Swatch(_awakeColor),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  wakeEventsLabel.toUpperCase(),
                  style: micro.copyWith(fontSize: 12, letterSpacing: 1.4),
                ),
              ),
              Text(
                formatWakeEvents(wakeEvents),
                style: _figure.copyWith(fontSize: 22),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _SolidShare extends StatelessWidget {
  final double? fraction;
  final Color color;
  final bool hatched;
  const _SolidShare({
    super.key,
    required this.fraction,
    required this.color,
    required this.hatched,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 18,
    child: LayoutBuilder(
      builder: (context, box) {
        final f = fraction?.clamp(0.0, 1.0);
        return Stack(
          children: [
            if (hatched) const Positioned.fill(child: _HatchTrack()),
            if (f != null && f > 0)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: math.max(4.0, box.maxWidth * f),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );
}

class _EfficiencyTimelinePainter extends CustomPainter {
  final int start, end;
  final List<({int start, int end})> spans;
  const _EfficiencyTimelinePainter(this.start, this.end, this.spans);

  @override
  void paint(Canvas canvas, Size size) {
    const barH = 18.0, gap = 12.0;
    double xOf(int t) => (t - start) / (end - start) * size.width;
    final asleep = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, size.width, barH),
      const Radius.circular(6),
    );
    canvas.save();
    canvas.clipRRect(asleep);
    canvas.drawRect(asleep.outerRect, Paint()..color = _sleepBlue);
    final cut = Paint()..color = _card;
    for (final s in spans) {
      final a = xOf(s.start), b = xOf(s.end);
      canvas.drawRect(Rect.fromLTRB(a, 0, math.max(b, a + 2), barH), cut);
    }
    canvas.restore();

    final track = Rect.fromLTWH(0, barH + gap, size.width, barH);
    canvas.save();
    canvas.clipRect(track);
    _paintHatch(canvas, track, _trackBase, _trackStripe);
    final tick = Paint()..color = _awakeColor;
    for (final s in spans) {
      final a = xOf(s.start), b = xOf(s.end);
      canvas.drawRect(
        Rect.fromLTRB(a, track.top, math.max(b, a + 2), track.bottom),
        tick,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_EfficiencyTimelinePainter old) =>
      old.start != start || old.end != end || old.spans != spans;
}

// ── Section 5: Sleep stress ──────────────────────────────────────────────────

class SleepStressCard extends StatelessWidget {
  final SleepStress? stress;
  final num? averagePct;
  const SleepStressCard({super.key, required this.stress, this.averagePct});

  @override
  Widget build(BuildContext context) {
    final s = stress;
    final observed = s == null ? 0 : s.lowSec + s.mediumSec + s.highSec;
    final valid =
        s != null &&
        s.coverage.isFinite &&
        s.coverage >= kSleepStressMinCoverage &&
        observed > 0 &&
        s.end > s.start;
    if (!valid) {
      return _SectionCard(
        key: const Key('sleep-stress-absent'),
        heading: sleepStressHeading,
        children: [
          Text(sleepStressMissing, style: body.copyWith(color: subtle)),
          if (s != null && s.coverage.isFinite && s.coverage > 0) ...[
            const SizedBox(height: 6),
            Text(sleepStressCoverageText(s.coverage), style: _note),
          ],
        ],
      );
    }
    final shares = sleepStressBandShares(s);
    final rows = [
      ('high', highStressLabel, shares.highPct, s.highSec, _stressHigh),
      (
        'medium',
        mediumStressLabel,
        shares.mediumPct,
        s.mediumSec,
        _stressMedium,
      ),
      ('low', lowStressLabel, shares.lowPct, s.lowSec, _stressLow),
    ];
    return _SectionCard(
      heading: sleepStressHeading,
      children: [
        _Headline(
          value: formatSleepPercent(s.highPct),
          current: s.highPct,
          average: _pct(averagePct),
          higherIsBetter: false,
        ),
        const SizedBox(height: 8),
        const Center(child: Icon(LucideIcons.moon, size: 20, color: white)),
        const SizedBox(height: 4),
        RepaintBoundary(
          key: const Key('sleep-stress-curve'),
          child: SizedBox(
            height: 180,
            width: double.infinity,
            child: CustomPaint(
              painter: _StressCurvePainter(
                points: s.points,
                start: s.start,
                end: s.end,
                scaler: MediaQuery.textScalerOf(
                  context,
                ).clamp(maxScaleFactor: 1.3),
              ),
            ),
          ),
        ),
        for (final (id, label, pct, sec, color) in rows) ...[
          const SizedBox(height: 16),
          Column(
            key: Key('stress-band-$id'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          label.toUpperCase(),
                          style: micro.copyWith(
                            fontSize: 13,
                            letterSpacing: 1.4,
                          ),
                        ),
                        Text(
                          formatSleepPercent(pct),
                          style: micro.copyWith(
                            fontSize: 13,
                            color: color,
                            fontFeatures: _tabular,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(formatSleepDuration(sec / 60), style: _figure),
                ],
              ),
              const SizedBox(height: 8),
              _ShareBar(fraction: pct / 100, color: color),
            ],
          ),
        ],
        const SizedBox(height: 14),
        Text(sleepStressCoverageText(s.coverage), style: _note),
        const SizedBox(height: 4),
        Text(sleepStressNote, style: _note),
      ],
    );
  }
}

class _StressCurvePainter extends CustomPainter {
  final List<StressPoint> points;
  final int start, end;
  final TextScaler scaler;
  const _StressCurvePainter({
    required this.points,
    required this.start,
    required this.end,
    required this.scaler,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const left = 34.0, bottom = 24.0, top = 8.0;
    final plot = Rect.fromLTRB(left, top, size.width - 4, size.height - bottom);
    double xOf(int t) =>
        plot.left + ((t - start) / (end - start)).clamp(0.0, 1.0) * plot.width;
    double yOf(double v) =>
        plot.bottom - (v.clamp(0.0, 3.0) / 3.0) * plot.height;

    final grid = Paint()
      ..color = Colors.white12
      ..strokeWidth = 1;
    for (var v = 0; v <= 3; v++) {
      final y = yOf(v.toDouble());
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
      _paintLabel(
        canvas,
        '$v.0',
        Offset(0, y),
        align: _Align.leftMiddle,
        color: subtle,
        fontSize: 11,
        scaler: scaler,
      );
    }
    _paintLabel(
      canvas,
      clockAt(start),
      Offset(plot.left, size.height - bottom / 2),
      align: _Align.leftMiddle,
      color: subtle,
      fontSize: 11,
      scaler: scaler,
    );
    _paintLabel(
      canvas,
      clockAt(end),
      Offset(plot.right, size.height - bottom / 2),
      align: _Align.rightMiddle,
      color: white,
      fontSize: 11,
      scaler: scaler,
    );

    final line = Paint()
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final sorted = [...points]..sort((a, b) => a.at.compareTo(b.at));
    for (var i = 0; i < sorted.length; i++) {
      final p = sorted[i];
      final prev = i > 0 ? sorted[i - 1] : null;
      final next = i + 1 < sorted.length ? sorted[i + 1] : null;
      final joinedPrev = prev != null && p.at - prev.at <= kStressSlotSec;
      final joinedNext = next != null && next.at - p.at <= kStressSlotSec;
      if (joinedPrev) {
        line.color = _stressColor((prev.score + p.score) / 2);
        canvas.drawLine(
          Offset(xOf(prev.at), yOf(prev.score)),
          Offset(xOf(p.at), yOf(p.score)),
          line,
        );
      } else if (!joinedNext) {
        // An isolated window (gaps on both sides) is a dot, never bridged.
        canvas.drawCircle(
          Offset(xOf(p.at), yOf(p.score)),
          1.8,
          Paint()..color = _stressColor(p.score),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_StressCurvePainter old) =>
      old.points != points ||
      old.start != start ||
      old.end != end ||
      old.scaler != scaler;
}

Color _stressColor(double score) {
  final v = score.clamp(0.0, 3.0);
  if (v <= 1.5) return Color.lerp(_stressLow, _stressMedium, v / 1.5)!;
  return Color.lerp(_stressMedium, _stressHigh, (v - 1.5) / 1.5)!;
}

// ── Shared primitives ────────────────────────────────────────────────────────

final _bigFigure = title.copyWith(
  fontSize: 42,
  fontWeight: FontWeight.w800,
  height: 1.1,
  letterSpacing: -1,
  fontFeatures: _tabular,
);

class _SectionCard extends StatelessWidget {
  final String heading;
  final List<Widget> children;
  const _SectionCard({
    super.key,
    required this.heading,
    required this.children,
  });
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(18, 18, 18, 20),
    decoration: BoxDecoration(
      color: _card,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: _cardEdge, width: .8),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(heading.toUpperCase(), style: _heading),
        ),
        const SizedBox(height: 12),
        ...children,
      ],
    ),
  );
}

class _Headline extends StatelessWidget {
  final String value;
  final num current;
  final num? average;
  final bool higherIsBetter;
  const _Headline({
    required this.value,
    required this.current,
    required this.average,
    required this.higherIsBetter,
  });

  @override
  Widget build(BuildContext context) {
    final avg = average;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(value, style: _bigFigure),
              ),
            ),
            if (avg != null)
              _TrendArrow(
                current: current,
                average: avg,
                higherIsBetter: higherIsBetter,
              ),
          ],
        ),
        if (avg != null)
          Text(
            '${formatSleepPercent(avg)} $vs30DayAvgLabel',
            key: const Key('headline-average'),
            style: body.copyWith(
              fontSize: 13,
              color: subtle,
              fontWeight: FontWeight.w700,
              fontFeatures: _tabular,
            ),
          ),
      ],
    );
  }
}

class _TrendArrow extends StatelessWidget {
  final num current, average;
  final bool higherIsBetter;
  const _TrendArrow({
    required this.current,
    required this.average,
    required this.higherIsBetter,
  });
  @override
  Widget build(BuildContext context) {
    if (current == average) return const SizedBox(width: 4);
    final up = current > average;
    final good = up == higherIsBetter;
    return Icon(
      up ? Icons.arrow_drop_up : Icons.arrow_drop_down,
      size: 26,
      color: good ? _better : _worse,
    );
  }
}

class _LabelValue extends StatelessWidget {
  final String label, value;
  const _LabelValue(this.label, this.value);
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          label.toUpperCase(),
          style: micro.copyWith(
            fontSize: 12,
            color: const Color(0xffc9d1d7),
            letterSpacing: 1.5,
          ),
        ),
      ),
      const SizedBox(width: 8),
      Text(value, style: _figure),
    ],
  );
}

class _LegendRow extends StatelessWidget {
  final Widget swatch;
  final String label, value;
  const _LegendRow({
    super.key,
    required this.swatch,
    required this.label,
    required this.value,
  });
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        swatch,
        const SizedBox(width: 12),
        Expanded(child: Text(label, style: body.copyWith(fontSize: 16))),
        const SizedBox(width: 8),
        Text(value, style: _figure.copyWith(fontSize: 16)),
      ],
    ),
  );
}

class _Swatch extends StatelessWidget {
  final Color color;
  const _Swatch(this.color);
  @override
  Widget build(BuildContext context) => Container(
    width: 14,
    height: 14,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(3),
    ),
  );
}

class _HatchTrack extends StatelessWidget {
  final Color stripe;
  const _HatchTrack({this.stripe = _trackStripe});
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(6),
    child: CustomPaint(painter: _Hatch(stripe), child: const SizedBox.expand()),
  );
}

class _Hatch extends CustomPainter {
  final Color stripe;
  const _Hatch(this.stripe);
  @override
  void paint(Canvas canvas, Size size) =>
      _paintHatch(canvas, Offset.zero & size, _trackBase, stripe);
  @override
  bool shouldRepaint(_Hatch old) => old.stripe != stripe;
}

void _paintHatch(Canvas canvas, Rect r, Color base, Color stripe) {
  canvas.drawRect(r, Paint()..color = base);
  final p = Paint()
    ..color = stripe
    ..strokeWidth = 2.4;
  for (var x = r.left - r.height; x < r.right; x += 7) {
    canvas.drawLine(Offset(x, r.bottom), Offset(x + r.height, r.top), p);
  }
}

/// Translucent typical-range bracket with dashed vertical edges.
class _RangeBracket extends StatelessWidget {
  const _RangeBracket();
  @override
  Widget build(BuildContext context) =>
      const CustomPaint(painter: _RangePainter(), child: SizedBox.expand());
}

class _RangePainter extends CustomPainter {
  const _RangePainter();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = Colors.white.withValues(alpha: .16),
    );
    final edge = Paint()
      ..color = Colors.white.withValues(alpha: .85)
      ..strokeWidth = 1.4;
    for (final x in [0.7, size.width - .7]) {
      for (var y = 0.0; y < size.height; y += 5) {
        canvas.drawLine(
          Offset(x, y),
          Offset(x, math.min(y + 3, size.height)),
          edge,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_RangePainter old) => false;
}

enum _Align { leftMiddle, rightMiddle, center }

void _paintLabel(
  Canvas canvas,
  String text,
  Offset at, {
  required _Align align,
  required Color color,
  required double fontSize,
  required TextScaler scaler,
  bool pill = false,
}) {
  final tp = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        color: color,
        fontSize: fontSize,
        fontWeight: FontWeight.w700,
        fontFeatures: _tabular,
      ),
    ),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..layout();
  final dx = switch (align) {
    _Align.leftMiddle => at.dx,
    _Align.rightMiddle => at.dx - tp.width,
    _Align.center => at.dx - tp.width / 2,
  };
  final origin = Offset(dx, at.dy - tp.height / 2);
  if (pill) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        (origin - const Offset(4, 1)) & Size(tp.width + 8, tp.height + 2),
        const Radius.circular(4),
      ),
      Paint()..color = const Color(0xff0f1418),
    );
  }
  tp.paint(canvas, origin);
}

// ── Value guards (presentation only; never substitutes a value) ─────────────

double? _positive(num? v) =>
    v != null && v.isFinite && v > 0 ? v.toDouble() : null;

double? _nonNeg(num? v) =>
    v != null && v.isFinite && v >= 0 ? v.toDouble() : null;

double? _pct(num? v) =>
    v != null && v.isFinite && v >= 0 && v <= 100 ? v.toDouble() : null;

int? _minuteOfDay(int? v) => v != null && v >= 0 && v < 1440 ? v : null;

StageRange? _validRange(StageRange? r) {
  if (r == null) return null;
  final lo = r.lowPct, hi = r.highPct;
  if (!lo.isFinite || !hi.isFinite || lo < 0 || hi > 100 || hi < lo) {
    return null;
  }
  return r;
}
