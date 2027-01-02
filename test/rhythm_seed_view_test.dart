// Widget tests for the provisional Recovery badge and explainer (Slice U1).
//
// Synthetic fixtures only: no captured personal values, no storage. Every
// layout check runs at 320 / 390 / 402 (402×874 capture geometry) / 430
// logical px, at normal and large text scale, and fails on any overflow.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/rhythm/seed.dart';
import 'package:openstrap_edge/rhythm/seed_copy.dart';
import 'package:openstrap_edge/rhythm/seed_view.dart';

const _surfaces = <Size>[
  Size(320, 568),
  Size(390, 844),
  Size(402, 874),
  Size(430, 932),
];
const _scales = <double>[1.0, 2.0];

SeedInput _input(
  String label, {
  double? offset,
  String source = 'paired',
  int seedNights = 7,
  int nativeNights = 7,
  String? refusal,
}) => (
  label: label,
  offset: offset,
  offsetSource: source,
  seedNights: seedNights,
  nativeNights: nativeNights,
  refusal: refusal,
);

SeedRecovery _seed({
  List<SeedInput>? inputs,
  double score = 62,
  int nativeNights = 7,
  List<({String label, double contribution})>? drivers,
}) => (
  day: '2026-12-31',
  score: score,
  nativeNights: nativeNights,
  inputs:
      inputs ??
      [
        _input('HRV', offset: 0.1, source: 'paired'),
        _input('RHR', offset: -2.34, source: 'level'),
        _input('RR', offset: 0.0, source: 'none'),
      ],
  drivers:
      drivers ??
      const [
        (label: 'HRV', contribution: 0.8),
        (label: 'RHR', contribution: -0.4),
      ],
);

final _mixed = _seed(
  inputs: [
    _input(
      'HRV',
      offset: 0.1,
      source: 'paired',
      seedNights: 9,
      nativeNights: 5,
    ),
    _input('RHR', offset: -2.34, source: 'level', seedNights: 7),
    _input('RR', refusal: 'large_gap', source: 'none', seedNights: 0),
  ],
);

Future<void> _surface(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

Widget _app(Widget home, {double scale = 1.0}) => MaterialApp(
  theme: ThemeData.dark(),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: home,
);

Widget _sheetHost(
  SeedRecovery? seed, {
  String? absentReason,
  bool enabled = true,
  SeedToggle? onToggle,
  ValueChanged<bool>? onEnabledChanged,
}) => Scaffold(
  body: SeedExplainerSheet(
    seed: seed,
    absentReason: absentReason,
    enabled: enabled,
    onToggle: onToggle ?? (_) async => true,
    onEnabledChanged: onEnabledChanged,
  ),
);

void main() {
  group('SeedRecoveryBadge', () {
    testWidgets('shows the locked badge wording and opens the explainer', (
      tester,
    ) async {
      await _surface(tester, const Size(402, 874));
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Center(
              child: SeedRecoveryBadge(
                seed: _seed(nativeNights: 3),
                enabled: true,
                onToggle: (_) async => true,
              ),
            ),
          ),
        ),
      );
      expect(find.text(seedBadgeText(3)), findsOneWidget);
      expect(
        find.text('Calibrating · seeded from WHOOP · 3/14 native nights'),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel(seedBadgeText(3)), findsOneWidget);

      await tester.tap(find.byType(SeedRecoveryBadge));
      await tester.pumpAndSettle();
      expect(find.byType(SeedExplainerSheet), findsOneWidget);
      expect(find.text(kSeedExplainerTitle), findsOneWidget);
      expect(find.text(kSeedEstimateDisclosure), findsOneWidget);

      await tester.ensureVisible(find.text(kSeedDoneAction));
      await tester.tap(find.text(kSeedDoneAction));
      await tester.pumpAndSettle();
      expect(find.byType(SeedExplainerSheet), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('caps the native-night count at 14 and honours onTap', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Center(
              child: SeedRecoveryBadge(
                seed: _seed(nativeNights: 20),
                onTap: () => taps++,
              ),
            ),
          ),
        ),
      );
      expect(find.text(seedBadgeText(14)), findsOneWidget);
      await tester.tap(find.byType(SeedRecoveryBadge));
      await tester.pumpAndSettle();
      expect(taps, 1);
      expect(find.byType(SeedExplainerSheet), findsNothing);
    });
  });

  group('SeedExplainerSheet breakdown', () {
    testWidgets('paired / level / none inputs show source, value and why', (
      tester,
    ) async {
      final seed = _seed();
      await _surface(tester, const Size(402, 874));
      await tester.pumpWidget(_app(_sheetHost(seed)));

      expect(find.text('62%'), findsOneWidget);
      expect(find.text(kSeedDialNote.toUpperCase()), findsOneWidget);
      expect(find.text(seedBadgeText(7)), findsOneWidget);
      expect(find.text(kSeedInputsHeading.toUpperCase()), findsOneWidget);
      expect(find.text(seedUsedInputsSummary(seed)), findsOneWidget);

      for (final input in seed.inputs) {
        expect(
          find.text(seedInputDisplayName(input.label).toUpperCase()),
          findsOneWidget,
        );
        expect(
          find.text(seedOffsetSourceLabel(input.offsetSource)),
          findsOneWidget,
        );
        expect(find.text(seedOffsetValueText(input)), findsOneWidget);
        expect(
          find.text(seedOffsetSourceExplanation(input.offsetSource)),
          findsOneWidget,
        );
      }
      // Paired HRV offset 0.1 in log space → +11 %.
      expect(find.text('+11%'), findsOneWidget);
      expect(find.text('-2.3 bpm'), findsOneWidget);
      expect(find.text('0.0 rpm'), findsOneWidget);
      // Equal 7/7 split on every input: one line each, no mixed-count note.
      expect(find.text('7 own · 7 WHOOP'), findsNWidgets(3));
      expect(find.text(kSeedMixedCountsNote), findsNothing);
      // Level alignment is in use, so its caveat is disclosed.
      expect(find.text(kSeedLevelCaveat), findsOneWidget);
      expect(find.text(kSeedTakeoverNote), findsOneWidget);
      expect(find.text(kSeedNativeScopeNote), findsOneWidget);
      expect(find.text(kSeedVendorNote), findsOneWidget);
      expect(find.text(kSeedDriversHeading.toUpperCase()), findsOneWidget);
      expect(find.text(seedInputShortName('HRV')), findsWidgets);
      expect(find.text(seedInputShortName('RHR')), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a refused input shows its reason and no offset', (
      tester,
    ) async {
      await _surface(tester, const Size(402, 874));
      await tester.pumpWidget(_app(_sheetHost(_mixed)));

      expect(find.text(seedRefusalText('large_gap')), findsOneWidget);
      expect(find.text('7 own · 0 WHOOP'), findsOneWidget);
      expect(find.text('5 own · 9 WHOOP'), findsOneWidget);
      expect(find.text('7 own · 7 WHOOP'), findsOneWidget);
      // The refused RR input renders no source label, value or explanation.
      expect(find.text(seedOffsetSourceLabel('none')), findsNothing);
      expect(find.text(seedOffsetSourceExplanation('none')), findsNothing);
      expect(find.text(kSeedMixedCountsNote), findsOneWidget);
      expect(find.text('Used tonight: HRV, Resting HR'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no level caveat when no used input is level-aligned', (
      tester,
    ) async {
      final seed = _seed(
        inputs: [
          _input('HRV', offset: -0.05, source: 'paired'),
          _input('RHR', offset: 1.0, source: 'paired'),
          _input('RR', source: 'level', refusal: 'low_dispersion'),
        ],
        drivers: const [],
      );
      await tester.pumpWidget(_app(_sheetHost(seed)));
      expect(find.text(kSeedLevelCaveat), findsNothing);
      expect(find.text(kSeedDriversHeading.toUpperCase()), findsNothing);
      expect(find.text('-5%'), findsOneWidget);
      expect(find.text('+1.0 bpm'), findsOneWidget);
      expect(find.text(seedRefusalText('low_dispersion')), findsOneWidget);
    });

    testWidgets('a non-finite score renders an em dash, never a number', (
      tester,
    ) async {
      await tester.pumpWidget(_app(_sheetHost(_seed(score: double.nan))));
      expect(find.text('—'), findsOneWidget);
      expect(find.textContaining('NaN'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('absent seed explains why and still offers the switch', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(_sheetHost(null, absentReason: kSeedAbsentInsufficientHistory)),
      );
      expect(find.text(kSeedAbsentInsufficientHistory), findsOneWidget);
      expect(find.text(kSeedInputsHeading.toUpperCase()), findsNothing);
      expect(find.byType(Switch), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
    });
  });

  group('SeedExplainerSheet toggle', () {
    testWidgets('switching off waits for the save, then hides the estimate', (
      tester,
    ) async {
      final gate = Completer<bool>();
      final calls = <bool>[];
      final changed = <bool>[];
      await tester.pumpWidget(
        _app(
          _sheetHost(
            _seed(),
            onToggle: (v) {
              calls.add(v);
              return gate.future;
            },
            onEnabledChanged: changed.add,
          ),
        ),
      );
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);

      await tester.ensureVisible(find.byType(Switch));
      await tester.tap(find.byType(Switch));
      await tester.pump();
      expect(calls, [false]);
      // Not optimistic: still on, and locked while the write is pending.
      final pending = tester.widget<Switch>(find.byType(Switch));
      expect(pending.value, isTrue);
      expect(pending.onChanged, isNull);
      expect(find.text('62%'), findsOneWidget);

      gate.complete(true);
      await tester.pump();
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      expect(changed, [false]);
      expect(find.text(kSeedAbsentDisabled), findsOneWidget);
      expect(find.text('62%'), findsNothing);
      expect(find.text(seedBadgeText(7)), findsNothing);
      expect(find.text(kSeedInputsHeading.toUpperCase()), findsNothing);

      // And back on restores the breakdown.
      await tester.ensureVisible(find.byType(Switch));
      await tester.tap(find.byType(Switch));
      await tester.pump();
      expect(calls, [false, true]);
      expect(find.text('62%'), findsOneWidget);
      expect(changed, [false, true]);
    });

    testWidgets('a refused or throwing save keeps the state and says so', (
      tester,
    ) async {
      var fail = 0;
      await tester.pumpWidget(
        _app(
          _sheetHost(
            _seed(),
            onToggle: (v) async {
              fail++;
              if (fail == 2) throw StateError('prefs unavailable');
              return false;
            },
          ),
        ),
      );
      for (var i = 0; i < 2; i++) {
        await tester.ensureVisible(find.byType(Switch));
        await tester.tap(find.byType(Switch));
        await tester.pump();
        expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
        expect(find.text(kSeedToggleSaveFailed), findsOneWidget);
        expect(find.text('62%'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('a save finishing after the sheet closed is ignored safely', (
      tester,
    ) async {
      final gate = Completer<bool>();
      final changed = <bool>[];
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showSeedExplainer(
                    context,
                    seed: _seed(),
                    enabled: true,
                    onToggle: (_) => gate.future,
                    onEnabledChanged: changed.add,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(Switch));
      await tester.tap(find.byType(Switch));
      await tester.pump();
      await tester.ensureVisible(find.text(kSeedDoneAction));
      await tester.tap(find.text(kSeedDoneAction));
      await tester.pumpAndSettle();
      expect(find.byType(SeedExplainerSheet), findsNothing);

      gate.complete(true);
      await tester.pump();
      expect(changed, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });

  group('layout', () {
    for (final size in _surfaces) {
      for (final scale in _scales) {
        final tag = '${size.width.toInt()}×${size.height.toInt()} @${scale}x';

        testWidgets('badge fits at $tag', (tester) async {
          await _surface(tester, size);
          await tester.pumpWidget(
            _app(
              Scaffold(
                body: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Center(
                    child: SeedRecoveryBadge(
                      seed: _seed(nativeNights: 13),
                      onTap: () {},
                    ),
                  ),
                ),
              ),
              scale: scale,
            ),
          );
          expect(find.text(seedBadgeText(13)), findsOneWidget);
          expect(
            tester.getSize(find.byType(SeedRecoveryBadge)).width,
            lessThanOrEqualTo(size.width - 32),
          );
          expect(tester.takeException(), isNull);
        });

        for (final (name, seed, reason) in [
          ('paired/level/none', _seed(), null),
          ('refused + mixed', _mixed, null),
          ('absent', null, kSeedAbsentStorageError),
        ]) {
          testWidgets('explainer ($name) fits at $tag', (tester) async {
            await _surface(tester, size);
            await tester.pumpWidget(
              _app(
                Builder(
                  builder: (context) => Scaffold(
                    body: Center(
                      child: TextButton(
                        onPressed: () => showSeedExplainer(
                          context,
                          seed: seed,
                          absentReason: reason,
                          enabled: true,
                          onToggle: (_) async => true,
                        ),
                        child: const Text('open'),
                      ),
                    ),
                  ),
                ),
                scale: scale,
              ),
            );
            await tester.tap(find.text('open'));
            await tester.pumpAndSettle();
            expect(find.byType(SeedExplainerSheet), findsOneWidget);
            // Scroll the whole sheet so every row lays out on screen once.
            await tester.ensureVisible(find.text(kSeedDoneAction));
            await tester.pumpAndSettle();
            expect(find.text(kSeedToggleTitle), findsOneWidget);
            expect(tester.takeException(), isNull);
          });
        }
      }
    }
  });
}
