// Muscular load engine & locked copy tests (Slice E6).
// Covers every formula branch, boundary, clamp, inverse round-trip, DB query
// boundary (rest preservation, edits, draft ID, local midnight, private/non-done
// sessions, future 1RM exclusion, >10-rep 1RM exclusion) and plain-English copy.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_analytics/onehz.dart' show strainFromNetTrimp;
import 'package:openstrap_edge/data/day_label.dart'
    show dayLabelOf, localDayEndSec, localDayStartSec;
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/rhythm/muscular_copy.dart';
import 'package:openstrap_edge/rhythm/muscular_load.dart';
import 'package:openstrap_edge/ui2/activity/catalogue.dart' show exerciseByKey;
import 'package:openstrap_edge/ui2/activity/strength_log_rows.dart';
import 'package:openstrap_edge/ui2/activity/summary.dart'
    show LoggedSet, StrengthLog, oneRepMax, strengthSetsToRows;
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _t0 = DateTime(2026, 6, 15, 18, 0);

LoggedSet _set(
  String key,
  int reps, {
  double? loadKg,
  int? rpe,
  int? restSec,
  int? holdSec,
  DateTime? at,
}) =>
    LoggedSet(
      key,
      reps,
      loadKg: loadKg,
      rpe: rpe,
      restSec: restSec,
      holdSec: holdSec,
      at: at ?? _t0,
    );

String? _cat(String key) => exerciseByKey(key)?.category;

Future<String> _dbPath(String name) async =>
    p.join(await databaseFactory.getDatabasesPath(), name);

Future<void> _openFreshDb(String name, List<String> created) async {
  created.add(name);
  await LocalDb.close();
  await databaseFactory.deleteDatabase(await _dbPath(name));
  LocalDb.dbName = name;
  await LocalDb.instance;
}

Future<void> _putSession(
  String id,
  int startTs, {
  String status = 'done',
  int private = 0,
  String type = 'weight_training',
}) =>
    LocalDb.putSession({
      'id': id,
      'start_ts': startTs,
      'end_ts': startTs + 3600,
      'type': type,
      'status': status,
      'private': private,
      'source': 'manual',
      'created_at': startTs,
    });

void main() {
  group('muscularLoadOf — pure scoring math', () {
    test('anchor session: 20 compound sets at 75% 1RM, RPE 8 give 90 pts & ~8.8 strain', () {
      // 8 reps at 75 kg with 1RM = 100 kg, RPE 8, neutral rest (null), w = 1.0
      final sets = List.generate(
        20,
        (_) => _set('back_squat', 8, loadKg: 75.0, rpe: 8),
      );
      final ml = muscularLoadOf(
        sets,
        oneRm: const {'back_squat': 100.0},
        category: _cat,
      );
      expect(ml.totalSets, 20);
      expect(ml.scoredSets, 20);
      expect(ml.points, closeTo(90.0, 1e-9));
      expect(ml.strainAlone, closeTo(8.8, 0.05));
      expect(ml.byExercise['back_squat'], closeTo(90.0, 1e-9));
    });

    test('loaded set with 1RM and no RPE derives RIR from intensity', () {
      // 8 reps at 75% 1RM → RIR = max(0, 30*(1/0.75 - 1) - 8) = 2 → p = 1.0
      // Chest weight = 0.8 → s = 8 * 0.75^2 * 1.0 * 1.0 * 0.8 = 3.6
      final ml = muscularLoadOf(
        [_set('bench_press', 8, loadKg: 75.0)],
        oneRm: const {'bench_press': 100.0},
        category: _cat,
      );
      expect(ml.scoredSets, 1);
      expect(ml.points, closeTo(3.6, 1e-9));
    });

    test('bodyweight set with RPE uses inverted Epley intensity', () {
      // pull_up: Back (w = 1.0), 10 reps, RPE 8 → RIR = 2 → I = 1/(1+12/30) = 1/1.4
      final expectedI = 1.0 / (1.0 + 12.0 / 30.0);
      final expected = 10 * expectedI * expectedI * 1.0 * 1.0 * 1.0;
      final ml = muscularLoadOf(
        [_set('pull_up', 10, rpe: 8)],
        oneRm: const {},
        category: _cat,
      );
      expect(ml.scoredSets, 1);
      expect(ml.points, closeTo(expected, 1e-9));
    });

    test('zero kg is treated as unloaded: scored via RPE, unscored without RPE', () {
      final withRpe = muscularLoadOf(
        [_set('pull_up', 10, loadKg: 0.0, rpe: 8)],
        oneRm: const {'pull_up': 100.0},
        category: _cat,
      );
      final bw = muscularLoadOf(
        [_set('pull_up', 10, rpe: 8)],
        oneRm: const {'pull_up': 100.0},
        category: _cat,
      );
      expect(withRpe.points, closeTo(bw.points!, 1e-9));

      final withoutRpe = muscularLoadOf(
        [_set('pull_up', 10, loadKg: 0.0)],
        oneRm: const {'pull_up': 100.0},
        category: _cat,
      );
      expect(withoutRpe.scoredSets, 0);
      expect(withoutRpe.points, isNull);
      expect(withoutRpe.strainAlone, isNull);
    });

    test('unscored sets: neither load+1RM nor RPE, holds without reps, invalid values', () {
      final ml = muscularLoadOf(
        [
          _set('pull_up', 10), // no load, no RPE
          _set('bench_press', 10, loadKg: 80.0), // load but no 1RM and no RPE
          _set('plank', 0, holdSec: 60, rpe: 8), // hold without reps
          _set('bench_press', 8, loadKg: -10.0, rpe: 8), // negative load
          _set('bench_press', 8, loadKg: double.nan, rpe: 8), // NaN load
          _set('pull_up', 8, rpe: 11), // out-of-range RPE
          _set('pull_up', 8, rpe: 0), // out-of-range RPE
        ],
        oneRm: const {},
        category: _cat,
      );
      expect(ml.totalSets, 7);
      expect(ml.scoredSets, 0);
      expect(ml.points, isNull);
      expect(ml.strainAlone, isNull);
      expect(ml.byExercise, isEmpty);
    });

    test('under half scored abstains (null), exact half scores', () {
      // 1 of 3 scored (< 50%) → null
      final underHalf = muscularLoadOf(
        [
          _set('back_squat', 8, loadKg: 75.0, rpe: 8),
          _set('pull_up', 10),
          _set('pull_up', 10),
        ],
        oneRm: const {'back_squat': 100.0},
        category: _cat,
      );
      expect(underHalf.scoredSets, 1);
      expect(underHalf.totalSets, 3);
      expect(underHalf.points, isNull);
      expect(underHalf.strainAlone, isNull);
      expect(underHalf.byExercise, isEmpty);

      // 2 of 4 scored (exact half) → scored
      final exactHalf = muscularLoadOf(
        [
          _set('back_squat', 8, loadKg: 75.0, rpe: 8),
          _set('back_squat', 8, loadKg: 75.0, rpe: 8),
          _set('pull_up', 10),
          _set('pull_up', 10),
        ],
        oneRm: const {'back_squat': 100.0},
        category: _cat,
      );
      expect(exactHalf.scoredSets, 2);
      expect(exactHalf.totalSets, 4);
      expect(exactHalf.points, closeTo(9.0, 1e-9));
      expect(exactHalf.strainAlone, isNotNull);
    });

    test('rest density factor bounds: 0.9 at >=180s, 1.0 at 120s/null, 1.1 at <=60s', () {
      double scoreWithRest(int? restSec) => muscularLoadOf(
            [_set('back_squat', 8, loadKg: 75.0, rpe: 8, restSec: restSec)],
            oneRm: const {'back_squat': 100.0},
            category: _cat,
          ).points!;

      const base = 4.5;
      expect(scoreWithRest(null), closeTo(base * 1.0, 1e-9));
      expect(scoreWithRest(120), closeTo(base * 1.0, 1e-9));
      expect(scoreWithRest(60), closeTo(base * 1.1, 1e-9));
      expect(scoreWithRest(0), closeTo(base * 1.1, 1e-9));
      expect(scoreWithRest(90), closeTo(base * 1.05, 1e-9));
      expect(scoreWithRest(180), closeTo(base * 0.9, 1e-9));
      expect(scoreWithRest(360), closeTo(base * 0.9, 1e-9));
      // Negative rest is treated as unlogged (neutral 1.0).
      expect(scoreWithRest(-30), closeTo(base * 1.0, 1e-9));
    });

    test('category weights cover Legs, Back, Chest, Shoulders, Arms, Calves, Abs and unknown', () {
      // Base single-set score before w_e: 8 * 0.75^2 * 1.0 * 1.0 = 4.5
      double forCat(String? c) => muscularLoadOf(
            [_set('lift', 8, loadKg: 75.0, rpe: 8)],
            oneRm: const {'lift': 100.0},
            category: (_) => c,
          ).points!;

      expect(forCat('Legs'), closeTo(4.5 * 1.0, 1e-9));
      expect(forCat('Back'), closeTo(4.5 * 1.0, 1e-9));
      expect(forCat('Chest'), closeTo(4.5 * 0.8, 1e-9));
      expect(forCat('Shoulders'), closeTo(4.5 * 0.7, 1e-9));
      expect(forCat('Arms'), closeTo(4.5 * 0.5, 1e-9));
      expect(forCat('Calves'), closeTo(4.5 * 0.4, 1e-9));
      expect(forCat('Abs'), closeTo(4.5 * 0.4, 1e-9));
      expect(forCat(null), closeTo(4.5 * 0.7, 1e-9));
      expect(forCat(''), closeTo(4.5 * 0.7, 1e-9));
      expect(forCat('CustomGroup'), closeTo(4.5 * 0.7, 1e-9));

      // Verify catalogue lookup for Abs (`hanging_leg_raise`) and unknown key.
      final absAndUnknown = muscularLoadOf(
        [
          _set('hanging_leg_raise', 8, loadKg: 75.0, rpe: 8),
          _set('not_in_catalogue_lift', 8, loadKg: 75.0, rpe: 8),
        ],
        oneRm: const {
          'hanging_leg_raise': 100.0,
          'not_in_catalogue_lift': 100.0,
        },
        category: _cat,
      );
      expect(absAndUnknown.byExercise['hanging_leg_raise'], closeTo(4.5 * 0.4, 1e-9));
      expect(
        absAndUnknown.byExercise['not_in_catalogue_lift'],
        closeTo(4.5 * 0.7, 1e-9),
      );
    });

    test('intensity clamps to [0.3, 1.0] and proximity clamps to [0.5, 1.25]', () {
      // Very light: I = 0.1 → clamped to 0.3; RPE 1 → RIR 9 → p clamped to 0.5
      final light = muscularLoadOf(
        [_set('back_squat', 10, loadKg: 10.0, rpe: 1)],
        oneRm: const {'back_squat': 100.0},
        category: _cat,
      );
      expect(light.points, closeTo(10 * 0.09 * 0.5 * 1.0 * 1.0, 1e-9));

      // Maximal: I = 1.1 → clamped to 1.0; RPE 10 → RIR 0 → p = 1.25
      final heavy = muscularLoadOf(
        [_set('back_squat', 1, loadKg: 110.0, rpe: 10)],
        oneRm: const {'back_squat': 100.0},
        category: _cat,
      );
      expect(heavy.points, closeTo(1 * 1.0 * 1.25 * 1.0 * 1.0, 1e-9));
    });
  });

  group('blendedStrain — load-space blend & inverse round-trip', () {
    test('exact early return at zero added load and inverse round-trip at 0, 5, 12, 20.9', () {
      for (final s in [0.0, 5.0, 12.0, 20.9, 21.0]) {
        expect(blendedStrain(s, 0.0), equals(s));
        expect(strainFromNetTrimp(netTrimpFromStrain(s)), closeTo(s, 1e-9));
      }
    });

    test('150 net-TRIMP cap maps to ~14.2 strain from lifting alone', () {
      final atCap = blendedStrain(0.0, 500.0);
      expect(atCap, isNotNull);
      expect(atCap, closeTo(strainFromNetTrimp(150.0), 1e-9));
      expect(atCap, closeTo(14.2, 0.05));
      // Above cap saturates identically to at cap.
      expect(blendedStrain(0.0, 1000.0), equals(atCap));
    });

    test('returns null when either side is absent, non-finite or negative', () {
      expect(blendedStrain(null, 50.0), isNull);
      expect(blendedStrain(10.0, null), isNull);
      expect(blendedStrain(null, null), isNull);
      expect(blendedStrain(double.nan, 50.0), isNull);
      expect(blendedStrain(10.0, double.infinity), isNull);
      expect(blendedStrain(-1.0, 50.0), isNull);
      expect(blendedStrain(10.0, -5.0), isNull);
    });

    test('never exceeds 21 and blends monotonically in load space', () {
      expect(blendedStrain(21.0, 90.0), equals(21.0));
      expect(blendedStrain(20.9, 150.0), lessThanOrEqualTo(21.0));
      final b1 = blendedStrain(10.0, 30.0)!;
      final b2 = blendedStrain(10.0, 90.0)!;
      expect(b1, greaterThan(10.0));
      expect(b2, greaterThan(b1));
      // Nonlinear: strictly less than naive linear sum of cardio + standalone.
      final alone = blendedStrain(0.0, 90.0)!;
      expect(b2, lessThan(10.0 + alone));
    });
  });

  group('strengthLogFromRows — DB row decoding', () {
    test('preserves rest_sec, hold_sec, null vs 0 load_kg, rpe and notes', () {
      final rows = <Map<String, Object?>>[
        {
          'exercise_key': 'back_squat',
          'reps': 8,
          'load_kg': 100.0,
          'rpe': 8,
          'rest_sec': 90,
          'hold_sec': null,
          'note': 'felt crisp',
          'at_ts': 1770000000,
        },
        {
          'exercise_key': 'pull_up',
          'reps': 10,
          'load_kg': null,
          'rpe': 9,
          'rest_sec': 60,
          'hold_sec': null,
          'note': utf8.encode('blob note'),
          'at_ts': 1770000060,
        },
        {
          'exercise_key': 'plank',
          'reps': 0,
          'load_kg': 0.0,
          'rpe': null,
          'rest_sec': 45,
          'hold_sec': 60,
          'note': null,
          'at_ts': 1770000120,
        },
      ];
      final log = strengthLogFromRows(rows);
      expect(log.sets, hasLength(3));
      expect(log.sets[0].restSec, 90);
      expect(log.sets[0].loadKg, 100.0);
      expect(log.sets[0].note, 'felt crisp');
      expect(log.sets[1].loadKg, isNull);
      expect(log.sets[1].restSec, 60);
      expect(log.sets[1].note, 'blob note');
      expect(log.sets[2].loadKg, 0.0);
      expect(log.sets[2].holdSec, 60);
      expect(log.sets[2].restSec, 45);
      expect(log.sets[2].note, '');
    });
  });

  group('DB readers — readSessionMuscularLoad & readDayMuscularPoints', () {
    final created = <String>[];

    setUpAll(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });

    tearDownAll(() async {
      await LocalDb.close();
      for (final name in created) {
        await databaseFactory.deleteDatabase(await _dbPath(name));
      }
    });

    test('rest-preserving DB read, 1RM >10-rep exclusion, and future 1RM exclusion', () async {
      await _openFreshDb('e6_history_bounds.db', created);

      final day = DateTime(2026, 6, 15, 18, 0);
      final targetTs = day.millisecondsSinceEpoch ~/ 1000;
      final pastTs = DateTime(2026, 6, 1, 18, 0).millisecondsSinceEpoch ~/ 1000;
      final futureTs = DateTime(2026, 6, 20, 18, 0).millisecondsSinceEpoch ~/ 1000;
      final staleTs = DateTime(2026, 1, 1, 18, 0).millisecondsSinceEpoch ~/ 1000;

      // Valid past session (within 90d): 100 kg × 5 → e1RM = 116.6667
      // Plus a 15-rep set at 100 kg (Epley would be 150, MUST be ignored because >10 reps).
      await _putSession('s-past', pastTs);
      await LocalDb.saveStrengthSets(
        's-past',
        strengthSetsToRows([
          _set('back_squat', 5, loadKg: 100.0, at: DateTime(2026, 6, 1, 18, 5)),
          _set('back_squat', 15, loadKg: 100.0, at: DateTime(2026, 6, 1, 18, 10)),
        ]),
      );

      // Stale session (>90d ago): 200 kg × 5 → must be ignored.
      await _putSession('s-stale', staleTs);
      await LocalDb.saveStrengthSets(
        's-stale',
        strengthSetsToRows([
          _set('back_squat', 5, loadKg: 200.0, at: DateTime(2026, 1, 1, 18, 5)),
        ]),
      );

      // Future session (after targetTs): 250 kg × 5 → MUST be excluded!
      await _putSession('s-future', futureTs);
      await LocalDb.saveStrengthSets(
        's-future',
        strengthSetsToRows([
          _set('back_squat', 5, loadKg: 250.0, at: DateTime(2026, 6, 20, 18, 5)),
        ]),
      );

      // Target session with short rest (60s → density = 1.1).
      await _putSession('s-target', targetTs);
      final targetSet = _set(
        'back_squat',
        8,
        loadKg: 80.0,
        rpe: 8,
        restSec: 60,
        at: day,
      );
      await LocalDb.saveStrengthSets('s-target', strengthSetsToRows([targetSet]));

      final ml = await readSessionMuscularLoad('s-target');
      final expected1Rm = oneRepMax(_set('back_squat', 5, loadKg: 100.0))!;
      final expectedIntensity = 80.0 / expected1Rm;
      // 8 * I^2 * 1.0 (RPE 8) * 1.1 (rest 60s) * 1.0 (Legs)
      final expectedPoints = 8 * expectedIntensity * expectedIntensity * 1.1;
      expect(ml.scoredSets, 1);
      expect(ml.points, closeTo(expectedPoints, 1e-6));
    });

    test('edits count target log once and draft ID scores without DB session row', () async {
      await _openFreshDb('e6_edits_draft.db', created);

      final t = DateTime(2026, 6, 15, 18, 0);
      final ts = t.millisecondsSinceEpoch ~/ 1000;
      await _putSession('s-edit', ts);
      // Old DB row had 200 kg × 5 (e1RM = 233.3).
      await LocalDb.saveStrengthSets(
        's-edit',
        strengthSetsToRows([_set('back_squat', 5, loadKg: 200.0, rpe: 8, at: t)]),
      );

      // User edits down to 100 kg × 5 (e1RM = 116.67). Old 200 kg must NOT pollute 1RM!
      final editedSet = _set('back_squat', 5, loadKg: 100.0, rpe: 8, at: t);
      final edited = await readSessionMuscularLoad(
        's-edit',
        currentLog: StrengthLog([editedSet]),
      );
      final expected1Rm = oneRepMax(editedSet)!;
      final expectedI = 100.0 / expected1Rm;
      expect(edited.points, closeTo(5 * expectedI * expectedI, 1e-6));

      // Draft ID (not in `sessions` table) scores using currentLog + prior DB 1RM.
      final draftLog = StrengthLog([
        _set(
          'back_squat',
          8,
          loadKg: 100.0,
          rpe: 8,
          at: DateTime(2026, 6, 16, 10, 0),
        ),
      ]);
      final draft = await readSessionMuscularLoad(
        'draft-unsaved-id',
        currentLog: draftLog,
      );
      // Sees s-edit's DB 200 kg × 5 (e1RM = 233.33) because s-edit is done & prior.
      final prior1Rm = oneRepMax(_set('back_squat', 5, loadKg: 200.0))!;
      final draftI = (100.0 / prior1Rm).clamp(0.3, 1.0).toDouble();
      expect(draft.points, closeTo(8 * draftI * draftI, 1e-6));

      // Empty draft ID without currentLog returns empty load.
      final emptyDraft = await readSessionMuscularLoad('');
      expect(emptyDraft.totalSets, 0);
      expect(emptyDraft.points, isNull);
    });

    test('local midnight boundaries, private sessions and non-done sessions', () async {
      await _openFreshDb('e6_day_boundaries.db', created);

      const day = '2026-06-15';
      final dayStart = localDayStartSec(day)!;
      final dayEnd = localDayEndSec(day)!;
      final nextDay = dayLabelOf(
        DateTime.fromMillisecondsSinceEpoch(dayEnd * 1000),
      );

      // Session right at local midnight start → belongs to `day`.
      await _putSession('s-start', dayStart);
      await LocalDb.saveStrengthSets(
        's-start',
        strengthSetsToRows([
          _set(
            'pull_up',
            10,
            rpe: 8,
            at: DateTime.fromMillisecondsSinceEpoch(dayStart * 1000),
          ),
        ]),
      );

      // Session right at next local midnight (`dayEnd`) → belongs to `nextDay`, NOT `day`!
      await _putSession('s-next-midnight', dayEnd);
      await LocalDb.saveStrengthSets(
        's-next-midnight',
        strengthSetsToRows([
          _set(
            'pull_up',
            10,
            rpe: 8,
            at: DateTime.fromMillisecondsSinceEpoch(dayEnd * 1000),
          ),
        ]),
      );

      // Private session on `day` → MUST be excluded from day points AND other sessions' 1RM!
      await _putSession('s-private', dayStart + 3600, private: 1);
      await LocalDb.saveStrengthSets(
        's-private',
        strengthSetsToRows([
          _set(
            'back_squat',
            5,
            loadKg: 300.0,
            rpe: 9,
            at: DateTime.fromMillisecondsSinceEpoch((dayStart + 3600) * 1000),
          ),
        ]),
      );

      // Live (non-done) session on `day` → MUST be excluded from day points AND 1RM!
      await _putSession('s-live', dayStart + 7200, status: 'live');
      await LocalDb.saveStrengthSets(
        's-live',
        strengthSetsToRows([
          _set(
            'back_squat',
            5,
            loadKg: 250.0,
            rpe: 9,
            at: DateTime.fromMillisecondsSinceEpoch((dayStart + 7200) * 1000),
          ),
        ]),
      );

      final singlePullUp = muscularLoadOf(
        [_set('pull_up', 10, rpe: 8)],
        oneRm: const {},
        category: _cat,
      ).points!;

      // Only `s-start` counts on `day`; private, live, and next-midnight excluded.
      expect(await readDayMuscularPoints(day), closeTo(singlePullUp, 1e-6));
      // `s-next-midnight` counts on `nextDay`.
      expect(await readDayMuscularPoints(nextDay), closeTo(singlePullUp, 1e-6));
      // Day with no sessions returns null.
      expect(await readDayMuscularPoints('2026-06-10'), isNull);

      // Verify private & live heavy squats did NOT leak into a later session's 1RM.
      await _putSession('s-check', dayStart + 10800);
      final checkSet = _set(
        'back_squat',
        5,
        loadKg: 100.0,
        rpe: 8,
        at: DateTime.fromMillisecondsSinceEpoch((dayStart + 10800) * 1000),
      );
      await LocalDb.saveStrengthSets('s-check', strengthSetsToRows([checkSet]));
      final checkMl = await readSessionMuscularLoad('s-check');
      final own1Rm = oneRepMax(checkSet)!;
      final ownI = 100.0 / own1Rm;
      expect(checkMl.points, closeTo(5 * ownI * ownI, 1e-6));
    });

    test('readDayMuscularPoints sums multiple sessions chronologically and returns null if all unusable', () async {
      await _openFreshDb('e6_multi_session_day.db', created);

      const day = '2026-06-18';
      final dayStart = localDayStartSec(day)!;

      // Morning session: 100 kg × 5 squat (own 1RM = 116.67).
      // Evening session: 200 kg × 5 squat (own 1RM = 233.33).
      // Morning MUST NOT see evening's 200 kg 1RM!
      final morningSet = _set(
        'back_squat',
        5,
        loadKg: 100.0,
        rpe: 8,
        at: DateTime.fromMillisecondsSinceEpoch((dayStart + 28800) * 1000),
      );
      final eveningSet = _set(
        'back_squat',
        5,
        loadKg: 200.0,
        rpe: 8,
        at: DateTime.fromMillisecondsSinceEpoch((dayStart + 64800) * 1000),
      );
      await _putSession('s-am', dayStart + 28800);
      await LocalDb.saveStrengthSets('s-am', strengthSetsToRows([morningSet]));
      await _putSession('s-pm', dayStart + 64800);
      await LocalDb.saveStrengthSets('s-pm', strengthSetsToRows([eveningSet]));

      final am1Rm = oneRepMax(morningSet)!;
      final amPoints = 5 * (100.0 / am1Rm) * (100.0 / am1Rm);
      final pm1Rm = oneRepMax(eveningSet)!;
      final pmPoints = 5 * (200.0 / pm1Rm) * (200.0 / pm1Rm);

      expect(
        await readDayMuscularPoints(day),
        closeTo(amPoints + pmPoints, 1e-6),
      );

      // Day with only an unscorable session (< half sets scored) → null.
      const sparseDay = '2026-06-19';
      final sparseStart = localDayStartSec(sparseDay)!;
      await _putSession('s-sparse', sparseStart + 3600);
      await LocalDb.saveStrengthSets(
        's-sparse',
        strengthSetsToRows([
          _set('pull_up', 10, rpe: 8),
          _set('pull_up', 10),
          _set('pull_up', 10),
        ]),
      );
      expect(await readDayMuscularPoints(sparseDay), isNull);
    });
  });

  group('muscular_copy — locked strings & jargon guard', () {
    test('locked formatters match §3.6 display strings verbatim', () {
      expect(muscularLoadHeadline(54.2), 'Muscular load 54 · estimate');
      expect(muscularLoadHeadline(null), 'Muscular load — · estimate');
      expect(muscularSetsScoredText(12, 15), '12 of 15 sets scored');
      expect(muscularSetsScoredText(1, 1), '1 of 1 set scored');
      expect(muscularStrainAloneText(6.34), '≈ 6.3 strain on its own');
      expect(kStrainIncludesMuscularNote, 'Incl. muscular');
      expect(cardioStrainValueText(10.24), '10.2 (OpenStrap)');
      expect(cardioStrainValueText(null), '—');
      expect(cardioStrainStatLine(10.2), 'Cardio strain 10.2 (OpenStrap)');
      expect(muscularLoadDeltaText(54.4), '+54');
      expect(muscularLoadDeltaText(null), '—');
      expect(muscularLoadStatLine(54.4), 'Muscular load +54');
      expect(blendedStrainValueText(12.46), '12.5');
      expect(blendedStrainValueText(null), '—');
      expect(muscularExercisePointsText(27.2), '27 pts');
      expect(muscularExercisePointsText(1.0), '1 pt');
      expect(kStrainBlendExplanation, contains('90 load points'));
      expect(kStrainBlendExplanation, contains('14.2'));
      expect(kStrainBlendExplanation, contains('cardio strain only'));
    });

    test('all user-facing muscular copy is free of banned jargon', () {
      final jargon = RegExp(
        r'\b(Readiness|readiness|RMSSD|SDNN|TRIMP|baselines?|Baselines?|'
        r'z-scores?|percentiles?|Baevsky|Lipponen|Tarvainen|Keytel|Mifflin|'
        r'derived?|MET)\b',
      );
      final samples = <String>[
        kMuscularAbsent,
        kMuscularLoadTitle,
        kMuscularEstimateTag,
        kStrainIncludesMuscularNote,
        kStrainCompositionTitle,
        kStrainBlendedLabel,
        kCardioStrainLabel,
        kCardioStrainSource,
        kMuscularComponentLabel,
        kMuscularByExerciseHeading,
        kMuscularSummaryMethodNote,
        kStrainBlendExplanation,
        kStrainTargetCardioOnlyNote,
        kMuscularStatOnlyNote,
        kMuscularNoSetsNote,
        kMuscularTooFewScoredNote,
        kMuscularPartialCoverageNote,
        kMuscularDayPartialCoverageNote,
        kMuscularLoadFailedTitle,
        kMuscularLoadFailedBody,
        kMuscularRetryAction,
        muscularLoadHeadline(54),
        muscularSetsScoredText(10, 12),
        muscularStrainAloneText(6.3),
        cardioStrainStatLine(10.2),
        muscularLoadStatLine(54),
        blendedStrainValueText(12.4),
        muscularExercisePointsText(24),
      ];
      for (final s in samples) {
        expect(jargon.hasMatch(s), isFalse, reason: 'Jargon found in: "$s"');
      }
    });
  });
}
