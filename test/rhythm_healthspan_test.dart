// Comprehensive unit, reader, DST, timezone, and copy tests for Slice E3
// (Healthspan 9-pillar engine, DB reader, lean mass persistence, locked copy).

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_analytics/onehz.dart'
    show fitnessAge, fitnessGompertzSlope;
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/compute/profile.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/rhythm/healthspan.dart';
import 'package:openstrap_edge/rhythm/healthspan_copy.dart';
import 'package:openstrap_edge/rhythm/healthspan_reader.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _TestPaths extends PathProviderPlatform {
  _TestPaths(this.root);
  final String root;
  @override
  Future<String?> getTemporaryPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

double _handYears(double hr, double hrRef) =>
    0.5 * math.log(hr / hrRef) / fitnessGompertzSlope;

Set<String> _dayRange(String through, int count) => {
  for (var i = 0; i < count; i++) dayLabelBefore(through, i)!,
};

HealthspanInputs _inputs(
  String through, {
  double? sleepHours,
  double? sleepConsistency,
  double? zones13,
  double? zones45,
  double? strength,
  double? steps,
  double? vo2max,
  double? restingHr,
  double? leanMass,
  Set<String>? nativeDates,
  Set<String>? importedDates,
  Set<String>? z13Dates,
  Set<String>? z45Dates,
}) {
  final n = nativeDates ?? _dayRange(through, 30);
  final imp = importedDates ?? const <String>{};
  PillarInput make(double? v, {Set<String>? dates, Set<String>? imported}) => (
    value: v,
    nativeDates: dates ?? n,
    importedDates: imported ?? imp,
    reason: null,
  );
  return (
    through: through,
    pillars: {
      Pillar.sleepHours: make(sleepHours),
      Pillar.sleepConsistency: make(sleepConsistency),
      Pillar.zones13: make(zones13, dates: z13Dates ?? n, imported: const {}),
      Pillar.zones45: make(zones45, dates: z45Dates ?? n, imported: const {}),
      Pillar.strength: make(strength),
      Pillar.steps: make(steps, imported: imp),
      Pillar.vo2max: make(vo2max, imported: const {}),
      Pillar.restingHr: make(restingHr, imported: imp),
      Pillar.leanMass: make(leanMass, imported: const {}),
    },
  );
}

PillarResult _resultOf(List<PillarResult> list, Pillar pillar) =>
    list.firstWhere((r) => r.pillar == pillar);

Future<void> _seedNativeDay(
  String day, {
  double tstMin = 420.0, // 7.0 h
  double rhr = 60.0,
  double steps = 7842.0,
  double wornMin = 1200.0,
  List<int> zones = const [10, 10, 2, 0, 0], // z1..z5 daily min
  bool withHypnogram = false,
  String deviceFamily = 'gen4',
  int algoVersion = kAlgoVersion,
}) async {
  final start = localDayStartSec(day)!;
  final onsetSec = start - 3600; // 23:00 previous evening
  final wakeSec = start + 6 * 3600; // 06:00 local
  final hyp = withHypnogram
      ? [
          {'start': onsetSec, 'end': wakeSec, 'stage': 'light'},
        ]
      : null;
  final payload = <String, dynamic>{
    'date': day,
    'source': 'band',
    'device_family': deviceFamily,
    'scalars': {
      'tst_min': tstMin,
      'rhr': rhr,
      'steps': steps,
      'worn_min': wornMin,
    },
    'zones': {
      'z1': zones[0],
      'z2': zones[1],
      'z3': zones[2],
      'z4': zones[3],
      'z5': zones[4],
    },
    if (hyp != null)
      'sleep': {
        'window': {
          'value': {'onset_ms': onsetSec * 1000, 'offset_ms': wakeSec * 1000},
        },
      },
    if (hyp != null) 'series': {'hypnogram': hyp},
  };
  await LocalDb.putDayResult(
    dayId: day,
    algoVersion: algoVersion,
    payloadJson: jsonEncode(payload),
    windowJson: jsonEncode({
      'onset_ms': onsetSec * 1000,
      'offset_ms': wakeSec * 1000,
    }),
    finalized: true,
    rhr: rhr,
    series: {
      'tst_min': tstMin,
      'rhr': rhr,
      'steps': steps,
      'worn_min': wornMin,
    },
    source: 'band',
    deviceFamily: deviceFamily,
    coverageDevices: '',
  );
}

Future<void> _insertStrengthSession({
  required String id,
  required int startTs,
  required int endTs,
  String type = 'Weight training',
  String source = 'manual',
  int privateFlag = 0,
}) async {
  final db = await LocalDb.instance;
  await db.insert('sessions', {
    'id': id,
    'type': type,
    'source': source,
    'start_ts': startTs,
    'end_ts': endTs,
    'duration_min': ((endTs - startTs) / 60).round(),
    'status': 'done',
    'private': privateFlag,
    'created_at': startTs,
  });
}

Future<void> _insertRunVo2Session({
  required String id,
  required int startTs,
  required double vo2max,
  String type = 'Running',
  int privateFlag = 0,
  double? loadKg,
}) async {
  final db = await LocalDb.instance;
  await db.insert('sessions', {
    'id': id,
    'type': type,
    'source': 'live',
    'start_ts': startTs,
    'end_ts': startTs + 1800,
    'duration_min': 30,
    'status': 'done',
    'private': privateFlag,
    'created_at': startTs,
    'vo2max_estimate': vo2max,
    'load_kg': ?loadKg,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Anchor table pinning & verification gate', () {
    test('pins all 9 pillars, verified set, and primary citations', () {
      expect(kHealthspanAnchors.keys.toSet(), Pillar.values.toSet());
      for (final spec in kHealthspanAnchors.values) {
        expect(spec.citation, isNotEmpty, reason: '${spec.pillar}');
        expect(spec.tableRef, isNotEmpty, reason: '${spec.pillar}');
        expect(spec.unit, isNotEmpty, reason: '${spec.pillar}');
      }

      const expectedVerified = {
        Pillar.sleepHours,
        Pillar.zones13,
        Pillar.zones45,
        Pillar.strength,
        Pillar.steps,
        Pillar.vo2max,
        Pillar.restingHr,
      };
      const expectedUnverified = {
        Pillar.sleepConsistency,
        Pillar.leanMass,
      };

      final actualVerified = {
        for (final e in kHealthspanAnchors.entries)
          if (e.value.verified) e.key,
      };
      final actualUnverified = {
        for (final e in kHealthspanAnchors.entries)
          if (!e.value.verified) e.key,
      };

      expect(actualVerified, expectedVerified);
      expect(actualUnverified, expectedUnverified);
    });

    test('no verified: false pillar ever scores or contributes to age/pace', () {
      final base = _inputs(
        '2026-06-30',
        sleepHours: 7.0,
        sleepConsistency: 92.0,
        zones13: 150.0,
        zones45: 0.0,
        strength: 0.0,
        steps: 7842.0,
        restingHr: 60.0,
        leanMass: 21.5,
      );
      final recent = _inputs(
        '2026-06-30',
        sleepHours: 7.0,
        sleepConsistency: 55.0, // drastically different, must NOT move pace!
        zones13: 150.0,
        zones45: 0.0,
        strength: 0.0,
        steps: 7842.0,
        restingHr: 60.0,
        leanMass: 15.0, // drastically different, must NOT move pace!
      );

      final hs = healthspanOf(base, recent, age: 40, sex: 'm');
      for (final unverified in [Pillar.sleepConsistency, Pillar.leanMass]) {
        final bRes = _resultOf(hs.baseline, unverified);
        final rRes = _resultOf(hs.recent, unverified);
        expect(bRes.verified, isFalse);
        expect(bRes.scored, isFalse);
        expect(bRes.years, isNull);
        expect(bRes.value, isNotNull); // value still displayed!
        expect(rRes.verified, isFalse);
        expect(rRes.scored, isFalse);
        expect(rRes.years, isNull);
        expect(rRes.value, isNotNull);
      }
      // Exactly the 6 verified non-vo2max pillars scored at reference → 0.0 yr,
      // pace 1.0x unaffected by sleepConsistency/leanMass swings.
      expect(hs.scoredPillars, 6);
      expect(hs.offsetYears, 0.0);
      expect(hs.physiologicalAge, 40.0);
      expect(hs.pace, 1.0);
    });
  });

  group('Pure model math, anchors, joint aerobic cap, and clamps', () {
    test('reference level gives exactly 0.0 years for every independently anchored pillar', () {
      final w = _inputs(
        '2026-06-30',
        sleepHours: 7.0,
        zones13: 150.0,
        zones45: 0.0,
        strength: 0.0,
        steps: 7842.0,
        restingHr: 60.0,
      );
      final hs = healthspanOf(w, w, age: 35, sex: 'm');

      expect(_resultOf(hs.baseline, Pillar.sleepHours).years, 0.0);
      expect(_resultOf(hs.baseline, Pillar.zones13).years, 0.0);
      expect(_resultOf(hs.baseline, Pillar.zones45).years, 0.0);
      expect(_resultOf(hs.baseline, Pillar.strength).years, 0.0);
      expect(_resultOf(hs.baseline, Pillar.steps).years, 0.0);
      expect(_resultOf(hs.baseline, Pillar.restingHr).years, 0.0);
      expect(hs.offsetYears, 0.0);
      expect(hs.physiologicalAge, 35.0);
    });

    test('hand-computed offsets match at every published anchor', () {
      // Sleep hours (Yin 2017: ×1.06/h <7h, ×1.13/h >7h, flat outside [4,11]).
      for (final (hrs, expectedHr) in [
        (3.0, 1.191016), // flat below 4h
        (4.0, 1.191016),
        (5.0, 1.1236),
        (6.0, 1.06),
        (7.0, 1.00),
        (8.0, 1.13),
        (9.0, 1.2769),
        (10.0, 1.442897),
        (11.0, 1.63047361),
        (13.0, 1.63047361), // flat above 11h
      ]) {
        final w = _inputs('2026-06-30', sleepHours: hrs);
        final r = _resultOf(
          healthspanOf(w, w, age: 40, sex: 'm').baseline,
          Pillar.sleepHours,
        );
        expect(r.years, closeTo(_handYears(expectedHr, 1.0), 1e-6), reason: '$hrs h');
      }

      // Aerobic Zones 1–3 (Arem 2015: ref 150 → HR_ref = sqrt(0.80 * 0.69)).
      final hrRefAerobic = math.sqrt(0.80 * 0.69);
      for (final (minWk, expectedHr) in [
        (0.0, 1.00),
        (75.0, 0.80),
        (150.0, hrRefAerobic),
        (225.0, 0.69),
        (375.0, 0.63),
        (600.0, 0.61),
        (900.0, 0.61), // plateau
      ]) {
        final w = _inputs('2026-06-30', zones13: minWk, zones45: 0.0);
        final r = _resultOf(
          healthspanOf(w, w, age: 40, sex: 'm').baseline,
          Pillar.zones13,
        );
        expect(
          r.years,
          closeTo(_handYears(expectedHr, hrRefAerobic), 1e-6),
          reason: 'z13=$minWk',
        );
      }

      // Strength (Momma 2022 PMC9209691: 0→1.00, 40→0.83, ≥140→1.00).
      for (final (minWk, expectedHr) in [
        (0.0, 1.00),
        (40.0, 0.83),
        (140.0, 1.00),
        (240.0, 1.00),
      ]) {
        final w = _inputs('2026-06-30', strength: minWk);
        final r = _resultOf(
          healthspanOf(w, w, age: 40, sex: 'm').baseline,
          Pillar.strength,
        );
        expect(r.years, closeTo(_handYears(expectedHr, 1.0), 1e-6), reason: 'str=$minWk');
      }

      // Steps (Paluch 2022: 3553→1.00, 5801→0.60, 7842→0.55 ref, 10901→0.47).
      for (final (steps, expectedHr) in [
        (2000.0, 1.00),
        (3553.0, 1.00),
        (5801.0, 0.60),
        (7842.0, 0.55),
        (10901.0, 0.47),
        (16000.0, 0.47),
      ]) {
        final w = _inputs('2026-06-30', steps: steps);
        final r = _resultOf(
          healthspanOf(w, w, age: 40, sex: 'm').baseline,
          Pillar.steps,
        );
        expect(r.years, closeTo(_handYears(expectedHr, 0.55), 1e-6), reason: 'steps=$steps');
      }

      // Resting HR (Zhang 2016: 1.09 per 10 bpm across [45, 110], ref 60).
      for (final (rhr, expectedHr) in [
        (38.0, math.pow(1.09, -1.5).toDouble()),
        (45.0, math.pow(1.09, -1.5).toDouble()),
        (50.0, math.pow(1.09, -1.0).toDouble()),
        (60.0, 1.00),
        (70.0, 1.09),
        (80.0, 1.1881),
        (110.0, math.pow(1.09, 5.0).toDouble()),
        (125.0, math.pow(1.09, 5.0).toDouble()),
      ]) {
        final w = _inputs('2026-06-30', restingHr: rhr);
        final r = _resultOf(
          healthspanOf(w, w, age: 40, sex: 'm').baseline,
          Pillar.restingHr,
        );
        expect(r.years, closeTo(_handYears(expectedHr, 1.0), 1e-6), reason: 'rhr=$rhr');
      }
    });

    test('zones45 marginal is never positive and zones13 + zones45 equals joint aerobic offset', () {
      final hrRef = math.sqrt(0.80 * 0.69);
      final cases = [
        (0.0, 37.5, 0.80), // ME_13=0, ME_45=75 -> joint 75 -> HR 0.80
        (75.0, 75.0, 0.69), // ME_13=75, ME_45=150 -> joint 225 -> HR 0.69
        (225.0, 75.0, 0.63), // ME_13=225, ME_45=150 -> joint 375 -> HR 0.63
        (375.0, 112.5, 0.61), // ME_13=375, ME_45=225 -> joint 600 -> HR 0.61
        (600.0, 60.0, 0.61), // already at plateau -> marginal 0.0
      ];
      for (final (z13, z45, jointHr) in cases) {
        final w = _inputs('2026-06-30', zones13: z13, zones45: z45);
        final hs = healthspanOf(w, w, age: 40, sex: 'm');
        final r13 = _resultOf(hs.baseline, Pillar.zones13);
        final r45 = _resultOf(hs.baseline, Pillar.zones45);
        expect(r13.scored, isTrue);
        expect(r45.scored, isTrue);
        expect(r45.years!, lessThanOrEqualTo(0.0));
        expect(
          r13.years! + r45.years!,
          closeTo(_handYears(jointHr, hrRef), 1e-6),
        );
      }

      // Mismatched covered days or missing one half → NEITHER scores.
      final mismatched = _inputs(
        '2026-06-30',
        zones13: 150.0,
        zones45: 30.0,
        z13Dates: _dayRange('2026-06-30', 25),
        z45Dates: _dayRange('2026-06-30', 24),
      );
      final hsMis = healthspanOf(mismatched, mismatched, age: 40, sex: 'm');
      expect(_resultOf(hsMis.baseline, Pillar.zones13).scored, isFalse);
      expect(_resultOf(hsMis.baseline, Pillar.zones45).scored, isFalse);
      expect(_resultOf(hsMis.baseline, Pillar.zones13).years, isNull);
      expect(_resultOf(hsMis.baseline, Pillar.zones45).years, isNull);

      // Mismatched imported dates in imported fallback mode → NEITHER scores.
      final importedMis = (
        through: '2026-06-30',
        pillars: {
          Pillar.zones13: (
            value: 150.0,
            nativeDates: const <String>{},
            importedDates: _dayRange('2026-06-30', 25),
            reason: null,
          ),
          Pillar.zones45: (
            value: 30.0,
            nativeDates: const <String>{},
            importedDates: _dayRange('2026-06-30', 24),
            reason: null,
          ),
        },
      );
      final hsImpMis = healthspanOf(importedMis, importedMis, age: 40, sex: 'm');
      expect(_resultOf(hsImpMis.baseline, Pillar.zones13).scored, isFalse);
      expect(_resultOf(hsImpMis.baseline, Pillar.zones45).scored, isFalse);
      expect(_resultOf(hsImpMis.baseline, Pillar.zones13).years, isNull);
      expect(_resultOf(hsImpMis.baseline, Pillar.zones45).years, isNull);
    });

    test('VO2max pillar equals capped kappa*(fitnessAge - age) and flags floor/cap clamp', () {
      const age = 40;
      const vo2 = 58.0;
      final fit = fitnessAge(vo2max: vo2, ageYears: age, sex: 'm').value!;
      final expected = (kHealthspanKappa * (fit.ageYears - age))
          .clamp(-kHealthspanPillarMaxYears, kHealthspanPillarMaxYears)
          .toDouble();

      final w = _inputs('2026-06-30', vo2max: vo2);
      final hs = healthspanOf(w, w, age: age, sex: 'm');
      final r = _resultOf(hs.baseline, Pillar.vo2max);
      expect(r.scored, isTrue);
      expect(r.years, closeTo(expected, 1e-9));
      expect(r.clamped, isFalse);

      // Floor of 18 applies: age 20 with high VO2max → fit.clamped == true.
      final youngHigh = _inputs('2026-06-30', vo2max: 70.0);
      final rYoung = _resultOf(
        healthspanOf(youngHigh, youngHigh, age: 20, sex: 'm').baseline,
        Pillar.vo2max,
      );
      expect(rYoung.scored, isTrue);
      expect(rYoung.clamped, isTrue);
      expect(rYoung.years, closeTo(kHealthspanKappa * (18.0 - 20.0), 1e-9));

      // ±4 yr per-pillar cap applies for extreme VO2max delta.
      final extremeLow = _inputs('2026-06-30', vo2max: 15.0);
      final rLow = _resultOf(
        healthspanOf(extremeLow, extremeLow, age: 30, sex: 'm').baseline,
        Pillar.vo2max,
      );
      expect(rLow.scored, isTrue);
      expect(rLow.years, 4.0);
      expect(rLow.clamped, isTrue);

      // Missing sex abstains.
      final noSex = _resultOf(
        healthspanOf(w, w, age: 40, sex: null).baseline,
        Pillar.vo2max,
      );
      expect(noSex.scored, isFalse);
      expect(noSex.years, isNull);
    });

    test('total offset clamps at ±12 years', () {
      // Push all 7 verified pillars strongly positive:
      // sleepHours 11h (+2.67), zones13 0 (+1.62), zones45 0 (0),
      // strength 0 (0), steps 3553 (+3.26), vo2max 15 (+4.0 clamped),
      // restingHr 110 (+2.35) => raw sum ~ +13.90 -> clamped to +12.0!
      final worst = _inputs(
        '2026-06-30',
        sleepHours: 11.0,
        zones13: 0.0,
        zones45: 0.0,
        strength: 0.0,
        steps: 3553.0,
        vo2max: 15.0,
        restingHr: 110.0,
      );
      final hs = healthspanOf(worst, worst, age: 35, sex: 'm');
      expect(hs.scoredPillars, 7);
      expect(hs.offsetYears, 12.0);
      expect(hs.physiologicalAge, 47.0);
    });

    test('gating: missing age, <5 pillars, or missing group abstains honestly', () {
      final full = _inputs(
        '2026-06-30',
        sleepHours: 7.0,
        zones13: 150.0,
        zones45: 30.0,
        strength: 40.0,
        steps: 8000.0,
        vo2max: 48.0,
        restingHr: 58.0,
      );

      // Missing / out-of-range age
      for (final badAge in [null, 17, 111]) {
        final hs = healthspanOf(full, full, age: badAge, sex: 'm');
        expect(hs.physiologicalAge, isNull);
        expect(hs.offsetYears, isNull);
        expect(hs.pace, isNull);
        expect(hs.ageReason, isNotNull);
      }

      // Only 4 verified pillars -> abstains on BOTH Ryme Age and Pace of Aging
      final fourPillars = _inputs(
        '2026-06-30',
        sleepHours: 7.0,
        zones13: 150.0,
        zones45: 30.0,
        restingHr: 58.0,
      );
      final hs4 = healthspanOf(fourPillars, fourPillars, age: 40, sex: 'm');
      expect(hs4.scoredPillars, 4);
      expect(hs4.physiologicalAge, isNull);
      expect(hs4.ageReason, 'Need at least 5 scored pillars (have 4)');
      expect(hs4.pace, isNull);

      // 5 verified pillars covering all 3 groups (Sleep, Strain, Fitness) ->
      // scores BOTH Physiological Age and Pace of Aging!
      final fivePillars = _inputs(
        '2026-06-30',
        sleepHours: 7.0,
        zones13: 150.0,
        zones45: 30.0,
        strength: 40.0,
        restingHr: 58.0,
      );
      final hs5 = healthspanOf(fivePillars, fivePillars, age: 40, sex: 'm');
      expect(hs5.scoredPillars, 5);
      expect(hs5.physiologicalAge, isNotNull);
      expect(hs5.ageReason, isNull);
      expect(hs5.pace, 1.0);

      // 6 verified pillars but missing Sleep group (zones13, zones45, strength,
      // steps, vo2max, restingHr = 6 pillars, 0 in Sleep)
      final noSleep = _inputs(
        '2026-06-30',
        zones13: 150.0,
        zones45: 30.0,
        strength: 40.0,
        steps: 8000.0,
        vo2max: 48.0,
        restingHr: 58.0,
      );
      final hsNoSleep = healthspanOf(noSleep, noSleep, age: 40, sex: 'm');
      expect(hsNoSleep.scoredPillars, 6);
      expect(hsNoSleep.physiologicalAge, isNull);
      expect(hsNoSleep.ageReason, contains('Sleep'));

      // 5 verified pillars but missing Fitness group (sleepHours + 4 strain = 5,
      // even if optional leanMass is entered) -> MUST still abstain!
      final noFitness = _inputs(
        '2026-06-30',
        sleepHours: 7.0,
        zones13: 150.0,
        zones45: 30.0,
        strength: 40.0,
        steps: 8000.0,
        leanMass: 20.0,
      );
      final hsNoFit = healthspanOf(noFitness, noFitness, age: 40, sex: 'm');
      expect(hsNoFit.scoredPillars, 5);
      expect(hsNoFit.physiologicalAge, isNull);
      expect(hsNoFit.ageReason, contains('Fitness'));
    });

    test('RHR scale switches suppress Pace even with five other matched pillars', () {
      HealthspanInputs window(String day, {required bool imported}) {
        final input = _inputs(day, sleepHours: 7, zones13: 150, zones45: 30,
            strength: 40, steps: 8500, restingHr: 58);
        if (imported) {
          input.pillars[Pillar.restingHr] = (
            value: 60, nativeDates: const <String>{},
            importedDates: _dayRange(day, 30), reason: null,
          );
        }
        return input;
      }
      final band = window('2026-06-30', imported: false);
      final whoop = window('2026-06-30', imported: true);
      final prior = window('2026-06-23', imported: true);
      expect(healthspanOf(band, whoop, age: 40, sex: 'm').pace, isNull);
      final current = healthspanOf(band, band, age: 40, sex: 'm',
          priorBaseline: prior, priorRecent: prior);
      expect(current.pace, 1);
      expect(current.previousPace, isNull);
    });

    test('pace uses matched intersection, hits -1/1/3, flags clipping, and guards prior week', () {
      // Center: identical 30d and 180d -> 1.0x, not clamped.
      // Extra baseline-only VO2max must NOT distort Pace!
      final baseWithVo2 = _inputs(
        '2026-06-30',
        sleepHours: 7.0,
        zones13: 150.0,
        zones45: 0.0,
        strength: 0.0,
        steps: 7842.0,
        vo2max: 65.0, // large negative offset only in baseline
        restingHr: 60.0,
      );
      final recentNoVo2 = _inputs(
        '2026-06-30',
        sleepHours: 7.0,
        zones13: 150.0,
        zones45: 0.0,
        strength: 0.0,
        steps: 7842.0,
        restingHr: 60.0,
      );
      final center = healthspanOf(baseWithVo2, recentNoVo2, age: 40, sex: 'm');
      expect(center.pace, 1.0);
      expect(center.paceClamped, isFalse);

      // Faster clipped (> 3.0x): baseline healthy, recent poor -> a30 - a180 > +2.0
      final good = _inputs(
        '2026-06-30',
        sleepHours: 7.0,
        zones13: 400.0,
        zones45: 60.0,
        strength: 40.0,
        steps: 10901.0,
        restingHr: 50.0,
      );
      final poor = _inputs(
        '2026-06-30',
        sleepHours: 10.0,
        zones13: 0.0,
        zones45: 0.0,
        strength: 0.0,
        steps: 3553.0,
        restingHr: 90.0,
      );
      final fast = healthspanOf(good, poor, age: 40, sex: 'm');
      expect(fast.pace, 3.0);
      expect(fast.paceClamped, isTrue);

      // Slower clipped (< -1.0x): baseline poor, recent healthy -> a30 - a180 < -2.0
      final slow = healthspanOf(poor, good, age: 40, sex: 'm');
      expect(slow.pace, -1.0);
      expect(slow.paceClamped, isTrue);

      // Exact unclipped endpoints (-1.0x and +3.0x) using exact step/sleep delta:
      // Find a sleep delta that shifts by exactly +2.000 years:
      // 0.5 * ln(1.13^(h-7)) / 0.09165 = 2.0 => h - 7 = 4 * 0.09165 / ln(1.13) = 2.999567...
      final hPlus2 = 7.0 + 4.0 * fitnessGompertzSlope / math.log(1.13);
      final refWin = _inputs(
        '2026-06-30',
        sleepHours: 7.0,
        zones13: 150.0,
        zones45: 0.0,
        strength: 0.0,
        steps: 7842.0,
        restingHr: 60.0,
      );
      final plus2Win = _inputs(
        '2026-06-30',
        sleepHours: hPlus2,
        zones13: 150.0,
        zones45: 0.0,
        strength: 0.0,
        steps: 7842.0,
        restingHr: 60.0,
      );
      final exactMax = healthspanOf(refWin, plus2Win, age: 40, sex: 'm');
      expect(exactMax.pace, closeTo(3.0, 1e-6));
      expect(exactMax.paceClamped, isFalse);

      final exactMin = healthspanOf(plus2Win, refWin, age: 40, sex: 'm');
      expect(exactMin.pace, closeTo(-1.0, 1e-6));
      expect(exactMin.paceClamped, isFalse);

      // Matched prior week produces previousPace; mismatched pillar set returns null!
      final priorBaseSame = _inputs(
        '2026-06-23',
        sleepHours: 7.0,
        zones13: 150.0,
        zones45: 0.0,
        strength: 0.0,
        steps: 7842.0,
        restingHr: 60.0,
      );
      final priorRecentSame = _inputs(
        '2026-06-23',
        sleepHours: 8.0, // slower or faster delta
        zones13: 150.0,
        zones45: 0.0,
        strength: 0.0,
        steps: 7842.0,
        restingHr: 60.0,
      );
      final withMatchedPrior = healthspanOf(
        refWin,
        refWin,
        age: 40,
        sex: 'm',
        priorBaseline: priorBaseSame,
        priorRecent: priorRecentSame,
      );
      expect(withMatchedPrior.previousPace, isNotNull);
      expect(withMatchedPrior.previousPace!, greaterThan(1.0));
      expect(
        HealthspanCopy.paceDirectionText(
          pace: withMatchedPrior.pace,
          previousPace: withMatchedPrior.previousPace,
        ),
        HealthspanCopy.paceSlowerVsLastWeek,
      );

      // Prior week missing `strength` -> different intersection -> previousPace null!
      final priorMismatched = _inputs(
        '2026-06-23',
        sleepHours: 8.0,
        zones13: 150.0,
        zones45: 0.0,
        steps: 7842.0,
        restingHr: 60.0,
      );
      final withMismatchedPrior = healthspanOf(
        refWin,
        refWin,
        age: 40,
        sex: 'm',
        priorBaseline: priorMismatched,
        priorRecent: priorMismatched,
      );
      expect(withMismatchedPrior.previousPace, isNull);
    });
  });

  group('DB reader, day gates, DST invariance, imports, lean mass & cache', () {
    late Directory tmpDir;
    late PathProviderPlatform prevPaths;

    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      prevPaths = PathProviderPlatform.instance;
    });

    setUp(() async {
      ResetGate.resetForTest();
      clearHealthspanCache();
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      await Prefs.reload();
      tmpDir = Directory.systemTemp.createTempSync('ryme_healthspan_test_');
      PathProviderPlatform.instance = _TestPaths(tmpDir.path);
      await LocalDb.close();
      LocalDb.dbName = p.join(tmpDir.path, 'ryme_healthspan_test.db');
      await LocalDb.instance;
    });

    tearDown(() async {
      clearHealthspanCache();
      ResetGate.resetForTest();
      await LocalDb.close();
      PathProviderPlatform.instance = prevPaths;
      try {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    const profile = Profile(
      ageYears: 38,
      sex: 'm',
      heightCm: 180.0,
      weightKg: 78.0,
    );

    test('20 valid days is not enough for 180-day baseline and 21 is', () async {
      const through = '2026-06-30';
      for (var i = 0; i < 20; i++) {
        await _seedNativeDay(dayLabelBefore(through, i)!);
      }

      final hs20 = await readHealthspan(profile: profile, through: through);
      expect(hs20.scoredPillars, 0);
      expect(hs20.physiologicalAge, isNull);
      expect(_resultOf(hs20.baseline, Pillar.sleepHours).value, isNull);
      expect(_resultOf(hs20.baseline, Pillar.sleepHours).validDays, 20);
      // 20 days IS ≥ 10 for the 30-day recent window!
      expect(_resultOf(hs20.recent, Pillar.sleepHours).value, closeTo(7.0, 1e-6));

      // Add the 21st day -> all 6 non-vo2max verified pillars now score!
      await _seedNativeDay(dayLabelBefore(through, 20)!);
      final hs21 = await readHealthspan(profile: profile, through: through);
      expect(hs21.scoredPillars, 6);
      expect(hs21.physiologicalAge, isNotNull);
      expect(hs21.pace, 1.0);
      expect(hs21.nativeDays, 21);
      expect(hs21.importedDays, 0);
    });

    test('wear gate (<600 min) excludes day from zones, strength, and steps', () async {
      const through = '2026-06-30';
      // 20 full-wear days + 1 low-wear day (300 min)
      for (var i = 0; i < 20; i++) {
        await _seedNativeDay(dayLabelBefore(through, i)!, wornMin: 1200.0);
      }
      await _seedNativeDay(dayLabelBefore(through, 20)!, wornMin: 300.0);

      final hs = await readHealthspan(profile: profile, through: through);
      // Sleep & RHR don't require 600m daytime wear -> 21 valid days!
      expect(_resultOf(hs.baseline, Pillar.sleepHours).scored, isTrue);
      expect(_resultOf(hs.baseline, Pillar.restingHr).scored, isTrue);
      // Zones, strength, steps DO require >= 600m wear -> only 20 -> abstains!
      expect(_resultOf(hs.baseline, Pillar.zones13).scored, isFalse);
      expect(_resultOf(hs.baseline, Pillar.zones45).scored, isFalse);
      expect(_resultOf(hs.baseline, Pillar.strength).scored, isFalse);
      expect(_resultOf(hs.baseline, Pillar.steps).scored, isFalse);
    });

    test('DST week does not change weekly zone or strength minutes', () async {
      // Compare 21 days spanning US spring-forward (2026-03-08) vs 21 ordinary
      // July days with identical daily zone minutes and 10 min/day strength.
      const dstThrough = '2026-03-18';
      const stdThrough = '2026-07-25';

      for (final anchor in [dstThrough, stdThrough]) {
        for (var i = 0; i < 21; i++) {
          final day = dayLabelBefore(anchor, i)!;
          await _seedNativeDay(
            day,
            zones: const [12, 8, 5, 3, 2], // z13=25/d -> 175/wk, z45=5/d -> 35/wk
          );
          final s = localDayStartSec(day)! + 10 * 3600;
          await _insertStrengthSession(
            id: 'str_${anchor}_$i',
            startTs: s,
            endTs: s + 600, // 10 min/day -> 70 min/wk
          );
          // Overlapping 5-minute duplicate on the same day must count once!
          await _insertStrengthSession(
            id: 'str_dup_${anchor}_$i',
            startTs: s + 180,
            endTs: s + 480,
          );
        }
      }

      final dstHs = await readHealthspan(profile: profile, through: dstThrough);
      final stdHs = await readHealthspan(profile: profile, through: stdThrough);

      expect(
        _resultOf(dstHs.baseline, Pillar.zones13).value,
        closeTo(175.0, 1e-6),
      );
      expect(
        _resultOf(dstHs.baseline, Pillar.zones13).value,
        closeTo(_resultOf(stdHs.baseline, Pillar.zones13).value!, 1e-6),
      );
      expect(
        _resultOf(dstHs.baseline, Pillar.zones45).value,
        closeTo(35.0, 1e-6),
      );
      expect(
        _resultOf(dstHs.baseline, Pillar.zones45).value,
        closeTo(_resultOf(stdHs.baseline, Pillar.zones45).value!, 1e-6),
      );
      expect(
        _resultOf(dstHs.baseline, Pillar.strength).value,
        closeTo(70.0, 1e-6),
      );
      expect(
        _resultOf(dstHs.baseline, Pillar.strength).value,
        closeTo(_resultOf(stdHs.baseline, Pillar.strength).value!, 1e-6),
      );
    });

    test('imported-day counts are reported and native priority deduplicates overlaps', () async {
      const through = '2026-06-30';
      // 15 native days + 10 WHOOP-only days (6 of them earlier, 4 overlapping native)
      for (var i = 0; i < 15; i++) {
        await _seedNativeDay(
          dayLabelBefore(through, i)!,
          tstMin: 420.0, // 7h
          steps: 8000.0,
          rhr: 58.0,
        );
      }
      final guard = (
        generation: ResetGate.generation,
        identity: await LocalDb.storeIdentity(),
      );
      final refRows = <Map<String, Object?>>[
        // 4 overlapping with native days (must NOT count as importedDays!)
        for (var i = 0; i < 4; i++)
          {
            'date': dayLabelBefore(through, i)!,
            'json': jsonEncode({
              'asleepMin': 300.0, // ignored on overlap because native wins
              'rhr': 75.0,
              'steps': 2000.0,
            }),
            'channel': 'api',
            'updated_at': 1000,
          },
        // 6 WHOOP-only days (days 15..20 -> total sleep nights = 15 + 6 = 21!)
        for (var i = 15; i < 21; i++)
          {
            'date': dayLabelBefore(through, i)!,
            'json': jsonEncode({
              'asleepMin': 480.0, // 8h
              'rhr': 72.0, // tracked in importedDays only, NOT native RHR
              'steps': 15000.0, // tracked in importedDays only, NOT native steps
            }),
            'channel': 'api',
            'updated_at': 1000,
          },
      ];
      await LocalDb.putRymeWhoopRef(refRows, guard: guard);

      final hs = await readHealthspan(profile: profile, through: through);
      expect(hs.nativeDays, 15);
      expect(hs.importedDays, 6);

      // Sleep hours combines 15 native (7h) + 6 imported (8h) = 21 valid nights!
      final sleepRes = _resultOf(hs.baseline, Pillar.sleepHours);
      expect(sleepRes.validDays, 21);
      expect(sleepRes.importedDays, 6);
      expect(sleepRes.scored, isTrue);
      expect(sleepRes.value, closeTo((15 * 7.0 + 6 * 8.0) / 21.0, 1e-6));

      // Steps & RHR stay native-only (15 < 21 -> unscored) while reporting 6 imported days.
      final stepsRes = _resultOf(hs.baseline, Pillar.steps);
      expect(stepsRes.validDays, 15);
      expect(stepsRes.importedDays, 6);
      expect(stepsRes.scored, isFalse);
      expect(stepsRes.value, isNull);

      final rhrRes = _resultOf(hs.baseline, Pillar.restingHr);
      expect(rhrRes.validDays, 15);
      expect(rhrRes.importedDays, 6);
      expect(rhrRes.scored, isFalse);
    });

    test('VO2max endpoint honesty, carried-load/private exclusion, and SRI via hypnograms', () async {
      const through = '2026-06-30';
      for (var i = 0; i < 21; i++) {
        await _seedNativeDay(
          dayLabelBefore(through, i)!,
          withHypnogram: true,
        );
      }
      // Mark pre-guard cursor done so our seeded post-guard run estimates stay.
      await LocalDb.clearPreGuardVo2maxEstimates();

      // 3 valid runs 45–50 days ago (inside 90d baseline, OUTSIDE 30d recent!)
      for (var i = 0; i < 3; i++) {
        final d = dayLabelBefore(through, 45 + i)!;
        await _insertRunVo2Session(
          id: 'run_$i',
          startTs: localDayStartSec(d)! + 8 * 3600,
          vo2max: 50.0 + i, // median = 51.0
        );
      }
      // 1 private run and 1 carried-load ruck inside 30d -> MUST be ignored!
      await _insertRunVo2Session(
        id: 'run_priv',
        startTs: localDayStartSec(dayLabelBefore(through, 5)!)! + 8 * 3600,
        vo2max: 70.0,
        privateFlag: 1,
      );
      await _insertRunVo2Session(
        id: 'run_ruck',
        startTs: localDayStartSec(dayLabelBefore(through, 4)!)! + 8 * 3600,
        vo2max: 25.0,
        loadKg: 15.0,
      );

      final hs = await readHealthspan(profile: profile, through: through);
      // Baseline VO2max scores from the 3 valid 90d runs (median 51.0).
      final baseVo2 = _resultOf(hs.baseline, Pillar.vo2max);
      expect(baseVo2.scored, isTrue);
      expect(baseVo2.value, closeTo(51.0, 1e-6));

      // Recent (30d) VO2max is NULL — never copied from the 90d standing value!
      final recentVo2 = _resultOf(hs.recent, Pillar.vo2max);
      expect(recentVo2.value, isNull);
      expect(recentVo2.scored, isFalse);

      // Sleep consistency computes real Phillips SRI from hypnograms, stays unverified.
      final sri = _resultOf(hs.baseline, Pillar.sleepConsistency);
      expect(sri.value, isNotNull);
      expect(sri.value!, greaterThan(50.0));
      expect(sri.verified, isFalse);
      expect(sri.scored, isFalse);
      expect(sri.years, isNull);
    });

    test('saveLeanMass rejects future dates and invalid kg, persists valid entry, and never fabricates 30d trend', () async {
      final fixedNow = DateTime(2026, 6, 30, 14, 0);

      // Reject future date
      expect(
        await saveLeanMass(kg: 62.0, measuredDay: '2026-07-01', now: fixedNow),
        isFalse,
      );
      expect(readSavedLeanMass(), isNull);

      // Reject non-positive kg and malformed date
      expect(
        await saveLeanMass(kg: 0.0, measuredDay: '2026-06-20', now: fixedNow),
        isFalse,
      );
      expect(
        await saveLeanMass(kg: -5.0, measuredDay: '2026-06-20', now: fixedNow),
        isFalse,
      );
      expect(
        await saveLeanMass(kg: 60.0, measuredDay: 'not-a-date', now: fixedNow),
        isFalse,
      );

      // Save entry 45 days before 2026-06-30 (inside 180d, outside 30d)
      final day45 = dayLabelBefore('2026-06-30', 45)!;
      expect(
        await saveLeanMass(kg: 64.8, measuredDay: day45, now: fixedNow),
        isTrue,
      );
      expect(readSavedLeanMass(), (kg: 64.8, day: day45));

      final hs = await readHealthspan(profile: profile, through: '2026-06-30');
      // 64.8 / (1.80^2) = 20.0 kg/m² in baseline, NULL in 30d recent (no fake trend!)
      final baseLm = _resultOf(hs.baseline, Pillar.leanMass);
      final recentLm = _resultOf(hs.recent, Pillar.leanMass);
      expect(baseLm.value, closeTo(20.0, 1e-6));
      expect(baseLm.verified, isFalse);
      expect(baseLm.scored, isFalse);
      expect(recentLm.value, isNull);

      // Reading through a date BEFORE measuredDay ignores the future-relative entry!
      final hsBefore = await readHealthspan(
        profile: profile,
        through: dayLabelBefore(day45, 1)!,
      );
      expect(_resultOf(hsBefore.baseline, Pillar.leanMass).value, isNull);

      // Clear entry with kg: null
      expect(
        await saveLeanMass(kg: null, measuredDay: day45, now: fixedNow),
        isTrue,
      );
      expect(readSavedLeanMass(), isNull);
    });

    test('cache honors deriveRevision and cancellation without poisoning cache', () async {
      const through = '2026-06-30';
      for (var i = 0; i < 21; i++) {
        await _seedNativeDay(dayLabelBefore(through, i)!);
      }

      // Cancelled read returns empty and does NOT poison cache.
      final cancelled = await readHealthspan(
        profile: profile,
        through: through,
        deriveRevision: 1,
        cancelled: () => true,
      );
      expect(cancelled.physiologicalAge, isNull);
      expect(cancelled.ageReason, 'Cancelled');

      // Real read succeeds and populates cache.
      final first = await readHealthspan(
        profile: profile,
        through: through,
        deriveRevision: 1,
      );
      expect(first.physiologicalAge, isNotNull);

      // Same (through, deriveRevision) returns identical cached instance.
      final second = await readHealthspan(
        profile: profile,
        through: through,
        deriveRevision: 1,
      );
      expect(identical(first, second), isTrue);

      // Bumped deriveRevision bypasses cache and recomputes cleanly.
      final third = await readHealthspan(
        profile: profile,
        through: through,
        deriveRevision: 2,
      );
      expect(identical(first, third), isFalse);
      expect(third.physiologicalAge, first.physiologicalAge);
    });

    test('pure WHOOP ZIP import unlocks 5 verified pillars, Ryme Age, Pace, and prior Pace', () async {
      const through = '2026-06-30';
      final guard = (
        generation: ResetGate.generation,
        identity: await LocalDb.storeIdentity(),
      );
      // 35 days of WHOOP ZIP data (0 native days):
      // - asleepMin: 420m (7.0h)
      // - rhr: 54 bpm
      // - workoutsZonesImported: true, alternating workout & rest days
      //   even days: z13=30, z45=10; odd days: z13=0, z45=0
      // - strength session: 20 min every 3rd day
      final refRows = <Map<String, Object?>>[];
      var sumZ13 = 0.0;
      var sumZ45 = 0.0;
      for (var i = 0; i < 35; i++) {
        final day = dayLabelBefore(through, i)!;
        final z13 = i.isEven ? 30.0 : 0.0;
        final z45 = i.isEven ? 10.0 : 0.0;
        sumZ13 += z13;
        sumZ45 += z45;
        refRows.add({
          'date': day,
          'json': jsonEncode({
            'asleepMin': 420.0,
            'rhr': 54.0,
            'workoutsZonesImported': true,
            'zone13Min': z13,
            'zone45Min': z45,
          }),
          'channel': 'zip',
          'updated_at': 2000,
        });
        if (i % 3 == 0) {
          final s = localDayStartSec(day)! + 17 * 3600;
          await _insertStrengthSession(
            id: 'whoop_str_$i',
            startTs: s,
            endTs: s + 1200,
            source: 'whoop_export',
          );
        }
      }
      await LocalDb.putRymeWhoopRef(refRows, guard: guard);

      final hs = await readHealthspan(profile: profile, through: through);
      expect(hs.nativeDays, 0);
      expect(hs.importedDays, 35);
      expect(hs.scoredPillars, 5);
      expect(hs.physiologicalAge, isNotNull);
      expect(hs.offsetYears, isNotNull);
      expect(hs.ageReason, isNull);
      expect(hs.pace, isNotNull);
      expect(hs.previousPace, isNotNull);

      final rhr = _resultOf(hs.baseline, Pillar.restingHr);
      expect(rhr.scored, isTrue);
      expect(rhr.value, closeTo(54.0, 1e-6));
      expect(rhr.validDays, 35);
      expect(rhr.importedDays, 35);

      final z13 = _resultOf(hs.baseline, Pillar.zones13);
      final z45 = _resultOf(hs.baseline, Pillar.zones45);
      expect(z13.scored, isTrue);
      expect(z45.scored, isTrue);
      expect(z13.value, closeTo(7.0 * sumZ13 / 35.0, 1e-6));
      expect(z45.value, closeTo(7.0 * sumZ45 / 35.0, 1e-6));
      expect(z13.validDays, 35);
      expect(z13.importedDays, 35);
      expect(z45.validDays, 35);
      expect(z45.importedDays, 35);

      expect(_resultOf(hs.baseline, Pillar.sleepHours).scored, isTrue);
      expect(_resultOf(hs.baseline, Pillar.strength).scored, isTrue);

      // Display-only and native-only pillars stay honestly unscored.
      expect(_resultOf(hs.baseline, Pillar.sleepConsistency).verified, isFalse);
      expect(_resultOf(hs.baseline, Pillar.sleepConsistency).scored, isFalse);
      expect(_resultOf(hs.baseline, Pillar.leanMass).verified, isFalse);
      expect(_resultOf(hs.baseline, Pillar.leanMass).scored, isFalse);
      expect(_resultOf(hs.baseline, Pillar.steps).scored, isFalse);
      expect(_resultOf(hs.baseline, Pillar.vo2max).scored, isFalse);
    });

    test('cycles-only WHOOP export without workoutsZonesImported abstains on HR zones', () async {
      const through = '2026-06-30';
      final guard = (
        generation: ResetGate.generation,
        identity: await LocalDb.storeIdentity(),
      );
      final refRows = <Map<String, Object?>>[
        for (var i = 0; i < 30; i++)
          {
            'date': dayLabelBefore(through, i)!,
            'json': jsonEncode({
              'asleepMin': 420.0,
              'rhr': 56.0,
              // Even if numeric fields were somehow present, flag is absent/false!
              if (i.isEven) 'workoutsZonesImported': false,
              'zone13Min': 25.0,
              'zone45Min': 10.0,
            }),
            'channel': 'zip',
            'updated_at': 2000,
          },
      ];
      await LocalDb.putRymeWhoopRef(refRows, guard: guard);

      final hs = await readHealthspan(profile: profile, through: through);
      // Only sleepHours, strength, and restingHr score (3 < 5 -> Age abstains).
      expect(_resultOf(hs.baseline, Pillar.sleepHours).scored, isTrue);
      expect(_resultOf(hs.baseline, Pillar.strength).scored, isTrue);
      expect(_resultOf(hs.baseline, Pillar.restingHr).scored, isTrue);
      expect(_resultOf(hs.baseline, Pillar.zones13).scored, isFalse);
      expect(_resultOf(hs.baseline, Pillar.zones45).scored, isFalse);
      expect(_resultOf(hs.baseline, Pillar.zones13).value, isNull);
      expect(_resultOf(hs.baseline, Pillar.zones45).value, isNull);
      expect(hs.scoredPillars, 3);
      expect(hs.physiologicalAge, isNull);
      expect(hs.ageReason, 'Need at least 5 scored pillars (have 3)');
    });

    test('incomplete or negative imported zone rows are excluded without breaking joint invariant', () async {
      const through = '2026-06-30';
      final guard = (
        generation: ResetGate.generation,
        identity: await LocalDb.storeIdentity(),
      );
      final refRows = <Map<String, Object?>>[
        // 20 valid rows + 5 malformed rows -> only 20 valid (< 21 -> abstains)
        for (var i = 0; i < 20; i++)
          {
            'date': dayLabelBefore(through, i)!,
            'json': jsonEncode({
              'asleepMin': 420.0,
              'rhr': 56.0,
              'workoutsZonesImported': true,
              'zone13Min': 20.0,
              'zone45Min': 5.0,
            }),
            'channel': 'zip',
            'updated_at': 2000,
          },
        // Missing zone45Min
        {
          'date': dayLabelBefore(through, 20)!,
          'json': jsonEncode({
            'asleepMin': 420.0,
            'rhr': 56.0,
            'workoutsZonesImported': true,
            'zone13Min': 20.0,
          }),
          'channel': 'zip',
          'updated_at': 2000,
        },
        // Negative zone13Min
        {
          'date': dayLabelBefore(through, 21)!,
          'json': jsonEncode({
            'asleepMin': 420.0,
            'rhr': 56.0,
            'workoutsZonesImported': true,
            'zone13Min': -5.0,
            'zone45Min': 5.0,
          }),
          'channel': 'zip',
          'updated_at': 2000,
        },
      ];
      await LocalDb.putRymeWhoopRef(refRows, guard: guard);

      final hs = await readHealthspan(profile: profile, through: through);
      expect(_resultOf(hs.baseline, Pillar.zones13).scored, isFalse);
      expect(_resultOf(hs.baseline, Pillar.zones45).scored, isFalse);
      expect(_resultOf(hs.baseline, Pillar.zones13).reason, contains('20 imported'));
    });

    test('native takeover at 21 native days replaces WHOOP RHR and HR zones without scale mixing', () async {
      const through = '2026-06-30';
      final guard = (
        generation: ResetGate.generation,
        identity: await LocalDb.storeIdentity(),
      );
      // Seed 35 WHOOP days (distinct scale: RHR 72 bpm, z13=10/d->70/wk, z45=2/d->14/wk).
      final refRows = <Map<String, Object?>>[
        for (var i = 0; i < 35; i++)
          {
            'date': dayLabelBefore(through, i)!,
            'json': jsonEncode({
              'asleepMin': 420.0,
              'rhr': 72.0,
              'workoutsZonesImported': true,
              'zone13Min': 10.0,
              'zone45Min': 2.0,
            }),
            'channel': 'zip',
            'updated_at': 2000,
          },
      ];
      await LocalDb.putRymeWhoopRef(refRows, guard: guard);

      // Seed 20 native days (distinct scale: RHR 50 bpm, z13=30/d->210/wk, z45=8/d->56/wk).
      for (var i = 0; i < 20; i++) {
        await _seedNativeDay(
          dayLabelBefore(through, i)!,
          rhr: 50.0,
          zones: const [10, 10, 10, 4, 4],
        );
      }

      final hs20 = await readHealthspan(profile: profile, through: through);
      // Baseline (< 21 native) stays strictly on WHOOP scale (zero native mixed in!).
      expect(hs20.nativeDays, 20);
      expect(hs20.importedDays, 15); // 35 - 20 overlapping native days
      final rhr20 = _resultOf(hs20.baseline, Pillar.restingHr);
      expect(rhr20.scored, isTrue);
      expect(rhr20.value, closeTo(72.0, 1e-6));
      expect(rhr20.validDays, 35);
      expect(rhr20.importedDays, 35);
      final z13_20 = _resultOf(hs20.baseline, Pillar.zones13);
      final z45_20 = _resultOf(hs20.baseline, Pillar.zones45);
      expect(z13_20.value, closeTo(70.0, 1e-6));
      expect(z45_20.value, closeTo(14.0, 1e-6));
      expect(z13_20.validDays, 35);
      // 30-day recent already has 20 native days (>= 10), so recent is native while
      // baseline is WHOOP -> Pace MUST abstain rather than diff incompatible scales!
      expect(_resultOf(hs20.recent, Pillar.restingHr).value, closeTo(50.0, 1e-6));
      expect(hs20.pace, isNull);

      // Add the 21st native day -> pure native takeover!
      await _seedNativeDay(
        dayLabelBefore(through, 20)!,
        rhr: 50.0,
        zones: const [10, 10, 10, 4, 4],
      );

      final hs21 = await readHealthspan(profile: profile, through: through);
      final rhr21 = _resultOf(hs21.baseline, Pillar.restingHr);
      expect(rhr21.scored, isTrue);
      expect(rhr21.value, closeTo(50.0, 1e-6));
      expect(rhr21.validDays, 21);
      expect(rhr21.importedDays, 14); // 35 - 21 native days
      final z13_21 = _resultOf(hs21.baseline, Pillar.zones13);
      final z45_21 = _resultOf(hs21.baseline, Pillar.zones45);
      expect(z13_21.value, closeTo(210.0, 1e-6));
      expect(z45_21.value, closeTo(56.0, 1e-6));
      expect(z13_21.validDays, 21);
      expect(z13_21.importedDays, 14);
      // Both baseline and recent are now on the pure native scale -> Pace resumes!
      expect(hs21.pace, 1.0);
    });

    test('cache invalidates immediately after WHOOP ZIP import and sparse zone merge', () async {
      const through = '2026-06-30';
      final guard = (
        generation: ResetGate.generation,
        identity: await LocalDb.storeIdentity(),
      );

      // 1. Cold empty DB read (cached).
      final hsEmpty = await readHealthspan(
        profile: profile,
        through: through,
        deriveRevision: 1,
      );
      expect(hsEmpty.scoredPillars, 0);
      expect(hsEmpty.physiologicalAge, isNull);

      // 2. Import cycles-only WHOOP rows (same deriveRevision -> fingerprint must invalidate!).
      await LocalDb.putRymeWhoopRef(
        [
          for (var i = 0; i < 25; i++)
            {
              'date': dayLabelBefore(through, i)!,
              'json': jsonEncode({'asleepMin': 420.0, 'rhr': 58.0}),
              'channel': 'zip',
              'updated_at': 5000,
            },
        ],
        guard: guard,
      );
      final hsCycles = await readHealthspan(
        profile: profile,
        through: through,
        deriveRevision: 1,
      );
      expect(hsCycles.scoredPillars, 3);
      expect(_resultOf(hsCycles.baseline, Pillar.restingHr).scored, isTrue);
      expect(_resultOf(hsCycles.baseline, Pillar.zones13).scored, isFalse);

      // 3. Sparse-merge workout HR zones into those SAME rows with IDENTICAL updated_at!
      await LocalDb.putRymeWhoopRef(
        [
          for (var i = 0; i < 25; i++)
            {
              'date': dayLabelBefore(through, i)!,
              'json': jsonEncode({
                'workoutsZonesImported': true,
                'zone13Min': 22.0,
                'zone45Min': 6.0,
              }),
              'channel': 'zip',
              'updated_at': 5000,
            },
        ],
        guard: guard,
      );
      final hsWithZones = await readHealthspan(
        profile: profile,
        through: through,
        deriveRevision: 1,
      );
      expect(hsWithZones.scoredPillars, 5);
      expect(hsWithZones.physiologicalAge, isNotNull);
      expect(_resultOf(hsWithZones.baseline, Pillar.zones13).scored, isTrue);
      expect(_resultOf(hsWithZones.baseline, Pillar.zones45).scored, isTrue);
      // Replacing a reference can keep both the stamp and JSON length.
      await LocalDb.putRymeWhoopRef([
        for (var i = 0; i < 25; i++)
          {
            'date': dayLabelBefore(through, i)!,
            'json': jsonEncode({'rhr': 62.0}),
            'channel': 'zip',
            'updated_at': 5000,
          },
      ], guard: guard);
      final corrected = await readHealthspan(
        profile: profile, through: through, deriveRevision: 1,
      );
      expect(_resultOf(corrected.baseline, Pillar.restingHr).value, 62);
    });

    test('unrelated imported resting HR cannot supply the WHOOP fallback', () async {
      const through = '2026-06-30';
      for (var i = 0; i < 25; i++) {
        final day = dayLabelBefore(through, i)!;
        await LocalDb.putDayResult(
          dayId: day, algoVersion: kAlgoVersion, source: 'other_export',
          payloadJson: jsonEncode({'date': day, 'source': 'other_export'}),
          windowJson: '{}', rhr: 57, series: const {'rhr': 57},
        );
      }
      final result = await readHealthspan(profile: profile, through: through);
      expect(_resultOf(result.baseline, Pillar.restingHr).scored, isFalse);
    });
  });

  group('Locked Healthspan copy & jargon guard', () {
    final bannedJargon = RegExp(
      r'\b(Readiness|readiness|RMSSD|SDNN|TRIMP|baselines?|Baselines?|'
      r'z-scores?|percentiles?|Baevsky|Lipponen|Tarvainen|Keytel|Mifflin|'
      r'derived?|MET)\b',
    );

    test('all user-facing copy outside Method & Sources is free of banned jargon', () {
      final userFacing = <String>[
        HealthspanCopy.absentValue,
        HealthspanCopy.absentImpactYears,
        HealthspanCopy.estimateBadge,
        HealthspanCopy.vitalsOnlyTitle,
        HealthspanCopy.vitalsOnlyBody,
        HealthspanCopy.loadErrorTitle,
        HealthspanCopy.loadErrorBody,
        HealthspanCopy.retryAction,
        HealthspanCopy.rymeAgeLabel,
        HealthspanCopy.notEnoughDataYet,
        HealthspanCopy.matchesYourAge,
        HealthspanCopy.ageDeltaText(-2.4),
        HealthspanCopy.ageDeltaText(1.0),
        HealthspanCopy.ageDeltaText(0.0),
        HealthspanCopy.ageDeltaText(null),
        HealthspanCopy.collapsedAgeDeltaText(-2.4),
        HealthspanCopy.collapsedAgeDeltaText(1.0),
        HealthspanCopy.collapsedAgeDeltaText(0.0),
        HealthspanCopy.paceOfAgingTitle,
        HealthspanCopy.paceSlow,
        HealthspanCopy.paceFast,
        HealthspanCopy.paceMinTick,
        HealthspanCopy.paceCenterTick,
        HealthspanCopy.paceMaxTick,
        HealthspanCopy.paceSlowerVsLastWeek,
        HealthspanCopy.paceFasterVsLastWeek,
        HealthspanCopy.goToHealthspan,
        HealthspanCopy.paceFormulaDisclosure,
        HealthspanCopy.healthspanTitle,
        HealthspanCopy.methodInfoTooltip,
        HealthspanCopy.previousWindowTooltip,
        HealthspanCopy.nextWindowTooltip,
        HealthspanCopy.groupLegend,
        HealthspanCopy.viewTrendAction,
        HealthspanCopy.notScoredYet,
        HealthspanCopy.optionalTapToEnter,
        HealthspanCopy.trackedNotScoredBadge,
        HealthspanCopy.headerSubtitle(7),
        for (final g in PillarGroup.values) HealthspanCopy.groupTitle(g),
        for (final p in Pillar.values) ...[
          HealthspanCopy.pillarTitle(p),
          HealthspanCopy.pillarExplanation(p),
          HealthspanCopy.pillarScale(p).low,
          HealthspanCopy.pillarScale(p).high,
        ],
        HealthspanCopy.dataCompositionText(
          nativeDays: 30,
          importedDays: 5,
          importedIncluded: true,
        ),
        HealthspanCopy.dataCompositionText(
          nativeDays: 30,
          importedDays: 5,
          importedIncluded: false,
        ),
        HealthspanCopy.leanMassSheetTitle,
        HealthspanCopy.leanMassSheetSubtitle,
        HealthspanCopy.leanMassKgLabel,
        HealthspanCopy.leanMassKgHint,
        HealthspanCopy.leanMassDateLabel,
        HealthspanCopy.leanMassSaveAction,
        HealthspanCopy.leanMassClearAction,
        HealthspanCopy.leanMassCancelAction,
        HealthspanCopy.leanMassInvalidKgError,
        HealthspanCopy.leanMassFutureDateError,
        HealthspanCopy.leanMassNeedsHeightHint,
      ];

      final hits = <String>[
        for (final s in userFacing)
          if (bannedJargon.hasMatch(s))
            '"$s" -> ${bannedJargon.firstMatch(s)!.group(0)}',
      ];
      expect(hits, isEmpty);
    });

    test('pace formatters and needle position match -1.0x..3.0x ruler contract', () {
      expect(healthspanPacePosition(-1.0), 0.0);
      expect(healthspanPacePosition(1.0), 0.5);
      expect(healthspanPacePosition(3.0), 1.0);
      expect(healthspanPacePosition(null), isNull);

      expect(HealthspanCopy.paceValueText(-1.0), '-1.0×');
      expect(HealthspanCopy.paceValueText(-1.0, clamped: true), '≤-1.0×');
      expect(HealthspanCopy.paceValueText(1.0), '1.0×');
      expect(HealthspanCopy.paceValueText(3.0), '3.0×');
      expect(HealthspanCopy.paceValueText(3.0, clamped: true), '≥3.0×');
      expect(HealthspanCopy.paceValueText(null), '—');

      // Equal at 1-decimal display precision -> omits direction pill!
      expect(
        HealthspanCopy.paceDirectionText(pace: 1.04, previousPace: 0.98),
        isNull,
      );
      expect(
        HealthspanCopy.paceDirectionText(pace: 0.8, previousPace: 1.1),
        HealthspanCopy.paceSlowerVsLastWeek,
      );
      expect(
        HealthspanCopy.paceDirectionText(pace: 1.4, previousPace: 1.1),
        HealthspanCopy.paceFasterVsLastWeek,
      );
      expect(
        HealthspanCopy.paceDirectionText(pace: 1.4, previousPace: null),
        isNull,
      );
    });
  });
}
