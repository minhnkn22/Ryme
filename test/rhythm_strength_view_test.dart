// Muscular load card on the strength summary and the Strain composition panel
// (Slice U5): every state, at four phone widths and at large text. Synthetic
// sets only.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/rhythm/muscular_copy.dart';
import 'package:openstrap_edge/rhythm/muscular_load.dart';
import 'package:openstrap_edge/rhythm/strength_view.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/ui2/activity/catalogue.dart';
import 'package:openstrap_edge/ui2/activity/summary.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _at = DateTime(2026, 6, 15, 18);

// iPhone SE, 15, 16 Pro (the WHOOP captures) and Pro Max.
const _sizes = [Size(320, 568), Size(390, 844), Size(402, 874), Size(430, 932)];
const _scales = [1.0, 2.0, 3.1];

LoggedSet _set(String key, {int reps = 8, double? kg = 60, int? rpe = 8}) =>
    LoggedSet(key, reps, loadKg: kg, rpe: rpe, at: _at);

final _log = StrengthLog([
  _set('bench_press'),
  _set('bench_press'),
  _set('back_squat', kg: 100),
  _set('back_squat', kg: 100),
]);

const MuscularLoad _scored = (
  points: 54.2,
  scoredSets: 4,
  totalSets: 4,
  strainAlone: 6.34,
  byExercise: {'bench_press': 20.1, 'back_squat': 34.1},
);
const MuscularLoad _partial = (
  points: 34.1,
  scoredSets: 2,
  totalSets: 4,
  strainAlone: 4.9,
  byExercise: {'back_squat': 34.1},
);
const MuscularLoad _tooFew = (
  points: null,
  scoredSets: 1,
  totalSets: 4,
  strainAlone: null,
  byExercise: {},
);

Widget _host(Widget child, {double scale = 1}) => MaterialApp(
  theme: buildTheme(Brightness.dark),
  home: MediaQuery.withClampedTextScaling(
    minScaleFactor: scale,
    maxScaleFactor: scale,
    child: Scaffold(
      body: ListView(padding: const EdgeInsets.all(16), children: [child]),
    ),
  ),
);

void _view(WidgetTester tester, Size size) {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

/// A reader the test answers by hand, one completer per call.
class _Reads {
  final calls = <(String, StrengthLog?, Completer<MuscularLoad>)>[];
  Future<MuscularLoad> call(String id, {StrengthLog? currentLog}) {
    final c = Completer<MuscularLoad>();
    calls.add((id, currentLog, c));
    return c.future;
  }
}

void main() {
  group('fits every phone width and text size', () {
    final longName = StrengthLog([
      ..._log.sets,
      _set('a_custom_exercise_' * 4),
    ]);
    final cases = <String, Widget Function()>{
      'loading': () => StrengthMuscularCard(log: longName, read: _Reads().call),
      'scored': () => StrengthMuscularCard(log: longName, load: _scored),
      'partial': () => StrengthMuscularCard(log: _log, load: _partial),
      'too few': () => StrengthMuscularCard(log: _log, load: _tooFew),
      'no sets': () => const StrengthMuscularCard(log: StrengthLog.empty),
      'error': () => StrengthMuscularCard(
        log: _log,
        read: (_, {currentLog}) async => throw StateError('disk'),
      ),
      'blended': () => const StrainCompositionPanel(
        cardioStrain: 10.2,
        muscularPoints: 1054,
        partialCoverage: true,
      ),
      'absent': () => const StrainCompositionPanel(
        cardioStrain: null,
        muscularPoints: null,
      ),
      'stat only': () => const StrainCompositionPanel(
        cardioStrain: 10.2,
        muscularPoints: 54,
        blends: false,
      ),
    };
    for (final size in _sizes) {
      for (final scale in _scales) {
        testWidgets('${size.width.round()} px at ${scale}x', (tester) async {
          _view(tester, size);
          for (final MapEntry(:key, :value) in cases.entries) {
            await tester.pumpWidget(
              _host(
                KeyedSubtree(key: ValueKey(key), child: value()),
                scale: scale,
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: key);
          }
          // And the method sheet, which is the longest text here.
          await tester.pumpWidget(_host(cases['blended']!(), scale: scale));
          await tester.tap(find.byTooltip(kStrainCompositionTitle));
          await tester.pumpAndSettle();
          expect(find.text(kStrainBlendExplanation), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'sheet');
        });
      }
    }
  });

  group('StrengthMuscularCard', () {
    testWidgets('scored: headline, coverage, strain and shares', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(StrengthMuscularCard(log: _log, load: _scored)),
      );
      expect(find.text('Muscular load 54 · estimate'), findsOneWidget);
      expect(find.text('4 of 4 sets scored'), findsOneWidget);
      expect(find.text('≈ 6.3 strain on its own'), findsOneWidget);
      expect(find.text('34 pts'), findsOneWidget);
      expect(find.text('20 pts'), findsOneWidget);
      // Largest share first, whatever order they were logged in.
      expect(
        tester.getTopLeft(find.text('34 pts')).dy,
        lessThan(tester.getTopLeft(find.text('20 pts')).dy),
      );
      expect(find.text(kMuscularPartialCoverageNote), findsNothing);

      await tester.tap(find.byTooltip(kMuscularLoadTitle));
      await tester.pumpAndSettle();
      expect(find.text(kMuscularSummaryMethodNote), findsOneWidget);
    });

    testWidgets('partial: says so, and the unscored exercise is a dash', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(StrengthMuscularCard(log: _log, load: _partial)),
      );
      expect(find.text('2 of 4 sets scored'), findsOneWidget);
      expect(find.text(kMuscularPartialCoverageNote), findsOneWidget);
      expect(find.text(kMuscularAbsent), findsOneWidget);
    });

    testWidgets('under half scored: no figure and no breakdown', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(StrengthMuscularCard(log: _log, load: _tooFew)),
      );
      expect(find.text('Muscular load — · estimate'), findsOneWidget);
      expect(find.text('1 of 4 sets scored'), findsOneWidget);
      expect(find.text(kMuscularTooFewScoredNote), findsOneWidget);
      expect(find.textContaining('strain on its own'), findsNothing);
      expect(find.textContaining('pts'), findsNothing);
    });

    testWidgets('no sets: explains without reading anything', (tester) async {
      final reads = _Reads();
      await tester.pumpWidget(
        _host(StrengthMuscularCard(log: StrengthLog.empty, read: reads.call)),
      );
      expect(find.text('Muscular load — · estimate'), findsOneWidget);
      expect(find.text(kMuscularNoSetsNote), findsOneWidget);
      expect(find.textContaining('scored'), findsNothing);
      expect(reads.calls, isEmpty);
    });

    testWidgets(
      'a draft is scored from its own log, and is not "—" meanwhile',
      (tester) async {
        final reads = _Reads();
        await tester.pumpWidget(
          _host(StrengthMuscularCard(log: _log, read: reads.call)),
        );
        expect(reads.calls.single.$1, '');
        expect(reads.calls.single.$2, same(_log));
        expect(find.text(kMuscularLoadTitle), findsOneWidget);
        expect(find.textContaining(kMuscularAbsent), findsNothing);

        reads.calls.single.$3.complete(_scored);
        await tester.pumpAndSettle();
        expect(find.text('Muscular load 54 · estimate'), findsOneWidget);
      },
    );

    testWidgets('a failed read says so, and trying again recovers', (
      tester,
    ) async {
      final reads = _Reads();
      await tester.pumpWidget(
        _host(
          StrengthMuscularCard(log: _log, sessionId: 'a', read: reads.call),
        ),
      );
      reads.calls.last.$3.completeError(StateError('disk'));
      await tester.pumpAndSettle();
      expect(find.text(kMuscularLoadFailedTitle), findsOneWidget);
      expect(find.text(kMuscularLoadFailedBody), findsOneWidget);

      await tester.tap(find.text(kMuscularRetryAction));
      await tester.pump();
      expect(find.text(kMuscularLoadFailedTitle), findsNothing);
      reads.calls.last.$3.complete(_scored);
      await tester.pumpAndSettle();
      expect(reads.calls, hasLength(2));
      expect(find.text('Muscular load 54 · estimate'), findsOneWidget);
    });

    testWidgets(
      'a draft that fails to read does not claim its sets are saved',
      (tester) async {
        await tester.pumpWidget(
          _host(
            StrengthMuscularCard(
              log: _log,
              read: (_, {currentLog}) async => throw StateError('disk'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(kMuscularLoadFailedTitle), findsOneWidget);
        expect(find.text(kMuscularLoadFailedBody), findsNothing);
      },
    );

    testWidgets('a session switch drops the old figure and its late answer', (
      tester,
    ) async {
      final reads = _Reads();
      Future<void> show(String id, StrengthLog log) => tester.pumpWidget(
        _host(StrengthMuscularCard(log: log, sessionId: id, read: reads.call)),
      );
      await show('a', _log);
      reads.calls[0].$3.complete(_scored);
      await tester.pumpAndSettle();
      expect(find.text('Muscular load 54 · estimate'), findsOneWidget);

      await show('b', StrengthLog([_set('deadlift')]));
      expect(find.textContaining('54'), findsNothing);
      await show('c', StrengthLog([_set('deadlift', kg: 90)]));
      reads.calls[2].$3.complete(_partial);
      await tester.pumpAndSettle();
      // b answers last, and with an error at that.
      reads.calls[1].$3.completeError(StateError('late'));
      await tester.pumpAndSettle();
      expect(find.text('Muscular load 34 · estimate'), findsOneWidget);
      expect(find.text(kMuscularLoadFailedTitle), findsNothing);

      // The same session and log is not read twice.
      await show('c', StrengthLog([_set('deadlift', kg: 95)]));
      final n = reads.calls.length;
      await tester.pumpWidget(
        _host(
          StrengthMuscularCard(
            log: reads.calls.last.$2!,
            sessionId: 'c',
            read: reads.call,
          ),
        ),
      );
      expect(reads.calls, hasLength(n));
    });
  });

  group('StrainCompositionPanel', () {
    testWidgets('blends in load space and shows both parts', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(
          const StrainCompositionPanel(cardioStrain: 10.2, muscularPoints: 54),
        ),
      );
      final blended = blendedStrain(10.2, 54)!;
      expect(find.text(blended.toStringAsFixed(1)), findsOneWidget);
      expect(find.text(kStrainIncludesMuscularNote), findsOneWidget);
      expect(find.text('10.2 (OpenStrap)'), findsOneWidget);
      expect(find.text('+54'), findsOneWidget);
      expect(find.text(kStrainTargetCardioOnlyNote), findsOneWidget);
      expect(
        find.bySemanticsLabel('Cardio strain 10.2 (OpenStrap)'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp(r'^Muscular load \+54, Estimate')),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('either part missing leaves no blend and no badge', (
      tester,
    ) async {
      for (final (cardio, points) in [(null, 54.0), (10.2, null)]) {
        await tester.pumpWidget(
          _host(
            StrainCompositionPanel(
              cardioStrain: cardio,
              muscularPoints: points,
            ),
          ),
        );
        // The blend, and the part that is missing.
        expect(find.text(kMuscularAbsent), findsNWidgets(2));
        expect(find.text(kStrainIncludesMuscularNote), findsNothing);
      }
    });

    testWidgets('no lifting load: cardio unchanged, and no badge', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          const StrainCompositionPanel(cardioStrain: 10.2, muscularPoints: 0),
        ),
      );
      expect(find.text('10.2'), findsOneWidget);
      expect(find.text(kStrainIncludesMuscularNote), findsNothing);
    });

    testWidgets('stat only: no blended figure, badge or blend sheet', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          const StrainCompositionPanel(
            cardioStrain: null,
            muscularPoints: 54,
            blends: false,
          ),
        ),
      );
      expect(find.text('+54'), findsOneWidget);
      expect(find.text(kMuscularStatOnlyNote), findsOneWidget);
      expect(find.text(kStrainBlendedLabel), findsNothing);
      expect(find.text(kStrainIncludesMuscularNote), findsNothing);
      // An exported day's strain is not OpenStrap's, so nothing says it is.
      expect(find.textContaining(kCardioStrainSource), findsNothing);
      expect(find.byTooltip(kStrainCompositionTitle), findsNothing);
    });
  });

  group('on the workout summary', () {
    Future<void> deleteDb() async {
      await LocalDb.close();
      await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName),
      );
    }

    setUp(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      LocalDb.dbName = 'openstrap_rhythm_strength_view_test.db';
      await deleteDb();
      await LocalDb.instance;
      SharedPreferences.setMockInitialValues(const {});
      await Prefs.ensureLoaded();
    });
    tearDown(deleteDb);

    ActivityResult result(Arch arch, StrengthLog log) => ActivityResult(
      allActivities.firstWhere((a) => archOf(a) == arch),
      start: _at,
      duration: const Duration(minutes: 45),
      strength: log,
    );

    // The read runs on a real isolate, so wait for it outside the fake clock.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    testWidgets('a draft is scored, and rescored once a set is edited', (
      tester,
    ) async {
      _view(tester, const Size(402, 2400));
      final log = StrengthLog([_set('bench_press')]);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.dark),
          home: ActivitySummary(result(Arch.strength, log)),
        ),
      );
      await settle(tester);
      // 8 reps at 1/(1+8/30) of its own estimate, two in reserve, chest:
      // 8 × 0.789² × 1.0 × 0.8 = 3.99.
      expect(find.text('Muscular load 4 · estimate'), findsOneWidget);

      await tester.tap(find.text('Splits'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('60 kg × 8'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(1), '4');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Overview'));
      await settle(tester);
      expect(find.text('Muscular load 4 · estimate'), findsNothing);
      // 4 × 0.882² × 0.8 = 2.49.
      expect(find.text('Muscular load 2 · estimate'), findsOneWidget);
    });

    testWidgets('only on strength, and hidden by Vitals only', (tester) async {
      _view(tester, const Size(402, 2400));
      Future<void> show(Arch arch) => tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.dark),
          home: ActivitySummary(result(arch, _log), key: UniqueKey()),
        ),
      );
      await show(Arch.basic);
      await settle(tester);
      expect(find.byType(StrengthMuscularCard), findsNothing);
      await show(Arch.strength);
      await settle(tester);
      expect(find.byType(StrengthMuscularCard), findsOneWidget);
      Prefs.setBool(Prefs.vitalsOnly, true);
      await show(Arch.strength);
      await settle(tester);
      expect(find.byType(StrengthMuscularCard), findsNothing);
      Prefs.setBool(Prefs.vitalsOnly, false);
    });
  });
}
