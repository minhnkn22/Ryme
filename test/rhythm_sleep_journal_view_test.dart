// Widget tests for Slice U4: five-section Sleep breakdown + Sleep Coach
// (`sleep_coach_view.dart`) and Journal Impact / Behavior insights
// (`journal_impact_view.dart`).
//
// Synthetic fixtures only. Each layout runs at 320, 390, 402 (the 402×874
// reference capture geometry) and 430 logical px, at 1.0× and 2.0× text
// scale, and asserts zero overflow. Honesty checks assert that an absent
// typical range, need segment, optimal line, wake-event count, Sleep Coach
// row or 30-day average is never drawn, and that sleep stress abstains below
// 70% coverage.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/rhythm/day.dart' show NightTiming, TrendDay;
import 'package:openstrap_edge/rhythm/journal_impact.dart';
import 'package:openstrap_edge/rhythm/journal_impact_view.dart';
import 'package:openstrap_edge/rhythm/sleep_coach.dart';
import 'package:openstrap_edge/rhythm/sleep_coach_view.dart';
import 'package:openstrap_edge/rhythm/sleep_journal_copy.dart';
import 'package:openstrap_edge/rhythm/stress_copy.dart'
    show sleepStressCoverageText;
import 'package:openstrap_edge/rhythm/stress_day.dart';

const _widths = <double>[320, 390, 402, 430];
const _scales = <double>[1.0, 2.0];

int _epoch(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;

// ── Sleep fixtures ───────────────────────────────────────────────────────────

const SleepCoach _coachComplete = (
  needMin: 480,
  debtMin: 45,
  consistencyPct: 72,
  sri: null,
  sleepStressPct: 23,
  bedtime: '22:45',
  wake: '06:50',
  consistencyIsOverlap: false,
  minimumMin: 420,
  strainMin: 30,
  appliedDebtMin: 40,
  napCreditMin: 10,
);

// OpenStrap-native shape: strain bonus only, no healthy minimum, no applied
// debt, consistency from the 4-night overlap approximation, no plan times.
const SleepCoach _coachPartial = (
  needMin: 470,
  debtMin: null,
  consistencyPct: 64,
  sri: null,
  sleepStressPct: null,
  bedtime: null,
  wake: null,
  consistencyIsOverlap: true,
  minimumMin: null,
  strainMin: 25,
  appliedDebtMin: null,
  napCreditMin: null,
);

const SleepCoach _coachAbsent = (
  needMin: null,
  debtMin: null,
  consistencyPct: null,
  sri: null,
  sleepStressPct: null,
  bedtime: null,
  wake: null,
  consistencyIsOverlap: false,
  minimumMin: null,
  strainMin: null,
  appliedDebtMin: null,
  napCreditMin: null,
);

const SleepStagesSummary _stagesComplete = (
  durationMin: 400,
  inBedMin: 430,
  awakeMin: 30,
  lightMin: 220,
  deepMin: 80,
  remMin: 100,
  restorativeMin: 180,
  efficiencyPct: 93,
  confidence: .8,
  wakeEvents: 6,
  hasUnknownSpans: true,
);

const SleepStagesSummary _stagesPartial = (
  durationMin: 380,
  inBedMin: 410,
  awakeMin: 30,
  lightMin: 230,
  deepMin: 70,
  remMin: null,
  restorativeMin: null,
  efficiencyPct: null,
  confidence: null,
  wakeEvents: null,
  hasUnknownSpans: false,
);

const SleepTypicalRanges _typical = (
  awake: (lowPct: 4.0, highPct: 10.0),
  light: (lowPct: 45.0, highPct: 55.0),
  deep: (lowPct: 14.0, highPct: 21.0),
  rem: (lowPct: 20.0, highPct: 26.0),
  restorativeMin: 190,
);

const SleepSectionAverages _averages = (
  hoursVsNeededPct: 78,
  consistencyPct: 70,
  efficiencyPct: 91,
  highStressPct: 9,
);

final _stressStart = _epoch(DateTime(2026, 3, 4, 23));
final _stressEnd = _stressStart + 7 * 3600;

SleepStress _stress({double coverage = 23400 / 25200}) {
  final points = <({int at, double score})>[];
  for (var t = _stressStart; t < _stressEnd; t += kStressSlotSec) {
    // A 30-minute unobserved gap mid-night must not be bridged.
    if (t >= _stressStart + 3 * 3600 && t < _stressStart + 3 * 3600 + 1800) {
      continue;
    }
    final i = (t - _stressStart) ~/ kStressSlotSec;
    points.add((at: t, score: (i % 30) / 10.0));
  }
  return (
    start: _stressStart,
    end: _stressEnd,
    lowSec: 7200,
    mediumSec: 10800,
    highSec: 5400,
    coverage: coverage,
    highPct: 5400 * 100 / 23400,
    points: points,
  );
}

final _week = <TrendDay>[
  for (var d = 1; d <= 5; d++)
    (day: '2026-03-0$d', sleep: null, recovery: null, strain: null),
];

final _nights = <String, NightTiming>{
  for (var d = 1; d <= 5; d++)
    if (d != 3)
      '2026-03-0$d': (
        // Evening before the wake date (day 0 of March normalises to Feb 28).
        onset: _epoch(DateTime(2026, 3, d - 1, 23, 5 * d)),
        wake: _epoch(DateTime(2026, 3, d, 6, 40 + d)),
      ),
};

Widget _complete({VoidCallback? onOpenPlanner}) => SleepCoachView(
  coach: _coachComplete,
  stages: _stagesComplete,
  stress: _stress(),
  week: _week,
  nights: _nights,
  typical: _typical,
  averages: _averages,
  optimalBedMin: 22 * 60 + 45,
  optimalWakeMin: 6 * 60 + 50,
  window: (
    onset: _epoch(DateTime(2026, 3, 4, 23, 5)),
    wake: _epoch(DateTime(2026, 3, 5, 6, 15)),
  ),
  awakeSpans: [
    (
      start: _epoch(DateTime(2026, 3, 5, 1, 10)),
      end: _epoch(DateTime(2026, 3, 5, 1, 18)),
    ),
    (
      start: _epoch(DateTime(2026, 3, 5, 4, 2)),
      end: _epoch(DateTime(2026, 3, 5, 4, 5)),
    ),
  ],
  imported: true,
  onOpenPlanner: onOpenPlanner ?? () {},
);

Widget _partial() => SleepCoachView(
  coach: _coachPartial,
  stages: _stagesPartial,
  stress: _stress(coverage: .5),
  week: _week,
  nights: _nights,
  onOpenPlanner: () {},
);

Widget _absent() => const SleepCoachView(coach: _coachAbsent, stages: null);

// ── Journal fixtures (production-shaped getJournalInsights maps) ────────────

final Map<String, dynamic> _journalRaw = {
  'insights': [
    {
      'tag': 'alcohol',
      'outcome': 'readiness',
      'outcome_label': 'Recovery',
      'unit': '',
      'helped': false,
      'delta': -6,
      'delta_pct': -9,
      'n_with': 8,
      'n_without': 30,
    },
    {
      'tag': 'meditation',
      'outcome': 'rmssd',
      'unit': 'ms',
      'helped': true,
      'delta': 4.2,
      'delta_pct': 7,
      'n_with': 12,
      'n_without': 26,
    },
    {
      'tag': 'late_meal',
      'outcome': 'rhr',
      'unit': 'bpm',
      'helped': false,
      'delta': 2,
      'n_with': 9,
      'n_without': 29,
    },
  ],
  'numeric_insights': [
    {
      'field': 'caffeine_last_min',
      'field_label': 'Last caffeine',
      'field_unit': 'min',
      'binary': false,
      'outcome': 'efficiency',
      'unit': '%',
      'helped': false,
      'n': 40,
      'q': 0.03,
      'rho': -0.42,
      'rho_low': -0.6,
      'rho_high': -0.2,
      'slope_per_unit': -0.05,
    },
    {
      'field': 'stress_level',
      'field_label': 'Stress level',
      'field_unit': '',
      'binary': false,
      'outcome': 'readiness',
      'unit': '',
      'helped': false,
      'n': 35,
      'rho': -0.35,
    },
    {
      'field': 'cold_plunge',
      'field_label': 'Cold plunge',
      'binary': true,
      'outcome': 'rhr',
      'unit': 'bpm',
      'helped': true,
      'delta': -3,
      'n_with': 7,
      'n_without': 31,
      'q': 0.004,
    },
  ],
};

JournalImpactLoaded _loaded() => JournalImpactLoaded(impactCards(_journalRaw));

// ── Harness ──────────────────────────────────────────────────────────────────

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  double width = 402,
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 874);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: Builder(
        builder: (c) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            backgroundColor: const Color(0xff101416),
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: child,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Finder _key(String k) => find.byKey(Key(k));

Color? _textColor(WidgetTester tester, String text) =>
    tester.widget<Text>(find.text(text).first).style?.color;

void main() {
  group('layout: zero overflow', () {
    for (final width in _widths) {
      for (final scale in _scales) {
        final tag = '${width.toInt()}px @${scale}x';
        testWidgets('sleep complete $tag', (tester) async {
          await _pump(tester, _complete(), width: width, scale: scale);
          expect(tester.takeException(), isNull);
        });
        testWidgets('sleep partial $tag', (tester) async {
          await _pump(tester, _partial(), width: width, scale: scale);
          expect(tester.takeException(), isNull);
        });
        testWidgets('sleep absent $tag', (tester) async {
          await _pump(tester, _absent(), width: width, scale: scale);
          expect(tester.takeException(), isNull);
        });
        testWidgets('journal list + evidence sheet $tag', (tester) async {
          await _pump(
            tester,
            JournalImpactView(state: _loaded(), onRetry: () {}),
            width: width,
            scale: scale,
          );
          expect(tester.takeException(), isNull);
          await tester.ensureVisible(_key('impact-card-3'));
          await tester.tap(_key('impact-card-3'));
          await tester.pumpAndSettle();
          expect(_key('impact-evidence-sheet'), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
        testWidgets('journal empty + error $tag', (tester) async {
          await _pump(
            tester,
            Column(
              children: [
                const JournalImpactView(state: JournalImpactLoaded([])),
                JournalImpactView(
                  state: const JournalImpactFailed(),
                  onRetry: () {},
                ),
                BehaviorInsightsCard(state: _loaded(), onOpen: () {}),
                const BehaviorInsightsCard(state: JournalImpactLoaded([])),
                BehaviorInsightsCard(
                  state: const JournalImpactFailed(),
                  onRetry: () {},
                ),
              ],
            ),
            width: width,
            scale: scale,
          );
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('sleep breakdown: complete', () {
    testWidgets('draws every section with provided ranges and segments', (
      tester,
    ) async {
      await _pump(tester, _complete());
      for (final h in [
        stagesHeading,
        hoursVsNeededHeading,
        consistencyHeading,
        efficiencyHeading,
        sleepStressHeading,
      ]) {
        expect(find.text(h.toUpperCase()), findsOneWidget, reason: h);
      }
      // Stages: partition basis 430 → Light 220 = 51%.
      expect(_key('typical-range-legend'), findsOneWidget);
      for (final id in ['awake', 'light', 'deep', 'rem']) {
        expect(_key('typical-range-$id'), findsOneWidget, reason: id);
      }
      expect(find.text('51%'), findsOneWidget);
      // Stage duration header (four-stage partition) + efficiency Time in bed.
      expect(find.text(formatSleepDuration(430)), findsNWidgets(2));
      expect(find.text(restorativeSleepLabel.toUpperCase()), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SleepStagesCard),
          matching: find.text(formatSleepDuration(180)),
        ),
        findsOneWidget,
      );
      expect(_key('typical-restorative'), findsOneWidget);
      expect(find.text(unknownSpansNote), findsOneWidget);

      // Hours vs needed: 400 / 480 = 83%, all four breakdown rows.
      expect(find.text('83%'), findsOneWidget);
      expect(_key('hours-bar'), findsOneWidget);
      expect(_key('need-bar'), findsOneWidget);
      expect(_key('need-segment-minimum'), findsOneWidget);
      expect(_key('need-segment-strain'), findsOneWidget);
      expect(_key('need-segment-debt'), findsOneWidget);
      expect(_key('need-row-minimum'), findsOneWidget);
      expect(_key('need-row-strain'), findsOneWidget);
      expect(_key('need-row-debt'), findsOneWidget);
      expect(_key('need-row-nap'), findsOneWidget);
      expect(find.text(formatSignedDuration(-10)), findsOneWidget);
      expect(find.text(importedNeedFootnote), findsOneWidget);

      // Sleep Coach rows.
      expect(_key('coach-need'), findsOneWidget);
      expect(_key('coach-debt'), findsOneWidget);
      expect(_key('coach-bedtime'), findsOneWidget);
      expect(_key('coach-wake'), findsOneWidget);
      expect(find.text(suggestedWakeNote), findsOneWidget);
      expect(_key('sleep-coach-absent'), findsNothing);

      // Consistency: chart + optimal legend + imported note.
      expect(_key('consistency-chart'), findsOneWidget);
      expect(_key('optimal-legend'), findsOneWidget);
      expect(find.text(importedConsistencyNote), findsOneWidget);
      expect(_key('consistency-overlap'), findsNothing);

      // Efficiency: timeline + wake events.
      expect(find.text('93%'), findsOneWidget);
      expect(_key('efficiency-timeline'), findsOneWidget);
      expect(_key('wake-events-row'), findsOneWidget);
      expect(find.text('6'), findsOneWidget);

      // Stress: curve isolated in a RepaintBoundary, three bands.
      expect(tester.widget(_key('sleep-stress-curve')), isA<RepaintBoundary>());
      for (final id in ['high', 'medium', 'low']) {
        expect(_key('stress-band-$id'), findsOneWidget, reason: id);
      }
      Finder inStress(String text) => find.descendant(
        of: find.byType(SleepStressCard),
        matching: find.text(text),
      );
      expect(inStress('23%'), findsNWidgets(2)); // headline + High band
      expect(inStress('46%'), findsOneWidget); // Medium 10800/23400
      expect(inStress('31%'), findsOneWidget); // Low 7200/23400
      expect(
        find.descendant(
          of: _key('stress-band-high'),
          matching: find.text(formatSleepDuration(90)),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _key('stress-band-medium'),
          matching: find.text(formatSleepDuration(180)),
        ),
        findsOneWidget,
      );
      expect(find.text(sleepStressCoverageText(23400 / 25200)), findsOneWidget);
      expect(_key('sleep-stress-absent'), findsNothing);

      // 30-day averages on all four headlines.
      expect(_key('headline-average'), findsNWidgets(4));
    });

    testWidgets('planner action calls back', (tester) async {
      var opened = 0;
      await _pump(tester, _complete(onOpenPlanner: () => opened++));
      await tester.ensureVisible(_key('open-planner'));
      await tester.tap(_key('open-planner'));
      expect(opened, 1);
      expect(find.text(openSleepPlannerAction), findsOneWidget);
    });

    testWidgets('no planner CTA without a callback', (tester) async {
      await _pump(
        tester,
        const SleepCoachView(coach: _coachComplete, stages: _stagesComplete),
      );
      expect(_key('open-planner'), findsNothing);
    });
  });

  group('sleep breakdown: partial never draws absent inputs', () {
    testWidgets('no range, minimum, debt, nap, goal, wake row or average', (
      tester,
    ) async {
      await _pump(tester, _partial());
      // Stages: no typical range anywhere, REM shows a dash.
      expect(_key('typical-range-legend'), findsNothing);
      for (final id in ['awake', 'light', 'deep', 'rem']) {
        expect(_key('typical-range-$id'), findsNothing, reason: id);
      }
      expect(_key('typical-restorative'), findsNothing);
      expect(find.text(typicalRangeLegend.toUpperCase()), findsNothing);
      // Basis falls back to time in bed (410) → Light 230 = 56%.
      expect(find.text('56%'), findsOneWidget);
      expect(find.text(unknownSpansNote), findsNothing);

      // Need: unlabeled base + strain only; no inferred healthy minimum.
      expect(_key('need-segment-base'), findsOneWidget);
      expect(_key('need-segment-minimum'), findsNothing);
      expect(_key('need-segment-strain'), findsOneWidget);
      expect(_key('need-segment-debt'), findsNothing);
      expect(_key('need-row-minimum'), findsNothing);
      expect(_key('need-row-debt'), findsNothing);
      expect(_key('need-row-nap'), findsNothing);
      expect(find.text(healthyMinimumLabel), findsNothing);
      expect(find.text(napCreditLabel), findsNothing);
      expect(find.text(importedNeedFootnote), findsNothing);

      // Coach: no bedtime / wake goals, no debt row.
      expect(_key('coach-need'), findsOneWidget);
      expect(_key('coach-debt'), findsNothing);
      expect(_key('coach-bedtime'), findsNothing);
      expect(_key('coach-wake'), findsNothing);
      expect(find.text(suggestedWakeNote), findsNothing);

      // Consistency: overlap fallback flagged, no optimal lines, no average.
      expect(_key('consistency-overlap'), findsOneWidget);
      expect(find.text(overlapApproximationLabel), findsOneWidget);
      expect(find.text(overlapApproximationNote), findsOneWidget);
      expect(_key('optimal-legend'), findsNothing);
      expect(find.text(optimalBedtimeLabel.toUpperCase()), findsNothing);

      // Efficiency: percent not recorded, no timeline, no wake events.
      expect(find.text(efficiencyMissing), findsOneWidget);
      expect(_key('efficiency-timeline'), findsNothing);
      expect(_key('wake-events-row'), findsNothing);
      expect(find.text(wakeEventsLabel.toUpperCase()), findsNothing);

      // Stress: 50% coverage abstains, shows the measured coverage only.
      expect(_key('sleep-stress-absent'), findsOneWidget);
      expect(find.text(sleepStressMissing), findsOneWidget);
      expect(find.text(sleepStressCoverageText(.5)), findsOneWidget);
      expect(_key('sleep-stress-curve'), findsNothing);
      expect(_key('stress-band-high'), findsNothing);

      expect(_key('headline-average'), findsNothing);
    });

    testWidgets('measured zero segments stay as 0:00 rows, not bars', (
      tester,
    ) async {
      const SleepCoach zeros = (
        needMin: 450,
        debtMin: 0,
        consistencyPct: null,
        sri: 58,
        sleepStressPct: null,
        bedtime: null,
        wake: null,
        consistencyIsOverlap: false,
        minimumMin: null,
        strainMin: 0,
        appliedDebtMin: null,
        napCreditMin: 0,
      );
      await _pump(tester, const SleepCoachView(coach: zeros, stages: null));
      expect(_key('need-row-strain'), findsOneWidget);
      expect(_key('need-row-nap'), findsOneWidget);
      expect(_key('need-segment-strain'), findsNothing);
      expect(find.text('0:00'), findsNWidgets(3)); // strain, nap, coach debt
      // SRI is labelled as its own index, never as a percent.
      expect(_key('consistency-sri'), findsOneWidget);
      expect(find.text('58'), findsOneWidget);
      expect(find.text(sriLabel), findsOneWidget);
      expect(find.text(sriScaleNote), findsOneWidget);
    });

    testWidgets('historical and stale plan notices', (tester) async {
      await _pump(
        tester,
        const SleepCoachView(
          coach: _coachPartial,
          stages: _stagesPartial,
          isToday: false,
          planStale: true,
        ),
      );
      expect(find.text(historicalPlanNote), findsOneWidget);
      expect(find.text(sleepCoachStaleNotice), findsOneWidget);
    });

    testWidgets('invalid typical range is treated as absent', (tester) async {
      await _pump(
        tester,
        const SleepCoachView(
          coach: _coachComplete,
          stages: _stagesComplete,
          typical: (
            awake: (lowPct: 12.0, highPct: 4.0),
            light: null,
            deep: (lowPct: double.nan, highPct: 20.0),
            rem: null,
            restorativeMin: null,
          ),
        ),
      );
      expect(_key('typical-range-legend'), findsNothing);
      expect(_key('typical-range-awake'), findsNothing);
      expect(_key('typical-range-deep'), findsNothing);
    });
  });

  group('sleep breakdown: absent', () {
    testWidgets('every section shows its honest empty copy', (tester) async {
      await _pump(tester, _absent());
      expect(_key('stages-absent'), findsOneWidget);
      expect(find.text(stagesMissing), findsOneWidget);
      expect(find.text(sleepNeedMissing), findsOneWidget);
      expect(find.text(sleepCoachUnavailable), findsOneWidget);
      expect(find.text(consistencyMissing), findsOneWidget);
      expect(_key('efficiency-absent'), findsOneWidget);
      expect(find.text(efficiencyMissing), findsOneWidget);
      expect(_key('sleep-stress-absent'), findsOneWidget);
      expect(find.text(sleepStressMissing), findsOneWidget);
      for (final k in [
        'hours-bar',
        'need-bar',
        'consistency-chart',
        'sleep-stress-curve',
        'wake-events-row',
        'headline-average',
        'coach-need',
      ]) {
        expect(_key(k), findsNothing, reason: k);
      }
      // No fabricated zero percent or duration anywhere.
      expect(find.text('0%'), findsNothing);
      expect(find.text('0:00'), findsNothing);
    });
  });

  group('journal impact', () {
    testWidgets('full list: sections, colours, arrows, badges', (tester) async {
      await _pump(tester, JournalImpactView(state: _loaded()));
      expect(find.text(tagsSectionHeading.toUpperCase()), findsOneWidget);
      expect(find.text(dosesSectionHeading.toUpperCase()), findsOneWidget);
      for (var i = 0; i < 6; i++) {
        expect(_key('impact-card-$i'), findsOneWidget, reason: '$i');
      }
      // Exact figures from the E5 model, coloured by `helped`.
      expect(find.text('-9%'), findsOneWidget);
      expect(find.text('+7%'), findsOneWidget);
      expect(find.text('-3 bpm'), findsOneWidget);
      expect(find.text(lowerWithMoreLabel), findsOneWidget);
      final helped = _textColor(tester, '+7%');
      final hurt = _textColor(tester, '-9%');
      expect(helped, isNot(hurt));
      // Lower RHR that helped shares the helped colour, arrow points down.
      expect(_textColor(tester, '-3 bpm'), helped);
      expect(impactDirection('-3 bpm'), -1);
      expect(impactDirection('+7%'), 1);
      expect(impactDirection(lowerWithMoreLabel), -1);
      expect(impactDirection(higherWhenLaterLabel), 1);
      // Only rows with a supplied q get a badge (caffeine + cold plunge).
      expect(_key('impact-confidence'), findsNWidgets(2));
      expect(find.text('Adjusted q = 0.03'), findsOneWidget);
      expect(find.text('Adjusted q < 0.01'), findsOneWidget);
      expect(find.text(evidenceDisclaimer), findsOneWidget);
      expect(find.text(measuredOnlyNote), findsOneWidget);
    });

    testWidgets('WHOOP list, evidence sheet and preview disclose the source', (tester) async {
      final state = JournalImpactLoaded(_loaded().cards, imported: true);
      await _pump(tester, JournalImpactView(state: state));
      expect(find.text(measuredOnlyNote), findsNothing);
      expect(find.text(fromWhoopHistory), findsOneWidget);
      await tester.tap(_key('impact-card-0'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: _key('impact-evidence-sheet'),
          matching: find.text(fromWhoopHistory)), findsOneWidget);
      expect(find.text(measuredOnlyNote), findsNothing);
      Navigator.of(tester.element(_key('impact-evidence-sheet'))).pop();
      await tester.pumpAndSettle();
      await _pump(tester, BehaviorInsightsCard(state: state));
      expect(find.descendant(of: _key('behavior-insights-card'),
          matching: find.text(fromWhoopHistory)), findsOneWidget);
    });

    testWidgets('evidence sheet says when no q-value is reported', (
      tester,
    ) async {
      await _pump(tester, JournalImpactView(state: _loaded()));
      await tester.tap(_key('impact-card-0'));
      await tester.pumpAndSettle();
      expect(find.text(evidenceSheetTitle.toUpperCase()), findsOneWidget);
      expect(find.text(noConfidenceNote), findsOneWidget);
      expect(find.text(evidenceDisclaimer), findsNWidgets(2));
    });

    testWidgets('empty state is distinct from error', (tester) async {
      await _pump(
        tester,
        const JournalImpactView(state: JournalImpactLoaded([])),
      );
      expect(_key('impact-empty'), findsOneWidget);
      expect(find.text(impactEmptyTitle), findsOneWidget);
      expect(find.text(impactEmptyBody), findsOneWidget);
      expect(find.text(impactErrorTitle), findsNothing);
      expect(find.text(impactRetryAction), findsNothing);
    });

    testWidgets('error state retries', (tester) async {
      var retried = 0;
      await _pump(
        tester,
        JournalImpactView(
          state: const JournalImpactFailed(),
          onRetry: () => retried++,
        ),
      );
      expect(find.text(impactErrorTitle), findsOneWidget);
      expect(find.text(impactErrorBody), findsOneWidget);
      await tester.tap(_key('impact-retry'));
      expect(retried, 1);
      expect(find.text(impactEmptyTitle), findsNothing);
    });

    testWidgets('loading shows no findings and no empty copy', (tester) async {
      await _pump(tester, const JournalImpactView(state: null));
      expect(_key('impact-loading'), findsOneWidget);
      expect(find.text(impactEmptyTitle), findsNothing);
    });
  });

  group('behavior insights preview', () {
    testWidgets('pills, +N more and tap-through', (tester) async {
      var opened = 0;
      await _pump(
        tester,
        BehaviorInsightsCard(state: _loaded(), onOpen: () => opened++),
      );
      expect(find.text(behaviorInsightsHeading.toUpperCase()), findsOneWidget);
      expect(_key('impact-pill-0'), findsOneWidget);
      expect(_key('impact-pill-1'), findsOneWidget);
      expect(_key('impact-pill-2'), findsNothing);
      expect(find.text(formatImpactMoreCount(4)), findsOneWidget);
      expect(find.text('Alcohol'), findsOneWidget);
      await tester.tap(_key('behavior-insights-card'));
      expect(opened, 1);
    });

    testWidgets('no +N pill when everything fits', (tester) async {
      await _pump(tester, BehaviorInsightsCard(state: _loaded(), maxPills: 6));
      expect(_key('impact-more'), findsNothing);
      expect(_key('impact-pill-5'), findsOneWidget);
    });

    testWidgets('empty and error previews', (tester) async {
      var retried = 0;
      await _pump(
        tester,
        Column(
          children: [
            const BehaviorInsightsCard(state: JournalImpactLoaded([])),
            BehaviorInsightsCard(
              state: const JournalImpactFailed(),
              onRetry: () => retried++,
            ),
          ],
        ),
      );
      expect(_key('insights-empty'), findsOneWidget);
      expect(_key('insights-error'), findsOneWidget);
      expect(_key('impact-pill-0'), findsNothing);
      await tester.tap(_key('insights-retry'));
      expect(retried, 1);
    });
  });
}
