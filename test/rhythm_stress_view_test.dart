// Widget tests for the Stress Monitor (U3) and the Health tab preview card.
//
// Fixtures are synthetic slot patterns, never personal readings or copies of
// the WHOOP reference captures.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/rhythm/day.dart';
import 'package:openstrap_edge/rhythm/stress.dart';
import 'package:openstrap_edge/rhythm/stress_copy.dart';
import 'package:openstrap_edge/rhythm/stress_day.dart';

const _label = '2026-03-10';

/// A finished past day: low night, a no-reading gap, medium day, a logged
/// workout, a high-movement run and a high-stress stretch.
StressDay _pastDay({bool motionKnown = true, bool observed = true}) {
  final start = localDayStartSec(_label)!;
  final end = localDayEndSec(_label)!;
  final n = stressSlotCount(start, end);
  final scores = List<int?>.generate(n, (i) {
    if (!observed) return null;
    if (i < 96) return 4 + i % 5;
    if (i < 108) return null;
    if (i < 180) return 12 + i % 6;
    if (i < 192) return 25;
    if (i < 198) return 18;
    if (i < 216) return 21 + i % 6;
    return 13;
  });
  final motion = List<bool?>.generate(
    n,
    (i) => motionKnown ? (i >= 192 && i < 198) : null,
  );
  return buildStressDay(
    day: _label,
    start: start,
    end: end,
    throughTs: end,
    rawScores: scores,
    motionFlags: motion,
    isFinal: true,
    sessions: [
      {
        'status': 'done',
        'start_ts': start + 180 * kStressSlotSec,
        'end_ts': start + 192 * kStressSlotSec,
      },
    ],
  );
}

/// An unfinished day observed through noon.
StressDay _openDay() {
  final start = localDayStartSec(_label)!;
  final end = localDayEndSec(_label)!;
  final n = stressSlotCount(start, end);
  final through = start + 144 * kStressSlotSec;
  return buildStressDay(
    day: _label,
    start: start,
    end: end,
    throughTs: through,
    rawScores: [for (var i = 0; i < n; i++) i < 144 ? 8 + i % 9 : null],
    motionFlags: List<bool?>.filled(n, false),
    isFinal: false,
  );
}

const _sizes = <Size>[
  Size(320, 568),
  Size(390, 844),
  Size(402, 874),
  Size(430, 932),
];

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(390, 844),
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_app(child, scale: scale));
  await tester.pumpAndSettle();
}

Widget _app(Widget child, {double scale = 1}) => MaterialApp(
  builder: (c, w) => MediaQuery(
    data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
    child: w!,
  ),
  home: child,
);

/// Scrolls the monitor end to end so every lazily built section lays out.
Future<void> _scrollAll(WidgetTester tester) async {
  final scrollable = find.byType(Scrollable).first;
  for (var i = 0; i < 40; i++) {
    final position = tester.state<ScrollableState>(scrollable).position;
    if (position.pixels >= position.maxScrollExtent) break;
    await tester.drag(scrollable, const Offset(0, -260));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }
}

StressView _view({
  StressDay? day,
  List<StressPoint> points = const [],
  StressPoint? live,
  String? status,
  num? overnight,
  bool failed = false,
  VoidCallback? reload,
  VoidCallback? previous,
  VoidCallback? next,
  String date = 'Mar 10',
}) => StressView(
  date: date,
  points: day?.points ?? points,
  day: day,
  live: live,
  status: status,
  overnight: overnight,
  failed: failed,
  reload: reload,
  previous: previous,
  next: next,
  breathe: () {},
);

double _xFor(Rect trace, int t, int start, int span) =>
    trace.left + 4 + (t - start) / span * (trace.width - 8);

void main() {
  final past = _pastDay();

  test('typed excluded runs keep workout and high movement apart', () {
    final masks = stressMasksOf(past);
    expect(masks, hasLength(2));
    expect(masks[0].workout, isTrue);
    expect(masks[0].start, past.start + 180 * kStressSlotSec);
    expect(masks[0].end, past.start + 192 * kStressSlotSec);
    expect(masks[1].workout, isFalse);
    expect(masks[1].end, past.start + 198 * kStressSlotSec);
    // Masks come from sessions and motion flags, independent of scores.
    expect(stressMasksOf(_pastDay(observed: false)), hasLength(2));
    expect(stressMasksOf(_openDay()), isEmpty);
  });

  for (final size in _sizes) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('cached past day lays out at ${size.width.toInt()}×'
          '${size.height.toInt()} text ×$scale without overflow', (
        tester,
      ) async {
        await _pump(
          tester,
          _view(day: past),
          size: size,
          scale: scale,
        );
        expect(find.text(stressMonitorTitle), findsOneWidget);
        expect(find.text('MAR 10'), findsOneWidget);
        expect(find.text(stressRecordedHeading), findsOneWidget);
        expect(find.byKey(const Key('stress-trace')), findsOneWidget);
        await _scrollAll(tester);
        expect(find.text(stressFooterEstimate()), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        'preview card lays out at ${size.width.toInt()} text ×$scale',
        (tester) async {
          for (final day in [past, null, _pastDay(observed: false)]) {
            await _pump(
              tester,
              // Mounted like the Health tab: inside a scrolling list.
              Scaffold(
                body: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [StressPreviewCard(day: day, onTap: () {})],
                ),
              ),
              size: size,
              scale: scale,
            );
            expect(tester.takeException(), isNull);
          }
        },
      );
    }
  }

  testWidgets('cached past day shows durations, coverage and masked spans', (
    tester,
  ) async {
    await _pump(tester, _view(day: past), size: const Size(402, 874));
    // Gauge shows the last recorded slot of the day.
    final last = past.points.last;
    expect(find.text(last.score.toStringAsFixed(1)), findsOneWidget);
    expect(
      find.text(
        stressTimestampCaption(
          selected: false,
          live: false,
          clock: clockAt(last.at),
        ),
      ),
      findsOneWidget,
    );
    // Legend under the trace names both excluded kinds.
    expect(find.text(stressWorkoutMaskLabel), findsWidgets);
    expect(find.text(stressMotionMaskLabel), findsWidgets);

    await tester.scrollUntilVisible(find.text(stressTotalDayHeading), 200);
    expect(past.lowMin, 480);
    expect(past.highMin, 90);
    for (final m in [past.lowMin, past.mediumMin, past.highMin]) {
      expect(find.text(formatStressMinutes(m)), findsOneWidget);
    }
    // Column labels (the gauge also names the latest MEDIUM band).
    expect(find.text('LOW'), findsOneWidget);
    expect(find.text('MEDIUM'), findsNWidgets(2));
    expect(find.text('HIGH'), findsOneWidget);
    await tester.scrollUntilVisible(find.text(stressMaskedSpansNote), 200);
    expect(
      find.text(
        stressCoverageSummary(
          observedMin: past.lowMin + past.mediumMin + past.highMin,
          excludedMin: past.excludedMin,
          noReadingMin: past.noReadingMin,
        ),
      ),
      findsOneWidget,
    );
    expect(past.excludedMin, 90);
    expect(find.text(stressExcludedSpansHeading), findsOneWidget);
    final masks = stressMasksOf(past);
    for (final m in masks) {
      expect(
        find.text(formatStressSpan(clockAt(m.start), clockAt(m.end))),
        findsOneWidget,
      );
    }
    expect(find.text(stressMotionEstimateNote), findsOneWidget);
    expect(find.text(stressMotionNotFilteredNote), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('trace sits in a RepaintBoundary with shaded spans', (
    tester,
  ) async {
    await _pump(tester, _view(day: past));
    final trace = find.byKey(const Key('stress-trace'));
    expect(
      find.descendant(of: trace, matching: find.byType(RepaintBoundary)),
      findsWidgets,
    );
    expect(
      find.descendant(of: trace, matching: find.byType(CustomPaint)),
      findsOneWidget,
    );
  });

  testWidgets('motion-unmasked day discloses that movement is not filtered', (
    tester,
  ) async {
    final day = _pastDay(motionKnown: false);
    expect(day.motionMasked, isFalse);
    await _pump(tester, _view(day: day));
    await tester.scrollUntilVisible(
      find.text(stressMotionNotFilteredNote),
      200,
    );
    expect(find.text(stressMotionNotFilteredNote), findsOneWidget);
    expect(find.text(stressMotionEstimateNote), findsNothing);
    // Workout masks still apply without motion data.
    expect(find.text(stressMaskedSpansNote), findsOneWidget);
  });

  testWidgets('scrubbing is gap-aware: excluded spans never snap to a score', (
    tester,
  ) async {
    await _pump(tester, _view(day: past));
    final rect = tester.getRect(find.byKey(const Key('stress-trace')));
    final span = past.end - past.start;

    // Middle of the logged workout.
    final inWorkout = past.start + 186 * kStressSlotSec;
    await tester.tapAt(
      Offset(_xFor(rect, inWorkout, past.start, span), rect.top + 60),
    );
    await tester.pumpAndSettle();
    expect(find.text(stressLatestAction), findsOneWidget);
    expect(find.text(stressWorkoutMaskLabel.toUpperCase()), findsOneWidget);
    expect(find.text(stressAbsentValue), findsOneWidget);
    expect(find.textContaining(stressSelected), findsOneWidget);

    // Middle of the night: snaps to an observed low slot.
    final inNight = past.start + 48 * kStressSlotSec;
    await tester.tapAt(
      Offset(_xFor(rect, inNight, past.start, span), rect.top + 60),
    );
    await tester.pumpAndSettle();
    expect(find.text(stressBandLow.toUpperCase()), findsWidgets);
    expect(find.text(stressWorkoutMaskLabel.toUpperCase()), findsNothing);
    expect(find.textContaining('INSPECTING'), findsOneWidget);

    // Middle of the no-reading gap.
    final inGap = past.start + 102 * kStressSlotSec;
    await tester.tapAt(
      Offset(_xFor(rect, inGap, past.start, span), rect.top + 60),
    );
    await tester.pumpAndSettle();
    expect(find.text(stressNoReadingUpper), findsOneWidget);

    await tester.tap(find.text(stressLatestAction));
    await tester.pumpAndSettle();
    expect(find.text(stressRecordedHeading), findsOneWidget);
    expect(
      find.text(past.points.last.score.toStringAsFixed(1)),
      findsOneWidget,
    );
  });

  testWidgets('3-hour zoom uses the same day domain and resets on day change', (
    tester,
  ) async {
    var previous = 0, next = 0;
    Widget screen(String date) => _view(
      day: past,
      date: date,
      previous: () => previous++,
      next: () => next++,
    );
    await _pump(tester, screen('Mar 10'));
    expect(find.text(clockAt(past.start)), findsWidgets);
    await tester.tap(find.byTooltip(stressThreeHoursTooltip));
    await tester.pumpAndSettle();
    expect(find.text(stressLastThreeHoursHeading), findsOneWidget);
    // Final day: the window ends at the day end, three hours earlier starts it.
    expect(find.text(clockAt(past.end - 3 * 3600)), findsOneWidget);
    expect(find.byTooltip(stressFullDayTooltip), findsOneWidget);

    await tester.tap(find.byTooltip(stressPreviousDayTooltip));
    await tester.tap(find.byTooltip(stressNextDayTooltip));
    expect(previous, 1);
    expect(next, 1);

    await tester.pumpWidget(_app(screen('Mar 9')));
    await tester.pumpAndSettle();
    expect(find.text(stressRecordedHeading), findsOneWidget);
    expect(find.byTooltip(stressThreeHoursTooltip), findsOneWidget);
  });

  testWidgets('live estimate shows freshness and the unfinished-day edge', (
    tester,
  ) async {
    final day = _openDay();
    final live = (at: day.throughTs + 90, score: 2.4);
    await _pump(tester, _view(day: day, live: live, date: 'Today'));
    expect(find.text('2.4'), findsOneWidget);
    expect(find.text(stressBandHigh.toUpperCase()), findsWidgets);
    expect(
      find.text(
        stressTimestampCaption(
          selected: false,
          live: true,
          clock: clockAt(live.at),
        ),
      ),
      findsOneWidget,
    );

    // Without a fresh live window the last cached slot is labelled as such.
    await tester.pumpWidget(_app(_view(day: day, date: 'Today')));
    await tester.pumpAndSettle();
    final last = day.points.last;
    expect(
      find.text(
        stressTimestampCaption(
          selected: false,
          live: false,
          clock: clockAt(last.at),
        ),
      ),
      findsOneWidget,
    );
    expect(find.textContaining(stressLiveEstimate), findsNothing);

    // Zoom ends at the data edge, not at midnight.
    await tester.tap(find.byTooltip(stressThreeHoursTooltip));
    await tester.pumpAndSettle();
    expect(find.text(clockAt(day.throughTs)), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('absent day shows a dash, never zero, and offers a re-check', (
    tester,
  ) async {
    var reloads = 0;
    final day = _pastDay(observed: false, motionKnown: false);
    await _pump(
      tester,
      _view(day: day, status: stressEmptyDayStatus, reload: () => reloads++),
    );
    expect(find.text(stressAbsentValue), findsOneWidget);
    expect(find.text(stressNoReadingUpper), findsOneWidget);
    expect(find.text(stressWaitingForBeats), findsOneWidget);
    expect(find.text(stressEmptyDayStatus), findsOneWidget);
    // The logged workout is still shaded, but no score is drawn or counted.
    expect(find.text(stressExcludedSpansHeading), findsNothing);
    await tester.tap(find.text(stressCheckAgainAction));
    expect(reloads, 1);
    await tester.scrollUntilVisible(find.text(stressNoObservedSummary), 200);
    await tester.scrollUntilVisible(find.text(stressExcludedSpansHeading), 200);
    expect(find.text(stressExcludedSpansHeading), findsOneWidget);
    expect(find.text(formatStressMinutes(0)), findsNothing);
    expect(find.text('LOW'), findsNothing);
  });

  testWidgets('load error offers Retry', (tester) async {
    var reloads = 0;
    await _pump(
      tester,
      _view(
        status: stressLoadErrorStatus,
        failed: true,
        reload: () => reloads++,
      ),
    );
    expect(find.text(stressLoadErrorStatus), findsOneWidget);
    await tester.tap(find.text(stressRetryAction));
    expect(reloads, 1);
    expect(find.text(stressCheckAgainAction), findsNothing);
  });

  testWidgets('overnight 0–100 index never stands in for the 0–3 curve', (
    tester,
  ) async {
    await _pump(tester, _view(overnight: 80));
    expect(find.text(stressAbsentValue), findsOneWidget);
    expect(find.text(stressNoReadingUpper), findsOneWidget);
    expect(find.text('80'), findsNothing);
    expect(find.byKey(const Key('stress-trace')), findsNothing);
    await tester.scrollUntilVisible(
      find.text(stressFooterEstimate(overnight: 80)),
      200,
    );
    expect(find.text(stressFooterEstimate(overnight: 80)), findsOneWidget);
  });

  testWidgets('legacy points-only input keeps the sample app working', (
    tester,
  ) async {
    const base = 1767225600;
    await _pump(
      tester,
      _view(
        points: [
          for (int i = 0; i < 40; i++)
            (at: base + i * 300, score: (i % 3) + .5),
        ],
      ),
    );
    expect(find.text(stressRecordedHeading), findsOneWidget);
    await tester.scrollUntilVisible(find.text(stressTotalDayHeading), 200);
    expect(find.text(stressRecordedWindowsCount(40)), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('StressPreviewCard', () {
    testWidgets('shows today\'s high stress as H:MM hrs with a sparkline', (
      tester,
    ) async {
      var taps = 0;
      await _pump(
        tester,
        Scaffold(
          body: StressPreviewCard(day: past, onTap: () => taps++),
        ),
        size: const Size(402, 874),
      );
      expect(find.text(healthStressPreviewTitle), findsOneWidget);
      expect(find.text(healthTodaysHighStressHeading), findsOneWidget);
      expect(
        find.text(
          healthHighStressText(
            observedMin: past.lowMin + past.mediumMin + past.highMin,
            highMin: past.highMin,
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('1:30 hrs'), findsOneWidget);
      expect(find.text(healthHighStressEmptyNote), findsNothing);
      final spark = find.byKey(const Key('stress-preview-trace'));
      expect(
        find.ancestor(of: spark, matching: find.byType(RepaintBoundary)),
        findsWidgets,
      );
      await tester.tap(find.byType(StressPreviewCard));
      expect(taps, 1);
    });

    testWidgets('absent observations show a dash, never 0:00 hrs', (
      tester,
    ) async {
      for (final day in [null, _pastDay(observed: false)]) {
        await _pump(tester, Scaffold(body: StressPreviewCard(day: day)));
        expect(find.text(stressAbsentValue), findsOneWidget);
        expect(find.text('0:00 hrs'), findsNothing);
        expect(find.text(healthHighStressEmptyNote), findsOneWidget);
      }
    });

    testWidgets('observed day without high stress is an honest 0:00 hrs', (
      tester,
    ) async {
      final start = localDayStartSec(_label)!;
      final end = localDayEndSec(_label)!;
      final n = stressSlotCount(start, end);
      final calm = buildStressDay(
        day: _label,
        start: start,
        end: end,
        throughTs: start + 24 * kStressSlotSec,
        rawScores: [for (var i = 0; i < n; i++) i < 24 ? 5 : null],
        motionFlags: List<bool?>.filled(n, null),
        isFinal: false,
      );
      await _pump(
        tester,
        Scaffold(
          body: StressPreviewCard(
            day: calm,
            live: (at: calm.throughTs + 30, score: .7),
          ),
        ),
      );
      expect(find.text('0:00 hrs'), findsOneWidget);
      expect(find.text(healthHighStressEmptyNote), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
