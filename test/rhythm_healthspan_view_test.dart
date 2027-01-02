// Widget tests for the Healthspan hero and detail screen (Slice U2).
//
// All figures are synthetic. Type is loaded from the bundled Manrope, because
// the test font is about twice as wide and would report overflows that no
// device has. Every layout case fails on any RenderFlex overflow.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/rhythm/healthspan.dart';
import 'package:openstrap_edge/rhythm/healthspan_copy.dart';
import 'package:openstrap_edge/rhythm/healthspan_view.dart';
import 'package:openstrap_edge/ui2/theme.dart' show buildTheme;

final _widths = {320.0: 568.0, 390.0: 844.0, 402.0: 874.0, 430.0: 932.0};

Future<void> _loadType() async {
  for (final family in const ['Manrope', '.SF Pro Text']) {
    final loader = FontLoader(family);
    for (final f in Directory('assets/fonts/Manrope').listSync()) {
      if (f is! File || !f.path.endsWith('.ttf')) continue;
      loader.addFont(
        f.readAsBytes().then(
          (b) => ByteData.sublistView(Uint8List.fromList(b)),
        ),
      );
    }
    await loader.load();
  }
}

const _values = <Pillar, (double, double)>{
  Pillar.sleepHours: (6.4, 6.9),
  Pillar.sleepConsistency: (71, 66),
  Pillar.zones13: (82, 95),
  Pillar.zones45: (0, 6),
  Pillar.strength: (22, 40),
  Pillar.steps: (6120, 9050),
  Pillar.vo2max: (44, 43),
  Pillar.restingHr: (66, 69),
  Pillar.leanMass: (18.6, 18.6),
};

const _years = <Pillar, double>{
  Pillar.sleepHours: .2,
  Pillar.zones13: .4,
  Pillar.zones45: 0,
  Pillar.strength: -.6,
  Pillar.steps: .9,
  Pillar.vo2max: -1.0,
  Pillar.restingHr: 1.1,
};

PillarResult _row(
  Pillar p, {
  required double? value,
  double? years,
  bool importedScale = false,
  int validDays = 120,
  int importedDays = 0,
  bool clamped = false,
  String? reason,
}) {
  final spec = kHealthspanAnchors[p]!;
  return (
    pillar: p,
    value: value,
    unit: spec.unit,
    years: spec.verified ? years : null,
    scored: spec.verified && years != null,
    verified: spec.verified,
    clamped: clamped,
    importedScale: importedScale,
    validDays: validDays,
    importedDays: importedDays,
    reason: reason,
  );
}

Healthspan _span({
  double? offset = 2.3,
  double? pace = 1.4,
  bool clamped = false,
  double? previous = 1.7,
  Map<Pillar, PillarResult> baseline = const {},
  Map<Pillar, PillarResult> recent = const {},
}) => (
  age: 40,
  offsetYears: offset,
  physiologicalAge: offset == null ? null : 40 + offset,
  pace: pace,
  paceClamped: clamped,
  previousPace: previous,
  baseline: [
    for (final p in Pillar.values)
      baseline[p] ?? _row(p, value: _values[p]!.$1, years: _years[p]),
  ],
  recent: [
    for (final p in Pillar.values)
      recent[p] ??
          _row(p, value: _values[p]!.$2, years: _years[p], validDays: 28),
  ],
  scoredPillars: 7,
  nativeDays: 120,
  importedDays: 14,
  ageReason: offset == null ? 'Need at least 6 scored pillars (have 3)' : null,
  paceReason: pace == null ? 'Need at least 5 matched pillars (have 2)' : null,
);

/// Nothing measured anywhere.
Healthspan _blank() => _span(
  offset: null,
  pace: null,
  previous: null,
  baseline: {
    for (final p in Pillar.values)
      p: _row(p, value: null, validDays: 0, reason: 'Need 21 nights (have 0)'),
  },
  recent: {
    for (final p in Pillar.values)
      p: _row(p, value: null, validDays: 0, reason: 'Need 10 nights (have 0)'),
  },
);

void _view(WidgetTester t, double width) {
  t.view
    ..physicalSize = Size(width, _widths[width]!)
    ..devicePixelRatio = 1
    ..padding = const FakeViewPadding(top: 62, bottom: 34);
  addTearDown(t.view.reset);
}

Widget _app(Widget child, {double scale = 1, bool still = true}) => MaterialApp(
  theme: buildTheme(Brightness.light),
  builder: (context, page) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: still),
    child: page!,
  ),
  home: child,
);

Widget _hero(Widget card, {double scale = 1, bool still = true}) => _app(
  Scaffold(
    body: SafeArea(
      child: ListView(padding: const EdgeInsets.all(16), children: [card]),
    ),
  ),
  scale: scale,
  still: still,
);

/// Brings [text] on screen and clear of the pinned summary.
Future<void> _reveal(WidgetTester t, Finder target) async {
  await t.scrollUntilVisible(
    target,
    120,
    scrollable: find.byType(Scrollable).first,
  );
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  final y = t.getCenter(target).dy;
  if (y < 240) {
    final position = Scrollable.of(t.element(target)).position;
    position.jumpTo(position.pixels - (250 - y));
    await t.pumpAndSettle();
  }
}

/// The detail screen on a tall surface, so all nine rows are built at once.
Future<void> _tall(WidgetTester t, Widget screen) async {
  t.view
    ..physicalSize = const Size(402, 3600)
    ..devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(_app(screen));
  await t.pumpAndSettle();
}

Finder _pillar(Pillar p) => find.byKey(ValueKey(p));
Finder _in(Pillar p, Finder f) => find.descendant(of: _pillar(p), matching: f);

Future<void> _toggle(WidgetTester t, Pillar p) async {
  await t.tap(_in(p, find.byType(IconButton)));
  await t.pumpAndSettle();
}

void main() {
  setUpAll(_loadType);

  group('layout', () {
    for (final width in _widths.keys) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('hero fits at $width, text x$scale', (t) async {
          _view(t, width);
          for (final data in [
            null,
            _span(),
            _blank(),
            _span(pace: -1, clamped: true),
            _span(pace: 3, clamped: true),
            _span(offset: -11.6, pace: .2, previous: .1),
          ]) {
            await t.pumpWidget(
              _hero(
                HealthspanHeroCard(data: data, onOpenDetail: () {}),
                scale: scale,
              ),
            );
            await t.pump();
            expect(t.takeException(), isNull);
          }
        });

        testWidgets('detail fits at $width, text x$scale', (t) async {
          _view(t, width);
          for (final data in [_span(), _blank()]) {
            await t.pumpWidget(
              _app(
                HealthspanDetailScreen(
                  key: UniqueKey(),
                  data: data,
                  through: '2026-03-10',
                  onPreviousWindow: () {},
                  onViewTrend: (_) {},
                  leanMass: (kg: 58.4, day: '2026-02-01'),
                  onSaveLeanMass: ({required kg, required measuredDay}) async =>
                      true,
                ),
                scale: scale,
              ),
            );
            await t.pumpAndSettle();
            for (final p in [
              ...kSleepPillars,
              ...kStrainPillars,
              ...kFitnessPillars,
            ]) {
              final chevron = _in(p, find.byType(IconButton));
              await _reveal(t, chevron);
              if (p != kSleepPillars.first) await _toggle(t, p);
              expect(
                _in(p, find.text(HealthspanCopy.pillarExplanation(p))),
                findsOneWidget,
              );
              expect(t.takeException(), isNull, reason: p.name);
            }
          }
        });
      }
    }

    testWidgets('both sheets fit at 320 with large text', (t) async {
      _view(t, 320);
      await t.pumpWidget(
        _app(
          HealthspanDetailScreen(
            data: _span(),
            hasProfileHeight: false,
            leanMass: (kg: 58.4, day: '2026-02-01'),
            onSaveLeanMass: ({required kg, required measuredDay}) async => true,
          ),
          scale: 2,
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byTooltip(HealthspanCopy.methodInfoTooltip));
      await t.pumpAndSettle();
      await t.drag(find.byType(ListView).last, const Offset(0, -6000));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.tapAt(const Offset(160, 70));
      await t.pumpAndSettle();
      final lean = find.text(HealthspanCopy.pillarTitle(Pillar.leanMass));
      await _reveal(t, lean);
      await t.tap(lean);
      await t.pumpAndSettle();
      expect(find.text(HealthspanCopy.leanMassNeedsHeightHint), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });

  group('hero', () {
    Future<void> show(
      WidgetTester t,
      Healthspan? data, {
      bool failed = false,
      bool vitalsOnly = false,
      VoidCallback? open,
      VoidCallback? retry,
    }) {
      _view(t, 402);
      return t.pumpWidget(
        _hero(
          HealthspanHeroCard(
            data: data,
            failed: failed,
            vitalsOnly: vitalsOnly,
            onOpenDetail: open,
            onRetry: retry,
          ),
        ),
      );
    }

    testWidgets('older, younger and equal ages', (t) async {
      for (final (offset, age, words) in [
        (2.3, '42.3', '2.3 years older'),
        (-3.1, '36.9', '3.1 years younger'),
        (.04, '40.0', HealthspanCopy.matchesYourAge),
      ]) {
        await show(t, _span(offset: offset));
        expect(find.text(age), findsOneWidget);
        expect(find.text(HealthspanCopy.rymeAgeLabel), findsOneWidget);
        expect(find.text(words), findsOneWidget);
      }
    });

    testWidgets('an absent age is a dash with its reason', (t) async {
      await show(t, _blank());
      // One dash for the age and one for the pace.
      expect(find.text(HealthspanCopy.absentValue), findsNWidgets(2));
      expect(find.text(HealthspanCopy.notEnoughDataYet), findsOneWidget);
      expect(find.text(_blank().ageReason!), findsOneWidget);
      expect(find.text(_blank().paceReason!), findsOneWidget);
      expect(find.text('40.0'), findsNothing);
    });

    testWidgets('pace limits, center and clipped values', (t) async {
      for (final (pace, clamped, text) in [
        (-1.0, false, '-1.0×'),
        (-1.0, true, '≤-1.0×'),
        (1.0, false, '1.0×'),
        (3.0, false, '3.0×'),
        (3.0, true, '≥3.0×'),
      ]) {
        await show(t, _span(pace: pace, clamped: clamped));
        final value = find.text(text);
        expect(value, findsOneWidget);
        for (final tick in [
          HealthspanCopy.paceMinTick,
          HealthspanCopy.paceCenterTick,
          HealthspanCopy.paceMaxTick,
          HealthspanCopy.paceSlow,
          HealthspanCopy.paceFast,
        ]) {
          expect(find.text(tick), findsOneWidget);
        }
        // Above the needle, on the card, and never on top of Slow or Fast.
        final box = t.getRect(value);
        final at = healthspanPacePosition(pace)!;
        expect(box.left, greaterThanOrEqualTo(32));
        expect(box.right, lessThanOrEqualTo(370));
        if (at == .5) expect(box.center.dx, closeTo(201, 1));
        if (at == 0) expect(box.left, closeTo(32, 1));
        if (at == 1) expect(box.right, closeTo(370, 1));
        for (final word in [HealthspanCopy.paceSlow, HealthspanCopy.paceFast]) {
          expect(t.getRect(find.text(word)).overlaps(box), isFalse);
        }
      }
    });

    testWidgets('the week badge needs a comparable, different pace', (t) async {
      for (final (previous, text) in [
        (1.7, HealthspanCopy.paceSlowerVsLastWeek),
        (1.1, HealthspanCopy.paceFasterVsLastWeek),
        (1.4, null),
        (null, null),
      ]) {
        await show(t, _span(previous: previous));
        expect(
          find.textContaining('vs. last week'),
          text == null ? findsNothing : findsOneWidget,
        );
        if (text != null) expect(find.text(text), findsOneWidget);
      }
    });

    testWidgets('button and orb open the detail', (t) async {
      var opened = 0;
      await show(t, _span(), open: () => opened++);
      await t.tap(find.text(HealthspanCopy.goToHealthspan));
      await t.tap(find.text(HealthspanCopy.rymeAgeLabel));
      expect(opened, 2);
    });

    testWidgets('loading claims nothing about the data', (t) async {
      await show(t, null);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text(HealthspanCopy.absentValue), findsNothing);
      expect(find.text(HealthspanCopy.notEnoughDataYet), findsNothing);
    });

    testWidgets('failure retries, vitals only hides both figures', (t) async {
      var retried = 0;
      await show(t, _span(), failed: true, retry: () => retried++);
      expect(find.text(HealthspanCopy.loadErrorTitle), findsOneWidget);
      expect(find.text('42.3'), findsNothing);
      await t.tap(find.text(HealthspanCopy.retryAction));
      expect(retried, 1);

      await show(t, _span(), vitalsOnly: true);
      expect(find.text(HealthspanCopy.vitalsOnlyTitle), findsOneWidget);
      expect(find.text('42.3'), findsNothing);
      expect(find.text('1.4×'), findsNothing);
      expect(find.text(HealthspanCopy.goToHealthspan), findsOneWidget);
    });

    testWidgets('the orb reads as one sentence', (t) async {
      final semantics = t.ensureSemantics();
      await show(t, _span());
      expect(
        find.bySemanticsLabel('RYME AGE 42.3, 2.3 years older'),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('PACE OF AGING 1.4×'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('the orb drifts, and stands still for reduced motion', (
      t,
    ) async {
      _view(t, 402);
      final card = HealthspanHeroCard(data: _span());
      await t.pumpWidget(_hero(card, still: false));
      await t.pump(const Duration(seconds: 1));
      expect(t.hasRunningAnimations, isTrue);
      // Turning the setting on stops an orb that is already moving.
      await t.pumpWidget(_hero(card));
      await t.pumpAndSettle();
      expect(t.hasRunningAnimations, isFalse);
      await t.pumpWidget(_hero(card, still: false));
      await t.pump();
      expect(t.hasRunningAnimations, isTrue);
    });
  });

  group('detail', () {
    testWidgets('header, groups and all nine pillars', (t) async {
      await _tall(t, HealthspanDetailScreen(data: _span()));
      expect(find.text('HEALTHSPAN'), findsOneWidget);
      expect(find.text('ESTIMATE · 7 OF 9 PILLARS'), findsOneWidget);
      for (final g in PillarGroup.values) {
        expect(find.text(HealthspanCopy.groupTitle(g)), findsOneWidget);
      }
      expect(
        find.text(HealthspanCopy.groupLegend, findRichText: true),
        findsNWidgets(3),
      );
      for (final p in Pillar.values) {
        expect(
          _in(p, find.text(HealthspanCopy.pillarTitle(p))),
          findsOneWidget,
        );
        expect(
          _in(
            p,
            find.text(
              HealthspanCopy.formatPillarValue(p, _values[p]!.$1),
              findRichText: true,
            ),
          ),
          findsOneWidget,
          reason: p.name,
        );
        final impact = switch (p) {
          Pillar.sleepConsistency || Pillar.leanMass => '--',
          _ => HealthspanCopy.formatImpactYears(
            _row(p, value: _values[p]!.$1, years: _years[p]),
          ).split(' ').first,
        };
        expect(_in(p, find.text(impact)), findsOneWidget, reason: p.name);
      }
    });

    testWidgets('impact is green when it lowers the age, amber when it adds', (
      t,
    ) async {
      await _tall(t, HealthspanDetailScreen(data: _span()));
      Color? ink(Pillar p, String text) =>
          t.widget<Text>(_in(p, find.text(text))).style!.color;
      expect(ink(Pillar.strength, '-0.6'), const Color(0xff12d674));
      expect(ink(Pillar.restingHr, '+1.1'), const Color(0xfff5a623));
      expect(_in(Pillar.vo2max, find.text('year')), findsOneWidget);
    });

    test('sleep and strength bars turn at their signed impact minima', () {
      List<Color> stops(Pillar p) =>
          pillarBarColors(pillar: p, lowerIsBetter: false, grey: false);
      final sleep = stops(Pillar.sleepHours);
      expect(sleep[6], const Color(0xff9aa4ab)); // 7 h is the reference.
      for (final i in [0, 5, 7, 9]) {
        expect(sleep[i].withValues(alpha: 1), const Color(0xfff5a623));
      }
      final strength = stops(Pillar.strength);
      expect(strength.first, const Color(0xff9aa4ab));
      expect(strength[3], const Color(0xff12d674)); // 40 min/week
      expect(strength[2].a, lessThan(strength[3].a));
      expect(strength.last.a, lessThan(strength[4].a));
    });

    test('the bar runs amber to emerald, and RHR runs the other way', () {
      const gain = Color(0xff12d674), cost = Color(0xfff5a623);
      final up = pillarBarColors(lowerIsBetter: false, grey: false);
      final down = pillarBarColors(lowerIsBetter: true, grey: false);
      expect(up, hasLength(10));
      expect((up.first, up.last), (cost, gain));
      expect((down.first, down.last), (gain, cost));
      expect(
        pillarBarColors(
          lowerIsBetter: false,
          grey: true,
        ).toSet().intersection({gain, cost}),
        isEmpty,
      );
      expect(
        HealthspanCopy.pillarScale(Pillar.restingHr).lowerIsBetter,
        isTrue,
      );
    });

    testWidgets('WHOOP resting heart rate shows only imported days scored', (t) async {
      await _tall(t, HealthspanDetailScreen(data: _span(baseline: {
        Pillar.restingHr: _row(Pillar.restingHr, value: 58, years: .2,
            validDays: 25, importedDays: 25, importedScale: true),
      })));
      await _toggle(t, Pillar.restingHr);
      expect(_in(Pillar.restingHr, find.text('0 native days · 25 imported days included')),
          findsOneWidget);
    });

    testWidgets('a row opens to its status, sources and trend link', (t) async {
      final trends = <Pillar>[];
      await _tall(
        t,
        HealthspanDetailScreen(
          data: _span(
            baseline: {
              Pillar.sleepHours: _row(
                Pillar.sleepHours,
                value: 6.4,
                years: .2,
                validDays: 110,
                importedDays: 14,
              ),
              Pillar.steps: _row(
                Pillar.steps,
                value: 6120,
                years: .9,
                validDays: 96,
                importedDays: 14,
              ),
            },
          ),
          onViewTrend: trends.add,
        ),
      );
      // The first row starts open and is display only.
      expect(
        _in(
          Pillar.sleepConsistency,
          find.text(HealthspanCopy.trackedNotScoredBadge),
        ),
        findsOneWidget,
      );
      expect(
        _in(Pillar.sleepHours, find.text('Adding to your estimated age')),
        findsNothing,
      );
      await t.tap(find.text(HealthspanCopy.pillarTitle(Pillar.sleepHours)));
      await t.pumpAndSettle();
      await _toggle(t, Pillar.steps);
      expect(
        _in(Pillar.sleepHours, find.text('Adding to your estimated age')),
        findsOneWidget,
      );
      // 110 valid days include the 14 imported nights for sleep only.
      expect(
        find.text('96 native days · 14 imported days included'),
        findsOneWidget,
      );
      expect(
        find.text('96 native days · 14 imported days not scored'),
        findsOneWidget,
      );
      await t.tap(_in(Pillar.steps, find.text(HealthspanCopy.viewTrendAction)));
      expect(trends, [Pillar.steps]);
      await _toggle(t, Pillar.steps);
      expect(
        _in(Pillar.steps, find.text('Adding to your estimated age')),
        findsNothing,
      );
    });

    testWidgets('a row also opens with motion on', (t) async {
      t.view
        ..physicalSize = const Size(402, 3600)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        _app(HealthspanDetailScreen(data: _span()), still: false),
      );
      final closed = t.getSize(_pillar(Pillar.steps)).height;
      await t.tap(_in(Pillar.steps, find.byType(IconButton)));
      await t.pump();
      await t.pump(const Duration(milliseconds: 90));
      final halfway = t.getSize(_pillar(Pillar.steps)).height;
      await t.pump(const Duration(milliseconds: 200));
      expect(halfway, greaterThan(closed));
      expect(t.getSize(_pillar(Pillar.steps)).height, greaterThan(halfway));
    });

    testWidgets('a pillar without data says why in both windows', (t) async {
      await _tall(t, HealthspanDetailScreen(data: _blank()));
      await _toggle(t, Pillar.restingHr);
      Finder row(String text) => _in(Pillar.restingHr, find.text(text));
      expect(row('--'), findsOneWidget);
      expect(row(HealthspanCopy.notScoredYet), findsOneWidget);
      expect(row('Need 21 nights (have 0)'), findsOneWidget);
      expect(row('30 Day avg. Need 10 nights (have 0)'), findsOneWidget);
      expect(row('0 native days'), findsOneWidget);
      expect(find.text(HealthspanCopy.viewTrendAction), findsNothing);
    });

    for (final width in _widths.keys) {
      testWidgets('scrolling pins the three-part summary at $width', (t) async {
        _view(t, width);
        await t.pumpWidget(
          _app(HealthspanDetailScreen(data: _span(offset: -3.1))),
        );
        await t.pumpAndSettle();
        expect(find.text('3.1 years younger'), findsOneWidget);
        expect(find.text('YEARS YOUNGER'), findsNothing);
        final full = t.getSize(find.text('36.9')).height;

        await t.drag(find.byType(CustomScrollView), const Offset(0, -900));
        await t.pumpAndSettle();
        expect(t.getRect(find.text('36.9')).center.dx, closeTo(width / 2, 1));
        expect(t.getSize(find.text('36.9')).height, lessThan(full));
        expect(find.text('3.1 years younger'), findsNothing);
        expect(find.text('3.1'), findsOneWidget);
        expect(find.text('YEARS YOUNGER'), findsOneWidget);
        final left = t.getRect(find.text('YEARS YOUNGER'));
        final orb = t.getRect(find.text(HealthspanCopy.rymeAgeLabel));
        final right = t.getRect(
          find.text(HealthspanCopy.paceOfAgingTitle).last,
        );
        expect(left.right, lessThan(orb.left));
        expect(orb.right, lessThan(right.left));
        expect(find.byTooltip('Back').hitTestable(), findsOneWidget);
        expect(t.takeException(), isNull);

        await t.drag(find.byType(CustomScrollView), const Offset(0, 1200));
        await t.pumpAndSettle();
        expect(find.text('YEARS YOUNGER'), findsNothing);
      });
    }

    testWidgets('the summary stays honest when equal or absent', (t) async {
      for (final (data, words) in [
        (_span(offset: 0), 'MATCHES AGE'),
        (_blank(), HealthspanCopy.absentValue),
      ]) {
        _view(t, 402);
        await t.pumpWidget(
          _app(HealthspanDetailScreen(key: UniqueKey(), data: data)),
        );
        await t.pumpAndSettle();
        await t.drag(find.byType(CustomScrollView), const Offset(0, -900));
        await t.pumpAndSettle();
        expect(find.text(words), findsWidgets);
        expect(find.textContaining('YEARS'), findsNothing);
      }
    });

    testWidgets('week switcher', (t) async {
      _view(t, 402);
      var back = 0;
      await t.pumpWidget(
        _app(
          HealthspanDetailScreen(
            data: _span(),
            through: '2026-03-10',
            onPreviousWindow: () => back++,
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('MAR 4 - MAR 10'), findsOneWidget);
      await t.tap(find.byTooltip(HealthspanCopy.previousWindowTooltip));
      expect(back, 1);
      final next = find.ancestor(
        of: find.byTooltip(HealthspanCopy.nextWindowTooltip),
        matching: find.byType(IconButton),
      );
      expect(t.widget<IconButton>(next).onPressed, isNull);
    });

    testWidgets('method sheet lists every source and its status', (t) async {
      _view(t, 402);
      await t.pumpWidget(_app(HealthspanDetailScreen(data: _span())));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip(HealthspanCopy.methodInfoTooltip));
      await t.pumpAndSettle();
      expect(find.text(HealthspanCopy.methodSheetTitle), findsOneWidget);
      expect(find.text(HealthspanCopy.methodSheetIntro), findsOneWidget);
      expect(find.text(HealthspanCopy.methodSheetCaps), findsOneWidget);
      final list = find.descendant(
        of: find.byType(ListView).last,
        matching: find.byType(Scrollable),
      );
      for (final p in [
        ...kSleepPillars,
        ...kStrainPillars,
        ...kFitnessPillars,
      ]) {
        final entry = HealthspanCopy.methodSourceEntry(p);
        await t.scrollUntilVisible(
          find.text(entry.details),
          200,
          scrollable: list,
        );
        expect(find.text(entry.citation), findsWidgets);
        expect(
          entry.status,
          kHealthspanAnchors[p]!.verified
              ? HealthspanCopy.methodSheetVerifiedLabel
              : HealthspanCopy.methodSheetUnverifiedLabel,
        );
        expect(find.text(entry.status), findsWidgets);
      }
    });

    testWidgets('vitals only keeps readings and drops every judgement', (
      t,
    ) async {
      await _tall(t, HealthspanDetailScreen(data: _span(), vitalsOnly: true));
      await _toggle(t, Pillar.restingHr);
      expect(find.text(HealthspanCopy.vitalsOnlyTitle), findsOneWidget);
      expect(find.text('66 bpm', findRichText: true), findsOneWidget);
      expect(find.text('42.3'), findsNothing);
      expect(find.text(HealthspanCopy.paceOfAgingTitle), findsNothing);
      expect(find.textContaining('ESTIMATE'), findsNothing);
      expect(find.text('years'), findsNothing);
      expect(find.text('+1.1'), findsNothing);
      expect(find.text('Adding to your estimated age'), findsNothing);
    });

    testWidgets('loading shows the page without claiming a result', (t) async {
      // The spinner keeps ticking, so this cannot wait for it to settle.
      t.view
        ..physicalSize = const Size(402, 3600)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(_app(const HealthspanDetailScreen(data: null)));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        find.text(HealthspanCopy.pillarTitle(Pillar.steps)),
        findsOneWidget,
      );
      expect(find.text(HealthspanCopy.absentValue), findsNothing);
      expect(find.text('--'), findsNothing);
      expect(find.textContaining('OF 9 PILLARS'), findsNothing);
    });

    testWidgets('failure retries by button and by pulling down', (t) async {
      _view(t, 402);
      var calls = 0;
      await t.pumpWidget(
        _app(
          HealthspanDetailScreen(
            data: null,
            failed: true,
            onRefresh: () async => calls++,
          ),
        ),
      );
      expect(find.text(HealthspanCopy.loadErrorTitle), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await t.tap(find.text(HealthspanCopy.retryAction));
      expect(calls, 1);
      await t.fling(
        find.text(HealthspanCopy.loadErrorTitle),
        const Offset(0, 400),
        1000,
      );
      await t.pumpAndSettle();
      expect(calls, 2);
    });
  });

  group('lean mass', () {
    Future<List<(double?, String)>> open(
      WidgetTester t, {
      ({double kg, String day})? saved,
      List<bool> results = const [true],
    }) async {
      final calls = <(double?, String)>[];
      await _tall(
        t,
        HealthspanDetailScreen(
          data: _span(
            baseline: saved == null
                ? {
                    Pillar.leanMass: _row(
                      Pillar.leanMass,
                      value: null,
                      validDays: 0,
                    ),
                  }
                : const {},
          ),
          leanMass: saved,
          onSaveLeanMass: ({required kg, required measuredDay}) async {
            calls.add((kg, measuredDay));
            return results[calls.length - 1];
          },
        ),
      );
      if (saved == null) {
        expect(
          find.text(HealthspanCopy.optionalTapToEnter, findRichText: true),
          findsOneWidget,
        );
      }
      await t.tap(find.text(HealthspanCopy.pillarTitle(Pillar.leanMass)));
      await t.pumpAndSettle();
      expect(find.text(HealthspanCopy.leanMassSheetTitle), findsOneWidget);
      return calls;
    }

    Future<void> tap(WidgetTester t, String label) async {
      await t.tap(find.text(label));
      await t.pumpAndSettle();
    }

    testWidgets('saves a dated weight and closes', (t) async {
      final calls = await open(t);
      await t.enterText(find.byType(TextField), '58,4');
      await tap(t, HealthspanCopy.leanMassSaveAction);
      expect(calls, [(58.4, todayLabel())]);
      expect(find.text(HealthspanCopy.leanMassSheetTitle), findsNothing);
    });

    testWidgets('refuses weights that are not positive or plausible', (
      t,
    ) async {
      final calls = await open(t);
      for (final bad in ['', 'abc', '0', '-4', '301']) {
        await t.enterText(find.byType(TextField), bad);
        await tap(t, HealthspanCopy.leanMassSaveAction);
        expect(
          find.text(HealthspanCopy.leanMassInvalidKgError),
          findsOneWidget,
        );
      }
      expect(calls, isEmpty);
    });

    testWidgets('refuses a future date, and the picker ends today', (t) async {
      final tomorrow = dayLabelBefore(todayLabel(), -1)!;
      final calls = await open(t, saved: (kg: 58.4, day: tomorrow));
      expect(find.text(HealthspanCopy.leanMassFutureDateError), findsOneWidget);
      await tap(t, HealthspanCopy.leanMassSaveAction);
      expect(calls, isEmpty);

      await tap(t, HealthspanCopy.leanMassDateLabel);
      final picker = t.widget<DatePickerDialog>(find.byType(DatePickerDialog));
      expect(dayLabelOf(picker.lastDate), todayLabel());
      await tap(t, 'OK');
      expect(find.text(HealthspanCopy.leanMassFutureDateError), findsNothing);
      await tap(t, HealthspanCopy.leanMassSaveAction);
      expect(calls, [(58.4, todayLabel())]);
    });

    testWidgets('a failed save keeps the entry and offers a retry', (t) async {
      final calls = await open(t, results: [false, true]);
      await t.enterText(find.byType(TextField), '61');
      await tap(t, HealthspanCopy.leanMassSaveAction);
      expect(find.text('61'), findsOneWidget);
      await tap(t, HealthspanCopy.retryAction);
      expect(calls.map((c) => c.$1), [61, 61]);
      expect(find.text(HealthspanCopy.leanMassSheetTitle), findsNothing);
    });

    testWidgets('clears a saved entry', (t) async {
      final calls = await open(t, saved: (kg: 58.4, day: '2026-02-01'));
      await tap(t, HealthspanCopy.leanMassClearAction);
      expect(calls, [(null, '2026-02-01')]);
    });

    testWidgets('the open row shows the entry, not a count of days', (t) async {
      await _tall(
        t,
        HealthspanDetailScreen(
          data: _span(),
          leanMass: (kg: 58.4, day: '2026-02-01'),
        ),
      );
      // Read-only without a save callback, so the row itself expands.
      await t.tap(find.text(HealthspanCopy.pillarTitle(Pillar.leanMass)));
      await t.pumpAndSettle();
      expect(find.text('Lean mass (kg): 58.4'), findsOneWidget);
      expect(find.text('Date measured: Feb 1, 2026'), findsOneWidget);
      expect(
        _in(Pillar.leanMass, find.textContaining('native day')),
        findsNothing,
      );
    });
  });
}
