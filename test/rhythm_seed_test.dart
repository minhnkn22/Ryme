import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_analytics/onehz.dart' as ana;
import 'package:openstrap_edge/compute/derivation_engine.dart' show kAlgoVersion;
import 'package:openstrap_edge/compute/onehz_pipeline.dart'
    show headlineReadinessScalar;
import 'package:openstrap_edge/data/day_label.dart'
    show dayLabelBefore, localDayStartSec;
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/models/metric.dart';
import 'package:openstrap_edge/rhythm/calibration.dart' show PersonalDials;
import 'package:openstrap_edge/rhythm/seed.dart';
import 'package:openstrap_edge/rhythm/seed_copy.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/state/vitals_only.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'package:openstrap_edge/ui2/screens/home_screen.dart'
    show HomeData, HomeRingKind;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// Mirrors test/copy_jargon_guard_test.dart so every user-facing Rhythm seed
// string is guaranteed free of banned technical/statistical jargon.
final _bannedJargon = RegExp(
  r'\b(Readiness|readiness|RMSSD|SDNN|TRIMP|baselines?|Baselines?|'
  r'z-scores?|percentiles?|Baevsky|Lipponen|Tarvainen|Keytel|Mifflin|'
  r'derived?|MET)\b',
);

/// Deterministic varied series so MAD and SD are well-conditioned and quantized
/// RHR never collapses below its 1 bpm quantum.
List<SeedNight> _makeNights(
  String targetDay, {
  required int count,
  int startBack = 1,
  double lnHrvBase = 4.00,
  double rhrBase = 56.0,
  double respBase = 14.5,
  bool includeLnHrv = true,
  bool includeRhr = true,
  bool includeResp = true,
}) {
  const lnJitter = [-0.14, 0.08, -0.05, 0.12, -0.09, 0.04, 0.15, -0.11];
  const rhrJitter = [-3.0, 2.0, -1.0, 3.0, -2.0, 1.0, 4.0, -2.0];
  const respJitter = [-0.7, 0.5, -0.3, 0.8, -0.5, 0.2, 0.6, -0.4];
  return [
    for (var i = 0; i < count; i++)
      (
        day: dayLabelBefore(targetDay, startBack + i)!,
        lnHrv: includeLnHrv ? lnHrvBase + lnJitter[i % lnJitter.length] : null,
        rhr: includeRhr ? rhrBase + rhrJitter[i % rhrJitter.length] : null,
        resp: includeResp
            ? respBase + respJitter[i % respJitter.length]
            : null,
      ),
  ];
}

SeedInput _inputOf(SeedRecovery seed, String label) =>
    seed.inputs.singleWhere((i) => i.label == label);

HomeData _eligibleHome(
  String day, {
  String note = 'need_baseline:have=0,need=14',
  Map<String, dynamic>? absentDiag,
  Metric? readiness,
  Map<String, num>? whoopExport,
  String? heldOverNight,
  String? recoveryState,
  bool sleepProvisional = false,
  bool rhrProvisional = false,
  bool hrvProvisional = false,
  bool respProvisional = false,
  bool skinTempProvisional = false,
  Set<HomeRingKind> pendingRings = const {},
  Set<HomeRingKind> failedRings = const {},
}) => HomeData(
  dayId: day,
  readiness: readiness ?? Metric(note: note),
  absentDiag:
      absentDiag ??
      {
        'hrv': {'value': true, 'baseline_n': 0},
        'rhr': {'value': true, 'baseline_n': 0},
        'resp': {'value': true, 'baseline_n': 0},
        'temp': {'value': false, 'baseline_n': 0, 'settled_frac': null},
        'note': note,
      },
  whoopExport: whoopExport,
  heldOverNight: heldOverNight,
  recoveryState: recoveryState,
  sleepProvisional: sleepProvisional,
  rhrProvisional: rhrProvisional,
  hrvProvisional: hrvProvisional,
  respProvisional: respProvisional,
  skinTempProvisional: skinTempProvisional,
  pendingRings: pendingRings,
  failedRings: failedRings,
);

Future<RymeWriteGuard> _guard() async => (
  generation: ResetGate.generation,
  identity: await LocalDb.storeIdentity(),
);

({int onset, int wake}) _nightWindow(String day, {int shiftSec = 0}) {
  final midnight = localDayStartSec(day)!;
  return (onset: midnight - 3600 + shiftSec, wake: midnight + 7 * 3600 + shiftSec);
}

Future<void> _putNativeDay(
  String day, {
  double? lnHrv = 4.05,
  double? rhr = 55.0,
  double? resp = 14.3,
  double? readiness,
  double? lnRmssdDev,
  int algoVersion = kAlgoVersion,
  String? source = 'band',
  String? deviceFamily = 'gen4',
  String? coverageDevices = '',
  bool partial = false,
  bool skipped = false,
  bool imported = false,
  ({int onset, int wake})? sleepWindow,
  Map<String, dynamic>? absentDiag,
}) async {
  final win = sleepWindow ?? _nightWindow(day);
  final payload = <String, dynamic>{
    'date': day,
    if (imported) 'imported': true,
    if (imported) 'source': 'whoop_export',
    'scalars': {
      'ln_rmssd': ?lnHrv,
      'ln_rmssd_dev': ?lnRmssdDev,
      'rhr': ?rhr,
      'resp_rate': ?resp,
      'readiness': ?readiness,
    },
    'sleep': {
      'window': {
        'value': {
          'onset_ms': win.onset * 1000,
          'offset_ms': win.wake * 1000,
        },
      },
    },
    'readiness_absent_diag': ?absentDiag,
  };
  final series = <String, double>{
    'ln_rmssd': ?lnHrv,
    'ln_rmssd_dev': ?lnRmssdDev,
    'rhr': ?rhr,
    'resp_rate': ?resp,
    'readiness': ?readiness,
  };
  await LocalDb.putDayResult(
    dayId: day,
    algoVersion: algoVersion,
    payloadJson: jsonEncode(payload),
    windowJson: '{}',
    finalized: !partial,
    rhr: rhr,
    readiness: readiness,
    skipped: skipped,
    partial: partial,
    source: source,
    deviceFamily: deviceFamily,
    coverageDevices: coverageDevices,
    series: series,
  );
}

Future<void> _putWhoopRefs(
  List<SeedNight> nights, {
  bool withWindows = true,
  int windowShiftSec = 0,
  String channel = 'api',
}) async {
  final guard = await _guard();
  final rows = <Map<String, Object?>>[
    for (final n in nights)
      {
        'date': n.day,
        'json': jsonEncode({
          if (n.lnHrv != null) 'rmssd': math.exp(n.lnHrv!),
          if (n.rhr != null) 'rhr': n.rhr,
          if (n.resp != null) 'resp': n.resp,
          if (withWindows) ...{
            'sleepOnset': _nightWindow(n.day, shiftSec: windowShiftSec).onset,
            'sleepWake': _nightWindow(n.day, shiftSec: windowShiftSec).wake,
          },
        }),
        'channel': channel,
        'updated_at': 1700000000000,
      },
  ];
  await LocalDb.putRymeWhoopRef(rows, guard: guard);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const targetDay = '2026-04-15';
  const tonight = (
    day: targetDay,
    lnHrv: 4.12,
    rhr: 54.0,
    resp: 14.1,
  );

  group('seededRecovery pure engine', () {
    test('night 1 with 14 WHOOP nights scores with 14/0 split and exact analytics parity', () {
      final whoop = _makeNights(targetDay, count: 14, startBack: 1);
      final result = seededRecovery(
        tonight: tonight,
        nativePrior: const [],
        whoopPrior: whoop,
      );

      expect(result, isNotNull);
      expect(result!.day, targetDay);
      expect(result.nativeNights, 1);
      expect(result.inputs.map((i) => i.label).toList(), ['HRV', 'RHR', 'RR']);
      for (final inp in result.inputs) {
        expect(inp.seedNights, 14);
        expect(inp.nativeNights, 0);
        expect(inp.offsetSource, 'none');
        expect(inp.offset, 0.0);
        expect(inp.refusal, isNull);
      }

      // Exact bit-for-bit equality with pinned readinessComposite + headlineReadinessScalar.
      final expectedComposite = ana.readinessComposite([
        ana.hrvInput(tonight.lnHrv, [for (final w in whoop) w.lnHrv!]),
        ana.rhrInput(tonight.rhr, [for (final w in whoop) w.rhr!]),
        ana.respInput(tonight.resp, [for (final w in whoop) w.resp!]),
      ], compositeZHistory: const []);
      expect(result.score, headlineReadinessScalar(expectedComposite));
      expect(result.drivers.map((d) => d.label), isNot(contains('temp')));
      expect(result.inputs.map((i) => i.label), isNot(contains('temp')));
    });

    test('night 8 uses 7 native + 7 WHOOP with shrunk level alignment and exact parity', () {
      final native = _makeNights(
        targetDay,
        count: 7,
        startBack: 1,
        lnHrvBase: 4.08,
        rhrBase: 55.0,
        respBase: 14.2,
      );
      final whoop = _makeNights(
        targetDay,
        count: 14,
        startBack: 8,
        lnHrvBase: 4.00,
        rhrBase: 56.0,
        respBase: 14.5,
      );

      final result = seededRecovery(
        tonight: tonight,
        nativePrior: native,
        whoopPrior: whoop,
      );
      expect(result, isNotNull);
      expect(result!.nativeNights, 8);

      for (final inp in result.inputs) {
        expect(inp.nativeNights, 7);
        expect(inp.seedNights, 7);
        expect(inp.offsetSource, 'level');
        expect(inp.refusal, isNull);
      }

      // Verify exact analytics parity using the shifted 7 WHOOP + 7 native baselines.
      List<double> buildBase(
        double Function(SeedNight) get,
        SeedInput meta,
      ) => [
        for (final w in whoop.take(7)) get(w) + meta.offset!,
        for (final n in native) get(n),
      ];

      final expected = ana.readinessComposite([
        ana.hrvInput(
          tonight.lnHrv,
          buildBase((n) => n.lnHrv!, _inputOf(result, 'HRV')),
        ),
        ana.rhrInput(
          tonight.rhr,
          buildBase((n) => n.rhr!, _inputOf(result, 'RHR')),
        ),
        ana.respInput(
          tonight.resp,
          buildBase((n) => n.resp!, _inputOf(result, 'RR')),
        ),
      ], compositeZHistory: const []);
      expect(result.score, headlineReadinessScalar(expected));
    });

    test('14 native nights across all inputs returns null', () {
      final native = _makeNights(targetDay, count: 14, startBack: 1);
      final whoop = _makeNights(targetDay, count: 14, startBack: 15);
      expect(
        seededRecovery(
          tonight: tonight,
          nativePrior: native,
          whoopPrior: whoop,
        ),
        isNull,
      );
    });

    test('fewer than 14 combined nights drops that input; one surviving input returns null', () {
      // RR has only 2 native + 11 WHOOP = 13 -> dropped, HRV + RHR survive.
      final native = _makeNights(targetDay, count: 2, startBack: 1);
      final whoop = [
        ..._makeNights(targetDay, count: 11, startBack: 3),
        (
          day: dayLabelBefore(targetDay, 14)!,
          lnHrv: 4.02,
          rhr: 55.0,
          resp: null,
        ),
      ];

      final twoInput = seededRecovery(
        tonight: tonight,
        nativePrior: native,
        whoopPrior: whoop,
      );
      expect(twoInput, isNotNull);
      expect(_inputOf(twoInput!, 'HRV').refusal, isNull);
      expect(_inputOf(twoInput, 'RHR').refusal, isNull);
      expect(_inputOf(twoInput, 'RR').refusal, 'insufficient_history');
      expect(_inputOf(twoInput, 'RR').seedNights, 0);

      // Only HRV has 14 combined nights -> composite requires >= 2 inputs -> null.
      final oneInputWhoop = _makeNights(
        targetDay,
        count: 14,
        startBack: 1,
        includeRhr: false,
        includeResp: false,
      );
      expect(
        seededRecovery(
          tonight: tonight,
          nativePrior: const [],
          whoopPrior: oneInputWhoop,
        ),
        isNull,
      );
    });

    test('paired offset is used at 5 pairs and ignored at 4 pairs', () {
      // 5 overlapping dates + 9 non-overlapping WHOOP dates -> 5 pairs, 14 total.
      final native5 = _makeNights(
        targetDay,
        count: 5,
        startBack: 1,
        lnHrvBase: 4.30,
        rhrBase: 52.0,
        respBase: 13.8,
      );
      final whoopOverlap5 = [
        for (final n in native5)
          (
            day: n.day,
            lnHrv: n.lnHrv! - 0.25,
            rhr: n.rhr! + 4.0,
            resp: n.resp! + 0.6,
          ),
      ];
      final whoopOnly9 = _makeNights(
        targetDay,
        count: 9,
        startBack: 6,
        lnHrvBase: 4.05,
        rhrBase: 56.0,
        respBase: 14.4,
      );

      final paired = seededRecovery(
        tonight: tonight,
        nativePrior: native5,
        whoopPrior: [...whoopOverlap5, ...whoopOnly9],
      );
      expect(paired, isNotNull);
      expect(_inputOf(paired!, 'HRV').offsetSource, 'paired');
      expect(_inputOf(paired, 'HRV').offset, closeTo(0.25, 1e-12));
      expect(_inputOf(paired, 'RHR').offsetSource, 'paired');
      expect(_inputOf(paired, 'RHR').offset, closeTo(-4.0, 1e-12));
      expect(_inputOf(paired, 'RR').offsetSource, 'paired');
      expect(_inputOf(paired, 'RR').offset, closeTo(-0.6, 1e-12));

      // Verify exact analytics parity on paired offset too.
      final expectedPaired = ana.readinessComposite([
        ana.hrvInput(tonight.lnHrv, [
          for (final w in whoopOnly9) w.lnHrv! + 0.25,
          for (final n in native5) n.lnHrv!,
        ]),
        ana.rhrInput(tonight.rhr, [
          for (final w in whoopOnly9) w.rhr! - 4.0,
          for (final n in native5) n.rhr!,
        ]),
        ana.respInput(tonight.resp, [
          for (final w in whoopOnly9) w.resp! - 0.6,
          for (final n in native5) n.resp!,
        ]),
      ], compositeZHistory: const []);
      expect(paired.score, headlineReadinessScalar(expectedPaired));

      // 4 overlapping dates + 10 non-overlapping WHOOP dates -> NOT paired -> level.
      final native4 = _makeNights(
        targetDay,
        count: 4,
        startBack: 1,
        lnHrvBase: 4.06,
        rhrBase: 55.0,
        respBase: 14.2,
      );
      final whoopOverlap4 = [
        for (final n in native4)
          (
            day: n.day,
            lnHrv: n.lnHrv! - 0.25,
            rhr: n.rhr! + 4.0,
            resp: n.resp! + 0.6,
          ),
      ];
      final whoopOnly10 = _makeNights(
        targetDay,
        count: 10,
        startBack: 5,
        lnHrvBase: 4.00,
        rhrBase: 56.0,
        respBase: 14.5,
      );
      final fourPairs = seededRecovery(
        tonight: tonight,
        nativePrior: native4,
        whoopPrior: [...whoopOverlap4, ...whoopOnly10],
      );
      expect(fourPairs, isNotNull);
      for (final inp in fourPairs!.inputs) {
        expect(inp.offsetSource, 'level');
        expect(inp.nativeNights, 4);
        expect(inp.seedNights, 10);
      }
    });

    test('shrunk level offset formula matches n/(n+3) * (medN - medW) at n = 3 and n = 10', () {
      for (final n in [3, 10]) {
        final native = _makeNights(
          targetDay,
          count: n,
          startBack: 1,
          lnHrvBase: 4.10,
          rhrBase: 54.0,
          respBase: 14.1,
        );
        final whoop = _makeNights(
          targetDay,
          count: 14 - n,
          startBack: n + 1,
          lnHrvBase: 4.00,
          rhrBase: 56.0,
          respBase: 14.5,
        );
        final res = seededRecovery(
          tonight: tonight,
          nativePrior: native,
          whoopPrior: whoop,
        );
        expect(res, isNotNull);
        final shrink = n / (n + 3);
        final expectedHrv =
            shrink *
            (ana.median([for (final x in native) x.lnHrv!])! -
                ana.median([for (final x in whoop) x.lnHrv!])!);
        final expectedRhr =
            shrink *
            (ana.median([for (final x in native) x.rhr!])! -
                ana.median([for (final x in whoop) x.rhr!])!);
        final expectedResp =
            shrink *
            (ana.median([for (final x in native) x.resp!])! -
                ana.median([for (final x in whoop) x.resp!])!);

        expect(_inputOf(res!, 'HRV').offsetSource, 'level');
        expect(_inputOf(res, 'HRV').offset, closeTo(expectedHrv, 1e-12));
        expect(_inputOf(res, 'RHR').offset, closeTo(expectedRhr, 1e-12));
        expect(_inputOf(res, 'RR').offset, closeTo(expectedResp, 1e-12));
      }
    });

    test('refuses non-paired input on gap over 3 robust SDs (and allows when paired)', () {
      final whoop = _makeNights(
        targetDay,
        count: 9,
        startBack: 6,
        lnHrvBase: 4.00,
        rhrBase: 56.0,
        respBase: 14.5,
      );
      final madHrv = ana.mad([for (final w in whoop) w.lnHrv!])!;
      final medHrvW = ana.median([for (final w in whoop) w.lnHrv!])!;

      // Push native HRV median strictly beyond 3 * MAD(W_hrv), keeping RHR & RR close.
      final bigShift = 3.5 * madHrv;
      final nativeFar = _makeNights(
        targetDay,
        count: 5,
        startBack: 1,
        lnHrvBase: medHrvW + bigShift,
        rhrBase: 56.5,
        respBase: 14.6,
      );

      final refused = seededRecovery(
        tonight: tonight,
        nativePrior: nativeFar,
        whoopPrior: whoop,
      );
      expect(refused, isNotNull);
      expect(_inputOf(refused!, 'HRV').refusal, 'large_gap');
      expect(_inputOf(refused, 'HRV').seedNights, 0);
      expect(_inputOf(refused, 'HRV').offset, isNull);
      expect(_inputOf(refused, 'RHR').refusal, isNull);
      expect(_inputOf(refused, 'RR').refusal, isNull);

      // Adding 5 same-night pairs isolates method difference -> NOT refused!
      final pairs = [
        for (final n in nativeFar)
          (
            day: n.day,
            lnHrv: n.lnHrv! - bigShift,
            rhr: n.rhr! - 0.5,
            resp: n.resp! - 0.1,
          ),
      ];
      final allowed = seededRecovery(
        tonight: tonight,
        nativePrior: nativeFar,
        whoopPrior: [...pairs, ...whoop],
      );
      expect(allowed, isNotNull);
      expect(_inputOf(allowed!, 'HRV').refusal, isNull);
      expect(_inputOf(allowed, 'HRV').offsetSource, 'paired');
    });

    test('WHOOP nights older than 90 days are ignored; exactly 90 days is included', () {
      // 13 nights at 1..13 days back + 1 night at 91 days back -> only 13 usable -> null.
      final recent13 = _makeNights(targetDay, count: 13, startBack: 1);
      final day91 = (
        day: dayLabelBefore(targetDay, 91)!,
        lnHrv: 4.02,
        rhr: 56.0,
        resp: 14.4,
      );
      expect(
        seededRecovery(
          tonight: tonight,
          nativePrior: const [],
          whoopPrior: [...recent13, day91],
        ),
        isNull,
      );

      // Replacing day 91 with day 90 reaches 14 usable nights -> scores!
      final day90 = (
        day: dayLabelBefore(targetDay, 90)!,
        lnHrv: 4.02,
        rhr: 56.0,
        resp: 14.4,
      );
      final ok = seededRecovery(
        tonight: tonight,
        nativePrior: const [],
        whoopPrior: [...recent13, day90],
      );
      expect(ok, isNotNull);
      expect(_inputOf(ok!, 'HRV').seedNights, 14);
    });

    test('overlapping date is native + pair, never double-counted as a seed night', () {
      // 5 overlapping dates + 8 non-overlapping WHOOP dates = 13 total -> null.
      final native5 = _makeNights(targetDay, count: 5, startBack: 1);
      final whoopOverlap5 = [
        for (final n in native5)
          (day: n.day, lnHrv: n.lnHrv! - 0.1, rhr: n.rhr! + 1.0, resp: n.resp!),
      ];
      final whoopOnly8 = _makeNights(targetDay, count: 8, startBack: 6);

      expect(
        seededRecovery(
          tonight: tonight,
          nativePrior: native5,
          whoopPrior: [...whoopOverlap5, ...whoopOnly8],
        ),
        isNull,
      );

      // Adding 1 more non-overlapping WHOOP night reaches 5 + 9 = 14 -> scores.
      final whoop9th = (
        day: dayLabelBefore(targetDay, 14)!,
        lnHrv: 4.01,
        rhr: 55.0,
        resp: 14.4,
      );
      final res = seededRecovery(
        tonight: tonight,
        nativePrior: native5,
        whoopPrior: [...whoopOverlap5, ...whoopOnly8, whoop9th],
      );
      expect(res, isNotNull);
      expect(_inputOf(res!, 'HRV').nativeNights, 5);
      expect(_inputOf(res, 'HRV').seedNights, 9);
      expect(_inputOf(res, 'HRV').offsetSource, 'paired');
    });

    test('saturation (|compositeZ| > 5) returns null via headlineReadinessScalar', () {
      final whoop = _makeNights(targetDay, count: 14, startBack: 1);
      // Extreme tonight values well past 5 robust SDs.
      final saturatedTonight = (
        day: targetDay,
        lnHrv: 9.5,
        rhr: 20.0,
        resp: 4.0,
      );
      expect(
        seededRecovery(
          tonight: saturatedTonight,
          nativePrior: const [],
          whoopPrior: whoop,
        ),
        isNull,
      );
    });

    test('only one short input keeps complete native inputs unadjusted and surfaces composite refusal', () {
      // HRV has 14 native nights (healthy), RHR has 14 native nights all 58 bpm
      // (quantum-refused by readinessComposite), RR has 6 native + 8 WHOOP.
      final native14 = [
        for (var i = 0; i < 14; i++)
          (
            day: dayLabelBefore(targetDay, i + 1)!,
            lnHrv: 4.0 + (i.isEven ? 0.10 : -0.10),
            rhr: 58.0, // constant whole-bpm -> dispersion below quantum
            resp: i < 6 ? 14.2 + (i.isEven ? 0.3 : -0.3) : null,
          ),
      ];
      final whoop8 = _makeNights(
        targetDay,
        count: 8,
        startBack: 15,
        includeLnHrv: false,
        includeRhr: false,
        includeResp: true,
      );

      final res = seededRecovery(
        tonight: tonight,
        nativePrior: native14,
        whoopPrior: whoop8,
      );
      expect(res, isNotNull);
      expect(_inputOf(res!, 'HRV').offsetSource, 'native');
      expect(_inputOf(res, 'HRV').nativeNights, 14);
      expect(_inputOf(res, 'HRV').seedNights, 0);
      expect(_inputOf(res, 'HRV').offset, isNull);
      expect(_inputOf(res, 'RHR').refusal, 'low_dispersion');
      expect(_inputOf(res, 'RHR').seedNights, 0);
      expect(_inputOf(res, 'RR').nativeNights, 6);
      expect(_inputOf(res, 'RR').seedNights, 8);
      expect(_inputOf(res, 'RR').offsetSource, 'level');
      expect(seedInputsHaveMixedCounts(res.inputs), isTrue);
    });

    test('duplicate dates do not inflate native, seed, or pair counts', () {
      final seven = _makeNights(targetDay, count: 7, startBack: 1);
      // 14 entries spanning only 7 unique dates -> cannot reach 14 nights!
      final duplicatedWhoop = [...seven, ...seven];
      expect(
        seededRecovery(
          tonight: tonight,
          nativePrior: const [],
          whoopPrior: duplicatedWhoop,
        ),
        isNull,
      );

      // Duplicate native dates (4 unique duplicated to 8) must NOT trigger paired (needs 5 unique).
      final fourNative = _makeNights(targetDay, count: 4, startBack: 1);
      final fourPairs = [
        for (final n in fourNative)
          (day: n.day, lnHrv: n.lnHrv! - 0.1, rhr: n.rhr! + 1.0, resp: n.resp!),
      ];
      final tenWhoop = _makeNights(targetDay, count: 10, startBack: 5);
      final res = seededRecovery(
        tonight: tonight,
        nativePrior: [...fourNative, ...fourNative],
        whoopPrior: [...fourPairs, ...fourPairs, ...tenWhoop],
      );
      expect(res, isNotNull);
      expect(_inputOf(res!, 'HRV').nativeNights, 4);
      expect(_inputOf(res, 'HRV').seedNights, 10);
      expect(_inputOf(res, 'HRV').offsetSource, 'level');
    });
  });

  group('readSeedRecovery & SeedStore DB integration', () {
    late Directory tmpDir;

    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });

    setUp(() async {
      ResetGate.resetForTest();
      SharedPreferences.setMockInitialValues({});
      await Prefs.reload();
      VitalsOnlyMode.instance.reloaded();
      tmpDir = Directory.systemTemp.createTempSync('rhythm_seed_test_');
      await LocalDb.close();
      LocalDb.dbName = p.join(tmpDir.path, 'rhythm_seed_test.db');
      await LocalDb.instance;
    });

    tearDown(() async {
      ResetGate.resetForTest();
      await LocalDb.close();
      try {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('publishes frozen seed, leaves day_result/metric_series untouched, and survives later WHOOP updates', () async {
      await _putNativeDay(
        targetDay,
        lnHrv: tonight.lnHrv,
        rhr: tonight.rhr,
        resp: tonight.resp,
      );
      await _putWhoopRefs(_makeNights(targetDay, count: 14, startBack: 1));

      final first = await readSeedRecovery(
        targetDay,
        home: _eligibleHome(targetDay),
        vitalsOnly: false,
      );
      expect(first, isNotNull);
      expect(first!.nativeNights, 1);

      // Canonical tables must NEVER receive a seeded readiness score.
      expect((await LocalDb.dayResult(targetDay))?['readiness'], isNull);
      expect(await LocalDb.metricSeries('readiness'), isEmpty);

      // Late WHOOP data changes radically — published seed stays frozen!
      await _putWhoopRefs(
        _makeNights(
          targetDay,
          count: 14,
          startBack: 1,
          lnHrvBase: 3.10,
          rhrBase: 72.0,
          respBase: 18.0,
        ),
      );
      final second = await readSeedRecovery(
        targetDay,
        home: _eligibleHome(targetDay),
        vitalsOnly: false,
      );
      expect(second, isNotNull);
      expect(second!.score, first.score);
      expect(second.inputs, first.inputs);
      expect(second.drivers, first.drivers);
    });

    test('toggle off returns null, hides week strip immediately, and notifies PersonalDials.revision', () async {
      await _putNativeDay(
        targetDay,
        lnHrv: tonight.lnHrv,
        rhr: tonight.rhr,
        resp: tonight.resp,
      );
      await _putWhoopRefs(_makeNights(targetDay, count: 14, startBack: 1));

      final published = await readSeedRecovery(
        targetDay,
        home: _eligibleHome(targetDay),
        vitalsOnly: false,
      );
      expect(published, isNotNull);
      final nextDay = dayLabelBefore(targetDay, -1)!;
      expect(
        (await SeedStore.published(targetDay, nextDay)).keys,
        [targetDay],
      );

      final revBefore = PersonalDials.revision.value;
      expect(await SeedStore.setEnabled(false), isTrue);
      expect(SeedStore.enabled, isFalse);
      expect(PersonalDials.revision.value, revBefore + 1);

      expect(
        await readSeedRecovery(
          targetDay,
          home: _eligibleHome(targetDay),
          vitalsOnly: false,
        ),
        isNull,
      );
      expect(await SeedStore.published(targetDay, nextDay), isEmpty);

      // Turning back on restores access to the still-eligible frozen seed.
      expect(await SeedStore.setEnabled(true), isTrue);
      expect(
        (await SeedStore.published(targetDay, nextDay))[targetDay]?.score,
        published!.score,
      );
    });

    test('provisional, held-over, imported, vitals-only, pending/failed, and saturated nights return null', () async {
      await _putNativeDay(
        targetDay,
        lnHrv: tonight.lnHrv,
        rhr: tonight.rhr,
        resp: tonight.resp,
      );
      await _putWhoopRefs(_makeNights(targetDay, count: 14, startBack: 1));

      final cases = <String, ({HomeData home, bool vitalsOnly})>{
        'provisional recoveryState': (
          home: _eligibleHome(targetDay, recoveryState: 'provisional'),
          vitalsOnly: false,
        ),
        'night_in_progress': (
          home: _eligibleHome(targetDay, recoveryState: 'night_in_progress'),
          vitalsOnly: false,
        ),
        'sleepProvisional': (
          home: _eligibleHome(targetDay, sleepProvisional: true),
          vitalsOnly: false,
        ),
        'rhrProvisional': (
          home: _eligibleHome(targetDay, rhrProvisional: true),
          vitalsOnly: false,
        ),
        'hrvProvisional': (
          home: _eligibleHome(targetDay, hrvProvisional: true),
          vitalsOnly: false,
        ),
        'respProvisional': (
          home: _eligibleHome(targetDay, respProvisional: true),
          vitalsOnly: false,
        ),
        'heldOverNight': (
          home: _eligibleHome(
            targetDay,
            heldOverNight: dayLabelBefore(targetDay, 1),
          ),
          vitalsOnly: false,
        ),
        'whoopExport': (
          home: _eligibleHome(targetDay, whoopExport: const {'readiness': 75}),
          vitalsOnly: false,
        ),
        'vitalsOnly param': (
          home: _eligibleHome(targetDay),
          vitalsOnly: true,
        ),
        'pending recovery ring': (
          home: _eligibleHome(
            targetDay,
            pendingRings: const {HomeRingKind.recovery},
          ),
          vitalsOnly: false,
        ),
        'failed sleep ring': (
          home: _eligibleHome(
            targetDay,
            failedRings: const {HomeRingKind.sleep},
          ),
          vitalsOnly: false,
        ),
        'unstable_baseline saturation refusal': (
          home: _eligibleHome(
            targetDay,
            note: 'unstable_baseline:z=6.200,cap=5.0',
            absentDiag: const {'note': 'unstable_baseline:z=6.200,cap=5.0'},
          ),
          vitalsOnly: false,
        ),
        'need_inputs with no short band input (temp-only refusal)': (
          home: _eligibleHome(
            targetDay,
            note: 'need_inputs:have=1,need=2',
            absentDiag: const {
              'hrv': {'value': true, 'baseline_n': 20},
              'rhr': {'value': false, 'baseline_n': 20},
              'resp': {'value': false, 'baseline_n': 20},
              'temp': {'value': true, 'baseline_n': 20, 'settled_frac': 0.4},
              'note': 'need_inputs:have=1,need=2',
            },
          ),
          vitalsOnly: false,
        ),
        'dayId mismatch': (
          home: _eligibleHome(dayLabelBefore(targetDay, 1)!),
          vitalsOnly: false,
        ),
      };

      for (final e in cases.entries) {
        expect(
          await readSeedRecovery(
            targetDay,
            home: e.value.home,
            vitalsOnly: e.value.vitalsOnly,
          ),
          isNull,
          reason: 'must abstain for ${e.key}',
        );
      }

      // Global VitalsOnlyMode also suppresses both readSeedRecovery and week strip.
      VitalsOnlyMode.instance.set(true);
      expect(
        await readSeedRecovery(
          targetDay,
          home: _eligibleHome(targetDay),
          vitalsOnly: false,
        ),
        isNull,
      );
      expect(
        await SeedStore.published(targetDay, dayLabelBefore(targetDay, -1)!),
        isEmpty,
      );
      VitalsOnlyMode.instance.set(false);
    });

    test('need_inputs with a single short measured band input IS eligible and scores', () async {
      await _putNativeDay(
        targetDay,
        lnHrv: tonight.lnHrv,
        rhr: tonight.rhr,
        resp: tonight.resp,
      );
      // 14 native nights with healthy HRV, constant RHR (58 bpm -> quantum refused),
      // and only 6 nights of RR.
      for (var i = 0; i < 14; i++) {
        final d = dayLabelBefore(targetDay, i + 1)!;
        await _putNativeDay(
          d,
          lnHrv: 4.0 + (i.isEven ? 0.10 : -0.10),
          rhr: 58.0,
          resp: i < 6 ? 14.2 + (i.isEven ? 0.3 : -0.3) : null,
        );
      }
      await _putWhoopRefs(
        _makeNights(
          targetDay,
          count: 8,
          startBack: 15,
          includeLnHrv: false,
          includeRhr: false,
          includeResp: true,
        ),
      );

      final home = _eligibleHome(
        targetDay,
        note: 'need_inputs:have=1,need=2',
        absentDiag: const {
          'hrv': {'value': true, 'baseline_n': 14},
          'rhr': {'value': true, 'baseline_n': 14},
          'resp': {'value': true, 'baseline_n': 6},
          'temp': {'value': false, 'baseline_n': 0, 'settled_frac': null},
          'note': 'need_inputs:have=1,need=2',
        },
      );
      final res = await readSeedRecovery(
        targetDay,
        home: home,
        vitalsOnly: false,
      );
      expect(res, isNotNull);
      expect(_inputOf(res!, 'HRV').offsetSource, 'native');
      expect(_inputOf(res, 'RHR').refusal, 'low_dispersion');
      expect(_inputOf(res, 'RR').seedNights, 8);
    });

    test('observed source, family, contributor, metric_method, partial/skipped, ln_rmssd_dev, and non-positive RMSSD guards', () async {
      await _putNativeDay(
        targetDay,
        lnHrv: tonight.lnHrv,
        rhr: tonight.rhr,
        resp: tonight.resp,
      );

      // Put 13 valid WHOOP nights + 1 bad WHOOP night with non-positive RMSSD (0)
      // and negative RHR -> must NOT throw log(0) and must drop HRV/RHR below 14.
      final valid13 = _makeNights(targetDay, count: 13, startBack: 1);
      await _putWhoopRefs(valid13);
      await LocalDb.putRymeWhoopRef(
        [
          {
            'date': dayLabelBefore(targetDay, 14)!,
            'json': jsonEncode({'rmssd': 0, 'rhr': -5, 'resp': 14.4}),
            'channel': 'api',
            'updated_at': 1700000000000,
          },
        ],
        guard: await _guard(),
      );
      expect(
        await readSeedRecovery(
          targetDay,
          home: _eligibleHome(targetDay),
          vitalsOnly: false,
        ),
        isNull,
      );

      // Now add a 14th valid WHOOP night, plus corrupt native prior nights that
      // must ALL be rejected (garmin family, multi-contributor, wrong contributor,
      // partial, skipped, imported, non-band source, estimated metric_method).
      await LocalDb.putRymeWhoopRef(
        [
          {
            'date': dayLabelBefore(targetDay, 15)!,
            'json': jsonEncode({
              'rmssd': math.exp(4.02),
              'rhr': 56.0,
              'resp': 14.5,
            }),
            'channel': 'api',
            'updated_at': 1700000000000,
          },
        ],
        guard: await _guard(),
      );
      await _putNativeDay(
        dayLabelBefore(targetDay, 20)!,
        deviceFamily: 'garmin',
        source: 'band',
      );
      await _putNativeDay(
        dayLabelBefore(targetDay, 21)!,
        coverageDevices: 'a,b',
      );
      await _putNativeDay(
        dayLabelBefore(targetDay, 22)!,
        coverageDevices: 'other_band',
      );
      await _putNativeDay(dayLabelBefore(targetDay, 23)!, partial: true);
      await _putNativeDay(dayLabelBefore(targetDay, 24)!, skipped: true);
      await _putNativeDay(
        dayLabelBefore(targetDay, 25)!,
        source: 'whoop_export',
        imported: true,
      );
      await _putNativeDay(dayLabelBefore(targetDay, 26)!, deviceFamily: null);

      // Also verify an estimated metric_method row on a matching band night is skipped.
      final estDay = dayLabelBefore(targetDay, 27)!;
      await _putNativeDay(estDay);
      final db = await LocalDb.instance;
      for (final k in const ['ln_rmssd', 'rhr', 'resp_rate']) {
        await db.insert('metric_method', {
          'date': estDay,
          'key': k,
          'method': 'vendor',
          'family': 'hr_1hz',
          'class': 'estimated',
        });
      }

      // None of those 8 invalid native nights should count -> nativeNights stays 1!
      final seeded = await readSeedRecovery(
        targetDay,
        home: _eligibleHome(targetDay),
        vitalsOnly: false,
      );
      expect(seeded, isNotNull);
      expect(seeded!.nativeNights, 1);
      expect(_inputOf(seeded, 'HRV').nativeNights, 0);
      expect(_inputOf(seeded, 'HRV').seedNights, 14);

      // Today with only `ln_rmssd_dev` (no `ln_rmssd`) must never use `ln_rmssd_dev`.
      const devDay = '2026-04-20';
      await _putNativeDay(
        devDay,
        lnHrv: null,
        lnRmssdDev: 4.10,
        rhr: 55.0,
        resp: 14.3,
      );
      await _putWhoopRefs(_makeNights(devDay, count: 14, startBack: 1));
      final devSeed = await readSeedRecovery(
        devDay,
        home: _eligibleHome(devDay),
        vitalsOnly: false,
      );
      expect(devSeed, isNotNull);
      expect(_inputOf(devSeed!, 'HRV').refusal, 'missing_tonight');
      expect(_inputOf(devSeed, 'RHR').refusal, isNull);
      expect(_inputOf(devSeed, 'RR').refusal, isNull);
    });

    test('cross-source wake window matching pairs matching windows and excludes mismatched or missing windows', () async {
      await _putNativeDay(
        targetDay,
        lnHrv: tonight.lnHrv,
        rhr: tonight.rhr,
        resp: tonight.resp,
      );
      final native5 = _makeNights(
        targetDay,
        count: 5,
        startBack: 1,
        lnHrvBase: 4.25,
        rhrBase: 52.0,
        respBase: 13.9,
      );
      for (final n in native5) {
        await _putNativeDay(
          n.day,
          lnHrv: n.lnHrv,
          rhr: n.rhr,
          resp: n.resp,
        );
      }
      final whoopOverlap5 = [
        for (final n in native5)
          (
            day: n.day,
            lnHrv: n.lnHrv! - 0.20,
            rhr: n.rhr! + 3.0,
            resp: n.resp! + 0.5,
          ),
      ];
      final whoopOnly9 = _makeNights(
        targetDay,
        count: 9,
        startBack: 6,
        lnHrvBase: 4.05,
        rhrBase: 55.0,
        respBase: 14.4,
      );

      // 1. Overlapping WHOOP rows with NO sleep window -> ambiguous -> NOT paired!
      await _putWhoopRefs(whoopOverlap5, withWindows: false);
      await _putWhoopRefs(whoopOnly9, withWindows: true);
      final noWin = await readSeedRecovery(
        targetDay,
        home: _eligibleHome(targetDay),
        vitalsOnly: false,
      );
      expect(noWin, isNotNull);
      expect(_inputOf(noWin!, 'HRV').offsetSource, isNot('paired'));

      // 2. Overlapping WHOOP rows shifted by 8 hours -> different sleep window -> NOT paired!
      const day2 = '2026-04-16';
      await _putNativeDay(day2, lnHrv: 4.20, rhr: 53.0, resp: 14.0);
      await _putWhoopRefs(
        whoopOverlap5,
        withWindows: true,
        windowShiftSec: 8 * 3600,
      );
      final shifted = await readSeedRecovery(
        day2,
        home: _eligibleHome(day2),
        vitalsOnly: false,
      );
      expect(shifted, isNotNull);
      expect(_inputOf(shifted!, 'HRV').offsetSource, isNot('paired'));

      // 3. Matching sleep windows (within 30 min) -> confirmed same wake night -> paired!
      const day3 = '2026-04-17';
      await _putNativeDay(day3, lnHrv: 4.20, rhr: 53.0, resp: 14.0);
      await _putWhoopRefs(
        whoopOverlap5,
        withWindows: true,
        windowShiftSec: 1800,
      );
      final matched = await readSeedRecovery(
        day3,
        home: _eligibleHome(day3),
        vitalsOnly: false,
      );
      expect(matched, isNotNull);
      expect(_inputOf(matched!, 'HRV').offsetSource, 'paired');
      expect(_inputOf(matched, 'HRV').offset, closeTo(0.20, 1e-12));
    });

    test('fully native takeover and retroactive lost coverage immediately hide cached seed', () async {
      await _putNativeDay(
        targetDay,
        lnHrv: tonight.lnHrv,
        rhr: tonight.rhr,
        resp: tonight.resp,
      );
      await _putWhoopRefs(_makeNights(targetDay, count: 14, startBack: 1));
      final nextDay = dayLabelBefore(targetDay, -1)!;

      final seeded = await readSeedRecovery(
        targetDay,
        home: _eligibleHome(targetDay),
        vitalsOnly: false,
      );
      expect(seeded, isNotNull);
      expect((await SeedStore.published(targetDay, nextDay)).keys, [targetDay]);

      // Native Recovery publishes on disk -> both readSeedRecovery and week strip yield immediately.
      await _putNativeDay(
        targetDay,
        lnHrv: tonight.lnHrv,
        rhr: tonight.rhr,
        resp: tonight.resp,
        readiness: 76.0,
      );
      expect(
        await readSeedRecovery(
          targetDay,
          home: _eligibleHome(
            targetDay,
            readiness: const Metric(value: 76, confidence: 0.8),
          ),
          vitalsOnly: false,
        ),
        isNull,
      );
      expect(await SeedStore.published(targetDay, nextDay), isEmpty);

      // Retroactive partial row on another seeded day also invalidates week strip.
      const day2 = '2026-04-16';
      await _putNativeDay(day2, lnHrv: 4.10, rhr: 55.0, resp: 14.2);
      final seeded2 = await readSeedRecovery(
        day2,
        home: _eligibleHome(day2),
        vitalsOnly: false,
      );
      expect(seeded2, isNotNull);
      await _putNativeDay(day2, lnHrv: 4.10, rhr: 55.0, resp: 14.2, partial: true);
      expect(
        await SeedStore.published(day2, dayLabelBefore(day2, -1)!),
        isEmpty,
      );
    });

    test('racing publication returns the same frozen winner and ResetGate aborts cleanly', () async {
      await _putNativeDay(
        targetDay,
        lnHrv: tonight.lnHrv,
        rhr: tonight.rhr,
        resp: tonight.resp,
      );
      await _putWhoopRefs(_makeNights(targetDay, count: 14, startBack: 1));

      final results = await Future.wait([
        readSeedRecovery(
          targetDay,
          home: _eligibleHome(targetDay),
          vitalsOnly: false,
        ),
        readSeedRecovery(
          targetDay,
          home: _eligibleHome(targetDay),
          vitalsOnly: false,
        ),
      ]);
      expect(results[0], isNotNull);
      expect(results[1], isNotNull);
      expect(results[0]!.score, results[1]!.score);
      expect(results[0]!.inputs, results[1]!.inputs);

      // Active ResetGate aborts safely without throwing or writing.
      const resetDay = '2026-04-18';
      await _putNativeDay(resetDay, lnHrv: 4.10, rhr: 55.0, resp: 14.2);
      ResetGate.enter();
      try {
        expect(
          await readSeedRecovery(
            resetDay,
            home: _eligibleHome(resetDay),
            vitalsOnly: false,
          ),
          isNull,
        );
      } finally {
        ResetGate.leave();
      }
      expect(
        await LocalDb.rymeSeeds(resetDay, dayLabelBefore(resetDay, -1)!),
        isEmpty,
      );
    });
  });

  group('seed_copy locked strings and jargon guard', () {
    test('badge, input splits, offsets, and refusals match locked wording', () {
      expect(kSeedDialNote, 'Seeded');
      expect(
        seedBadgeText(1),
        'Calibrating · seeded from WHOOP · 1/14 native nights',
      );
      expect(
        seedBadgeText(8),
        'Calibrating · seeded from WHOOP · 8/14 native nights',
      );
      expect(
        seedBadgeText(20),
        'Calibrating · seeded from WHOOP · 14/14 native nights',
      );

      const hrvIn = (
        label: 'HRV',
        offset: 0.1,
        offsetSource: 'paired',
        seedNights: 9,
        nativeNights: 5,
        refusal: null,
      );
      const rhrIn = (
        label: 'RHR',
        offset: -2.4,
        offsetSource: 'level',
        seedNights: 7,
        nativeNights: 7,
        refusal: null,
      );
      const rrIn = (
        label: 'RR',
        offset: 0.0,
        offsetSource: 'none',
        seedNights: 14,
        nativeNights: 0,
        refusal: null,
      );
      const nativeIn = (
        label: 'HRV',
        offset: null,
        offsetSource: 'native',
        seedNights: 0,
        nativeNights: 14,
        refusal: null,
      );

      expect(seedInputCountsText(hrvIn), '5 own · 9 WHOOP');
      expect(seedInputsHaveMixedCounts([hrvIn, rhrIn]), isTrue);
      expect(seedInputsHaveMixedCounts([hrvIn, hrvIn]), isFalse);
      expect(seedOffsetValueText(hrvIn), '+11%');
      expect(seedOffsetValueText(rhrIn), '-2.4 bpm');
      expect(seedOffsetValueText(rrIn), '0.0 rpm');
      expect(seedOffsetValueText(nativeIn), '—');
    });

    test('all user-facing seed copy stays free of banned jargon', () {
      final sampleSeed = (
        day: targetDay,
        score: 72.0,
        nativeNights: 5,
        inputs: const [
          (
            label: 'HRV',
            offset: 0.1,
            offsetSource: 'paired',
            seedNights: 9,
            nativeNights: 5,
            refusal: null,
          ),
          (
            label: 'RHR',
            offset: -1.5,
            offsetSource: 'level',
            seedNights: 9,
            nativeNights: 5,
            refusal: null,
          ),
          (
            label: 'RR',
            offset: null,
            offsetSource: 'none',
            seedNights: 0,
            nativeNights: 5,
            refusal: 'large_gap',
          ),
        ],
        drivers: const [(label: 'HRV', contribution: 0.4)],
      );

      final allCopy = <String>[
        kSeedDialNote,
        kSeedEstimateLabel,
        kSeedExplainerTitle,
        kSeedLearnMoreAction,
        kSeedDoneAction,
        kSeedInputsHeading,
        kSeedDriversHeading,
        kSeedHowItWorksHeading,
        kSeedEstimateDisclosure,
        kSeedTakeoverNote,
        kSeedNativeScopeNote,
        kSeedLevelCaveat,
        kSeedVendorNote,
        kSeedMixedCountsNote,
        kSeedToggleTitle,
        kSeedToggleSubtitle,
        kSeedToggleSaveFailed,
        kSeedAbsentInsufficientHistory,
        kSeedAbsentProvisional,
        kSeedAbsentImportedDay,
        kSeedAbsentVitalsOnly,
        kSeedAbsentDisabled,
        kSeedAbsentStorageError,
        kSeedAbsentNotEligible,
        seedBadgeText(1),
        seedBadgeText(14),
        for (final label in const ['HRV', 'RHR', 'RR']) ...[
          seedInputDisplayName(label),
          seedInputShortName(label),
        ],
        for (final src in const ['paired', 'level', 'none', 'native', 'other']) ...[
          seedOffsetSourceLabel(src),
          seedOffsetSourceExplanation(src),
        ],
        for (final ref in const [
          'missing_tonight',
          'insufficient_history',
          'large_gap',
          'degenerate_reference',
          'low_dispersion',
          'unusable_baseline',
          'other',
        ])
          seedRefusalText(ref),
        for (final inp in sampleSeed.inputs) ...[
          seedInputCountsText(inp),
          seedOffsetValueText(inp),
        ],
        seedUsedInputsSummary(sampleSeed),
      ];

      final hits = <String>[
        for (final s in allCopy)
          if (_bannedJargon.hasMatch(s))
            '$s -> ${_bannedJargon.firstMatch(s)!.group(0)}',
      ];
      expect(hits, isEmpty);
    });
  });
}
