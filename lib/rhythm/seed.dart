// Provisional Day-1 Recovery seed engine (Ryme read/overlay layer, Slice E1).
//
// Calls pinned `openstrap_analytics` `readinessComposite` with a mixed native +
// WHOOP reference baseline while the user's band builds 14 native nights.
// Never writes to `day_result` or `metric_series`, never modifies canonical
// baselines, and never includes skin temperature.

import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:openstrap_analytics/onehz.dart' as ana;

import '../compute/derivation_engine.dart' show kAlgoVersion;
import '../compute/inputs/garmin_inputs.dart' show methodFamily;
import '../compute/onehz_pipeline.dart' show headlineReadinessScalar;
import '../data/day_label.dart' show dayLabelBefore;
import '../data/db.dart' show LocalDb, RymeWriteGuard;
import '../data/series_codec.dart' show SeriesCodec;
import '../models/metric.dart' show baselineCountsFromNote;
import '../state/prefs.dart' show Prefs;
import '../state/vitals_only.dart' show VitalsOnlyMode;
import '../sync/reset_gate.dart' show ResetGate;
import '../ui2/screens/home_screen.dart' show HomeData, HomeRingKind;
import 'calibration.dart' show PersonalDials;

/// Schema/model version of serialized `ryme_seed` entries. Bump whenever the
/// seed algorithm or stored JSON semantics change so incompatible cached rows
/// replace transactionally on next read.
const int kSeedModelVersion = 1;

/// Trailing calendar-day cap for WHOOP reference nights and same-night pairs.
const int kSeedWhoopMaxAgeDays = 90;

/// Minimum same-night pairs required for paired method-offset estimation.
const int kSeedPairedMinNights = 5;

/// Minimum native nights required for shrunk level-alignment estimation.
const int kSeedLevelMinNights = 3;

/// Shrinkage denominator offset `n / (n + k)` for level alignment.
const int kSeedLevelShrinkage = 3;

/// Minimum native nights before the 3-MAD large-gap refusal guard activates.
const int kSeedGapRefusalMinNights = 5;

/// Multiplier on scaled `ana.mad(W_k)` for the large-gap refusal guard.
const double kSeedGapRefusalMadMultiple = 3.0;

/// Maximum wake-time separation (seconds) for cross-source same-night matching.
const int _kPairMaxWakeDiffSec = 4 * 3600;

/// Minimum fraction of the shorter sleep window that must overlap for a
/// cross-source pair to be treated as the same wake night.
const double _kPairMinOverlapFraction = 0.5;

/// One night's physiological values used by the provisional Recovery seed.
typedef SeedNight = ({String day, double? lnHrv, double? rhr, double? resp});

/// Per-input provenance and alignment record exposed to the explainer sheet.
typedef SeedInput = ({
  String label,
  double? offset,
  String offsetSource,
  int seedNights,
  int nativeNights,
  String? refusal,
});

/// Frozen provisional Recovery score for a single wake date.
typedef SeedRecovery = ({
  String day,
  double score,
  int nativeNights,
  List<SeedInput> inputs,
  List<({String label, double contribution})> drivers,
});

/// Pure provisional Recovery computation over pre-validated native and WHOOP
/// nights strictly before [tonight.day].
///
/// Calls `openstrap_analytics` `readinessComposite` with all three band input
/// descriptors (`HRV`, `RHR`, `RR`) and `compositeZHistory: const []`, then
/// gates publication through `headlineReadinessScalar`. Never passes skin
/// temperature and never invents readiness math.
SeedRecovery? seededRecovery({
  required SeedNight tonight,
  required List<SeedNight> nativePrior,
  required List<SeedNight> whoopPrior,
}) {
  final day = tonight.day;
  final cutoff90 = dayLabelBefore(day, kSeedWhoopMaxAgeDays);
  if (cutoff90 == null || dayLabelBefore(day, 0) != day) return null;

  // Deduplicate by calendar date strictly before `day` so duplicate rows never
  // inflate native, seed, or pair counts.
  final nativeByDay = <String, SeedNight>{};
  for (final n in nativePrior) {
    if (!_isValidPriorDate(n.day, before: day)) continue;
    final clean = _sanitizeNight(n);
    if (!_hasAnyValue(clean)) continue;
    nativeByDay[n.day] = clean;
  }

  // WHOOP candidates and same-night pairs are bounded to `dayLabelBefore(d, 90)`.
  final whoopByDay = <String, SeedNight>{};
  for (final w in whoopPrior) {
    if (!_isValidPriorDate(w.day, before: day)) continue;
    if (w.day.compareTo(cutoff90) < 0) continue;
    final clean = _sanitizeNight(w);
    if (!_hasAnyValue(clean)) continue;
    whoopByDay[w.day] = clean;
  }

  final nativeDatesDesc = nativeByDay.keys.toList()
    ..sort((a, b) => b.compareTo(a));
  final whoopDatesDesc = whoopByDay.keys.toList()
    ..sort((a, b) => b.compareTo(a));

  final tonightClean = _sanitizeNight(tonight);
  if (!_hasAnyValue(tonightClean)) return null;

  final hrvPrep = _prepareInput(
    label: 'HRV',
    tonightValue: tonightClean.lnHrv,
    nativeByDay: nativeByDay,
    nativeDatesDesc: nativeDatesDesc,
    whoopByDay: whoopByDay,
    whoopDatesDesc: whoopDatesDesc,
    cutoff90: cutoff90,
    extract: (n) => n.lnHrv,
  );
  final rhrPrep = _prepareInput(
    label: 'RHR',
    tonightValue: tonightClean.rhr,
    nativeByDay: nativeByDay,
    nativeDatesDesc: nativeDatesDesc,
    whoopByDay: whoopByDay,
    whoopDatesDesc: whoopDatesDesc,
    cutoff90: cutoff90,
    extract: (n) => n.rhr,
  );
  final respPrep = _prepareInput(
    label: 'RR',
    tonightValue: tonightClean.resp,
    nativeByDay: nativeByDay,
    nativeDatesDesc: nativeDatesDesc,
    whoopByDay: whoopByDay,
    whoopDatesDesc: whoopDatesDesc,
    cutoff90: cutoff90,
    extract: (n) => n.resp,
  );

  // Pass ALL THREE band descriptors (null + empty baseline when refused) so
  // grouped autonomic weighting (HRV + RHR = 0.70) matches the native engine.
  final composite = ana.readinessComposite(
    [
      ana.hrvInput(hrvPrep.value, hrvPrep.baseline),
      ana.rhrInput(rhrPrep.value, rhrPrep.baseline),
      ana.respInput(respPrep.value, respPrep.baseline),
    ],
    compositeZHistory: const [],
  );

  final score = headlineReadinessScalar(composite);
  if (score == null || !score.isFinite) return null;

  final surviving = composite.inputs_used.toSet();
  final preps = [hrvPrep, rhrPrep, respPrep];
  final finalInputs = <SeedInput>[];
  var usedWhoop = false;

  for (final prep in preps) {
    final inp = prep.meta;
    if (prep.value != null && !surviving.contains(inp.label)) {
      // Composite itself refused this input (e.g., RHR baseline dispersion
      // below quantum or constant baseline). Surface the refusal honestly and
      // never count it as using WHOOP seed nights.
      final note = composite.note ?? '';
      final isQuantum = note.contains(
        '${inp.label}: baseline_dispersion_below_quantum',
      );
      finalInputs.add((
        label: inp.label,
        offset: null,
        offsetSource: inp.offsetSource,
        seedNights: 0,
        nativeNights: inp.nativeNights,
        refusal: isQuantum ? 'low_dispersion' : 'unusable_baseline',
      ));
    } else {
      if (surviving.contains(inp.label) && inp.seedNights > 0) {
        usedWhoop = true;
      }
      finalInputs.add(inp);
    }
  }

  // At least one surviving composite input must actually have used WHOOP
  // nights; when native history alone suffices, the overlay abstains.
  if (!usedWhoop) return null;

  final drivers = <({String label, double contribution})>[
    for (final d in composite.drivers ?? const <ana.Driver>[])
      if (d.contribution.isFinite)
        (label: d.label, contribution: d.contribution),
  ];

  // Distinct eligible native nights including tonight, capped at 14.
  final distinctNativeProgress = math.min(
    ana.readinessCompositeMinBaseline,
    nativeByDay.length + 1,
  );

  return (
    day: day,
    score: score,
    nativeNights: distinctNativeProgress,
    inputs: List.unmodifiable(finalInputs),
    drivers: List.unmodifiable(drivers),
  );
}

typedef _PreparedInput = ({
  double? value,
  List<double> baseline,
  SeedInput meta,
});

_PreparedInput _prepareInput({
  required String label,
  required double? tonightValue,
  required Map<String, SeedNight> nativeByDay,
  required List<String> nativeDatesDesc,
  required Map<String, SeedNight> whoopByDay,
  required List<String> whoopDatesDesc,
  required String cutoff90,
  required double? Function(SeedNight) extract,
}) {
  const minBase = ana.readinessCompositeMinBaseline;

  // Collect native values newest-first, capped at 14.
  final nativeValues = <double>[];
  for (final d in nativeDatesDesc) {
    if (nativeValues.length >= minBase) break;
    final v = extract(nativeByDay[d]!);
    if (v != null && v.isFinite) nativeValues.add(v);
  }
  final nCount = nativeValues.length;

  if (tonightValue == null || !tonightValue.isFinite) {
    return (
      value: null,
      baseline: const [],
      meta: (
        label: label,
        offset: null,
        offsetSource: 'none',
        seedNights: 0,
        nativeNights: nCount,
        refusal: 'missing_tonight',
      ),
    );
  }

  // A complete native input keeps all 14 native observations with no vendor
  // adjustment.
  if (nCount >= minBase) {
    return (
      value: tonightValue,
      baseline: List.unmodifiable(nativeValues),
      meta: (
        label: label,
        offset: null,
        offsetSource: 'native',
        seedNights: 0,
        nativeNights: minBase,
        refusal: null,
      ),
    );
  }

  // Derive same-night paired observations by joining dates BEFORE dropping
  // overlapping dates from WHOOP seed candidates. Both are bounded to 90 days.
  final pairDiffs = <double>[];
  for (final d in nativeDatesDesc) {
    if (d.compareTo(cutoff90) < 0) break;
    final wNight = whoopByDay[d];
    if (wNight == null) continue;
    final nv = extract(nativeByDay[d]!);
    final wv = extract(wNight);
    if (nv != null && nv.isFinite && wv != null && wv.isFinite) {
      pairDiffs.add(nv - wv);
    }
  }

  // WHOOP seed nights: strictly before `day`, within 90 days, on dates with NO
  // native night at all, newest first.
  final whoopSeedValues = <double>[];
  for (final d in whoopDatesDesc) {
    if (nativeByDay.containsKey(d)) continue;
    final wv = extract(whoopByDay[d]!);
    if (wv != null && wv.isFinite) whoopSeedValues.add(wv);
  }

  final need = minBase - nCount;
  if (whoopSeedValues.length < need) {
    return (
      value: null,
      baseline: const [],
      meta: (
        label: label,
        offset: null,
        offsetSource: 'none',
        seedNights: 0,
        nativeNights: nCount,
        refusal: 'insufficient_history',
      ),
    );
  }

  final double delta;
  final String offsetSource;

  if (pairDiffs.length >= kSeedPairedMinNights) {
    final medDiff = ana.median(pairDiffs);
    if (medDiff == null || !medDiff.isFinite) {
      return (
        value: null,
        baseline: const [],
        meta: (
          label: label,
          offset: null,
          offsetSource: 'paired',
          seedNights: 0,
          nativeNights: nCount,
          refusal: 'degenerate_reference',
        ),
      );
    }
    delta = medDiff;
    offsetSource = 'paired';
  } else if (nCount >= kSeedLevelMinNights) {
    final medN = ana.median(nativeValues);
    final medW = ana.median(whoopSeedValues);
    if (medN == null || !medN.isFinite || medW == null || !medW.isFinite) {
      return (
        value: null,
        baseline: const [],
        meta: (
          label: label,
          offset: null,
          offsetSource: 'level',
          seedNights: 0,
          nativeNights: nCount,
          refusal: 'degenerate_reference',
        ),
      );
    }
    if (nCount >= kSeedGapRefusalMinNights) {
      final madW = ana.mad(whoopSeedValues);
      if (madW == null || !madW.isFinite || madW <= 0) {
        return (
          value: null,
          baseline: const [],
          meta: (
            label: label,
            offset: null,
            offsetSource: 'level',
            seedNights: 0,
            nativeNights: nCount,
            refusal: 'degenerate_reference',
          ),
        );
      }
      if ((medN - medW).abs() > kSeedGapRefusalMadMultiple * madW) {
        return (
          value: null,
          baseline: const [],
          meta: (
            label: label,
            offset: null,
            offsetSource: 'level',
            seedNights: 0,
            nativeNights: nCount,
            refusal: 'large_gap',
          ),
        );
      }
    }
    delta = (nCount / (nCount + kSeedLevelShrinkage)) * (medN - medW);
    offsetSource = 'level';
  } else {
    delta = 0.0;
    offsetSource = 'none';
  }

  final baseline = <double>[
    for (var i = 0; i < need; i++) whoopSeedValues[i] + delta,
    ...nativeValues,
  ];
  assert(baseline.length == minBase);

  return (
    value: tonightValue,
    baseline: List.unmodifiable(baseline),
    meta: (
      label: label,
      offset: delta,
      offsetSource: offsetSource,
      seedNights: need,
      nativeNights: nCount,
      refusal: null,
    ),
  );
}

/// Reads or freezes the provisional Recovery seed for [day].
///
/// Re-checks all eligibility gates before serving any cached seed or computing
/// a new one. Returns `null` when disabled, in Vitals-only mode, when native
/// Recovery already exists or was refused for a non-history reason, on a
/// provisional/imported/incomplete night, or on any storage error.
Future<SeedRecovery?> readSeedRecovery(
  String day, {
  required HomeData home,
  required bool vitalsOnly,
}) async {
  if (!SeedStore.enabled) return null;
  if (vitalsOnly || VitalsOnlyMode.instance.on) return null;

  final cutoff90 = dayLabelBefore(day, kSeedWhoopMaxAgeDays);
  final nextDay = dayLabelBefore(day, -1);
  if (cutoff90 == null || nextDay == null || dayLabelBefore(day, 0) != day) {
    return null;
  }

  if (!homeEligibleForSeed(day, home)) return null;

  try {
    final generation = ResetGate.generation;
    if (ResetGate.active) return null;
    final identity = await LocalDb.storeIdentity();
    final RymeWriteGuard guard = (generation: generation, identity: identity);

    final dayRow = await LocalDb.dayResult(day);
    if (!_isEligibleNativeDayRow(dayRow)) return null;

    final dayPayload = _decodePayload(dayRow!['payload_json']);
    if (!_isEligibleNativePayload(dayPayload, requireAbsentNote: false)) {
      return null;
    }

    final dayAlgo = (dayRow['algo_version'] as num?)?.toInt();
    if (dayAlgo == null) return null;

    final versions = await LocalDb.metricSeriesVersions();
    final versionByDate = <String, Map<String, dynamic>>{
      for (final r in versions)
        if (r['date'] case final String d) d: r,
    };

    final todayVer = versionByDate[day];
    final todayMeta = _extractBandMeta(todayVer, expectedAlgo: dayAlgo);
    if (todayMeta == null) return null;

    // If a compatible frozen seed is already persisted for `day`, return it
    // unchanged without recomputing (late imports cannot move a published seed).
    final existingMap = await LocalDb.rymeSeeds(day, nextDay);
    final existingRaw = existingMap[day];
    if (existingRaw != null) {
      final stored = _decodeStoredSeed(existingRaw);
      if (stored != null &&
          stored.matches(
            day: day,
            algoVersion: dayAlgo,
            engineVersion: kAlgoVersion,
            modelVersion: kSeedModelVersion,
            deviceFamily: todayMeta.deviceFamily,
            family: todayMeta.family,
            coverageDevices: todayMeta.coverageDevices,
            storeIdentity: identity,
          )) {
        return stored.recovery;
      }
    }

    // Gather matching band candidate dates <= `day` so metric_series scans skip
    // older imported history while still finding genuine native nights.
    final candidateDatesDesc = <String>[];
    for (final entry in versionByDate.entries) {
      final d = entry.key;
      if (d.compareTo(day) > 0 || dayLabelBefore(d, 0) != d) continue;
      final meta = _extractBandMeta(entry.value);
      if (meta == null) continue;
      if (meta.family != todayMeta.family ||
          meta.coverageDevices != todayMeta.coverageDevices) {
        continue;
      }
      candidateDatesDesc.add(d);
    }
    candidateDatesDesc.sort((a, b) => b.compareTo(a));
    final seriesFrom = candidateDatesDesc.isEmpty
        ? day
        : candidateDatesDesc.last;

    // Never query `skin_temp_adc` or `ln_rmssd_dev`.
    final results = await Future.wait([
      LocalDb.metricSeries('ln_rmssd', measuredOnly: true, from: seriesFrom),
      LocalDb.metricSeries('rhr', measuredOnly: true, from: seriesFrom),
      LocalDb.metricSeries('resp_rate', measuredOnly: true, from: seriesFrom),
      LocalDb.metricNotOursDates('ln_rmssd'),
      LocalDb.metricNotOursDates('rhr'),
      LocalDb.metricNotOursDates('resp_rate'),
      LocalDb.metricFamilies('ln_rmssd'),
      LocalDb.metricFamilies('rhr'),
      LocalDb.metricFamilies('resp_rate'),
      LocalDb.rymeWhoopRef(from: cutoff90, before: day),
    ]);

    final lnSeries = _seriesMap(
      results[0] as List<Map<String, dynamic>>,
      notOurs: results[3] as Set<String>,
      families: results[6] as Map<String, String>,
      expectedFamily: todayMeta.family,
      positiveOnly: false,
    );
    final rhrSeries = _seriesMap(
      results[1] as List<Map<String, dynamic>>,
      notOurs: results[4] as Set<String>,
      families: results[7] as Map<String, String>,
      expectedFamily: todayMeta.family,
      positiveOnly: true,
    );
    final respSeries = _seriesMap(
      results[2] as List<Map<String, dynamic>>,
      notOurs: results[5] as Set<String>,
      families: results[8] as Map<String, String>,
      expectedFamily: todayMeta.family,
      positiveOnly: true,
    );

    final notOursLn = results[3] as Set<String>;
    final notOursRhr = results[4] as Set<String>;
    final notOursResp = results[5] as Set<String>;
    final famLn = results[6] as Map<String, String>;
    final famRhr = results[7] as Map<String, String>;
    final famResp = results[8] as Map<String, String>;

    final scalars = dayPayload?['scalars'] is Map
        ? (dayPayload!['scalars'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};

    double? todayScalar(
      String key,
      Map<String, double> series,
      Set<String> notOurs,
      Map<String, String> fams, {
      required bool positiveOnly,
    }) {
      if (notOurs.contains(day)) return null;
      final mf = fams[day];
      if (mf != null && mf != todayMeta.family) return null;
      final fromSeries = series[day];
      if (fromSeries != null) return fromSeries;
      final raw = scalars[key];
      if (raw is! num) return null;
      final v = raw.toDouble();
      if (!v.isFinite) return null;
      if (positiveOnly && v <= 0) return null;
      return v;
    }

    final tonight = (
      day: day,
      lnHrv: todayScalar(
        'ln_rmssd',
        lnSeries,
        notOursLn,
        famLn,
        positiveOnly: false,
      ),
      rhr: todayScalar(
        'rhr',
        rhrSeries,
        notOursRhr,
        famRhr,
        positiveOnly: true,
      ),
      resp: todayScalar(
        'resp_rate',
        respSeries,
        notOursResp,
        famResp,
        positiveOnly: true,
      ),
    );
    if (!_hasAnyValue(tonight)) return null;

    // Validate prior native nights against `day_result` (matching algo_version,
    // measured, non-partial, non-skipped) and capture their sleep windows for
    // cross-source pair verification.
    final nativePrior = <SeedNight>[];
    final nativeWindows = <String, ({int onset, int wake})?>{};
    final nativeDateSet = <String>{};

    var countLn = 0;
    var countRhr = 0;
    var countResp = 0;
    const minBase = ana.readinessCompositeMinBaseline;

    for (final d in candidateDatesDesc) {
      if (d == day) continue;
      final within90 = d.compareTo(cutoff90) >= 0;
      if (!within90 &&
          countLn >= minBase &&
          countRhr >= minBase &&
          countResp >= minBase) {
        break;
      }

      final ln = lnSeries[d];
      final rhr = rhrSeries[d];
      final resp = respSeries[d];
      if (ln == null && rhr == null && resp == null) continue;

      final priorRow = await LocalDb.dayResult(d);
      if (priorRow == null) continue;
      final verAlgo = (versionByDate[d]?['algo_version'] as num?)?.toInt();
      final rowAlgo = (priorRow['algo_version'] as num?)?.toInt();
      if (verAlgo == null || rowAlgo == null || verAlgo != rowAlgo) continue;

      final prior = await _priorNight(priorRow);
      if (prior == null) continue;

      nativeDateSet.add(d);
      nativePrior.add((day: d, lnHrv: ln, rhr: rhr, resp: resp));
      if (within90) {
        nativeWindows[d] = prior.window;
      }
      if (ln != null) countLn++;
      if (rhr != null) countRhr++;
      if (resp != null) countResp++;
    }

    // Parse WHOOP reference nights within `[cutoff90, day)`. Never log a
    // non-positive RMSSD. On dates that also have a native night, include the
    // WHOOP night ONLY when both sources carry matching wake windows so pairs
    // describe the same wake night and ambiguous windows are excluded.
    final refRows = results[9] as List<Map<String, Object?>>;
    final whoopPrior = <SeedNight>[];
    for (final r in refRows) {
      final d = r['date'];
      final rawJson = r['json'];
      if (d is! String || rawJson is! String) continue;
      if (!_isValidPriorDate(d, before: day) || d.compareTo(cutoff90) < 0) {
        continue;
      }
      final refMap = _decodeJsonMap(rawJson);
      if (refMap == null) continue;

      if (nativeDateSet.contains(d)) {
        final wWin = _whoopSleepWindow(refMap);
        final nWin = nativeWindows[d];
        if (!_sameWakeNight(nWin, wWin)) continue;
      }

      final night = (
        day: d,
        lnHrv: _lnFromRmssd(refMap['rmssd']),
        rhr: _posFinite(refMap['rhr']),
        resp: _posFinite(refMap['resp']),
      );
      if (_hasAnyValue(night)) {
        whoopPrior.add(night);
      }
    }

    final computed = seededRecovery(
      tonight: tonight,
      nativePrior: nativePrior,
      whoopPrior: whoopPrior,
    );
    if (computed == null) return null;

    final encoded = _encodeStoredSeed(
      recovery: computed,
      algoVersion: dayAlgo,
      engineVersion: kAlgoVersion,
      modelVersion: kSeedModelVersion,
      deviceFamily: todayMeta.deviceFamily,
      family: todayMeta.family,
      coverageDevices: todayMeta.coverageDevices,
      storeIdentity: identity,
    );

    final committedRaw = await LocalDb.publishRymeSeed(
      day,
      encoded,
      guard: guard,
    );
    final committed = _decodeStoredSeed(committedRaw);
    if (committed == null ||
        !committed.matches(
          day: day,
          algoVersion: dayAlgo,
          engineVersion: kAlgoVersion,
          modelVersion: kSeedModelVersion,
          deviceFamily: todayMeta.deviceFamily,
          family: todayMeta.family,
          coverageDevices: todayMeta.coverageDevices,
          storeIdentity: identity,
        )) {
      return null;
    }
    return committed.recovery;
  } catch (_) {
    // Storage or guard failure leaves the existing explanation on screen and
    // lets the next refresh retry cleanly.
    return null;
  }
}

/// Settings toggle and week-strip reader for provisional WHOOP-seeded Recovery.
class SeedStore {
  SeedStore._();

  /// Whether provisional WHOOP-seeded Recovery is enabled (defaults on).
  static bool get enabled => Prefs.rymeSeedEnabled;

  /// Persists the toggle through `Prefs` and bumps `PersonalDials.revision`
  /// only when the platform acknowledges the write.
  static Future<bool> setEnabled(bool on) async {
    final ok = await Prefs.setRymeSeedEnabled(on);
    if (ok) PersonalDials.revision.value++;
    return ok;
  }

  /// Published, compatible, still-eligible seeds in `[from, before)`.
  /// Returns empty immediately when disabled or in Vitals-only mode.
  static Future<Map<String, SeedRecovery>> published(
    String from,
    String before,
  ) async {
    if (!enabled || VitalsOnlyMode.instance.on) return const {};
    if (from.compareTo(before) >= 0) return const {};

    try {
      final raw = await LocalDb.rymeSeeds(from, before);
      if (raw.isEmpty) return const {};

      final identity = await LocalDb.storeIdentity();
      final versions = await LocalDb.metricSeriesVersions();
      final versionByDate = <String, Map<String, dynamic>>{
        for (final r in versions)
          if (r['date'] case final String d) d: r,
      };

      final out = <String, SeedRecovery>{};
      for (final entry in raw.entries) {
        final day = entry.key;
        final stored = _decodeStoredSeed(entry.value);
        if (stored == null) continue;
        if (stored.recovery.day != day) continue;
        if (stored.storeIdentity != identity ||
            stored.engineVersion != kAlgoVersion ||
            stored.modelVersion != kSeedModelVersion) {
          continue;
        }

        final dayRow = await LocalDb.dayResult(day);
        if (!_isEligibleNativeDayRow(dayRow)) continue;
        final dayAlgo = (dayRow!['algo_version'] as num?)?.toInt();
        if (dayAlgo == null || dayAlgo != stored.algoVersion) continue;

        final payload = _decodePayload(dayRow['payload_json']);
        if (!_isEligibleNativePayload(payload, requireAbsentNote: false)) {
          continue;
        }

        final meta = _extractBandMeta(versionByDate[day], expectedAlgo: dayAlgo);
        if (meta == null) continue;
        if (meta.deviceFamily != stored.deviceFamily ||
            meta.family != stored.family ||
            meta.coverageDevices != stored.coverageDevices) {
          continue;
        }

        out[day] = stored.recovery;
      }
      return Map.unmodifiable(out);
    } catch (_) {
      return const {};
    }
  }
}

// ── Eligibility & Provenance Helpers ─────────────────────────────────────────

const _overnightRings = <HomeRingKind>{
  HomeRingKind.recovery,
  HomeRingKind.restingHr,
  HomeRingKind.hrv,
  HomeRingKind.sleep,
};

/// Apply the same gates to an in-memory estimate during an async refresh.
bool homeEligibleForSeed(String day, HomeData home) {
  if (home.dayId != day) return false;
  if (home.readiness.value != null) return false;
  if (home.whoopExport != null) return false;
  if (home.heldOverNight != null) return false;
  if (home.recoveryState == 'night_in_progress' ||
      home.recoveryState == 'provisional') {
    return false;
  }
  if (home.sleepProvisional ||
      home.rhrProvisional ||
      home.hrvProvisional ||
      home.respProvisional ||
      home.skinTempProvisional) {
    return false;
  }
  if (home.pendingRings.any(_overnightRings.contains) ||
      home.failedRings.any(_overnightRings.contains)) {
    return false;
  }
  return _isEligibleAbsence(
    readinessNote: home.readiness.note,
    absentDiag: home.absentDiag,
  );
}

bool _isEligibleAbsence({
  String? readinessNote,
  Map<String, dynamic>? absentDiag,
}) {
  final diagNote = absentDiag?['note']?.toString();
  if (_isUnstableNote(readinessNote) || _isUnstableNote(diagNote)) {
    return false;
  }
  final note = (diagNote != null && diagNote.isNotEmpty)
      ? diagNote
      : readinessNote;
  if (note == null || note.isEmpty) return false;

  if (note.contains('need_baseline:')) {
    if (absentDiag != null && _hasPerInputDiag(absentDiag)) {
      return _hasMeasuredShortBandInput(absentDiag);
    }
    final counts = baselineCountsFromNote(note);
    return counts != null && counts.have < counts.need;
  }

  if (note.contains('need_inputs:')) {
    if (absentDiag == null) return false;
    return _hasMeasuredShortBandInput(absentDiag);
  }

  return false;
}

bool _isUnstableNote(String? note) =>
    note != null && note.contains('unstable_baseline:');

bool _hasPerInputDiag(Map<String, dynamic> diag) =>
    diag['hrv'] is Map || diag['rhr'] is Map || diag['resp'] is Map;

bool _hasMeasuredShortBandInput(Map<String, dynamic> diag) {
  for (final key in const ['hrv', 'rhr', 'resp']) {
    final entry = diag[key];
    if (entry is! Map) continue;
    if (entry['value'] != true) continue;
    final have = (entry['baseline_n'] as num?)?.toInt();
    if (have != null && have < ana.readinessCompositeMinBaseline) {
      return true;
    }
  }
  return false;
}

bool _isEligibleNativeDayRow(Map<String, dynamic>? row) {
  if (!_isValidPriorNativeDayRow(row)) return false;
  // Native Readiness on disk takes precedence immediately.
  if (row!['readiness'] != null) return false;
  return true;
}

// A history scan can touch months of full day bundles. Keep their curves
// off the UI isolate and return only the window needed for same-night pairs.
Future<({({int onset, int wake})? window})?> _priorNight(
  Map<String, dynamic> row,
) => Isolate.run(() {
  if (!_isValidPriorNativeDayRow(row)) return null;
  final payload = _decodePayload(row['payload_json']);
  if (payload == null || payload['imported'] == true) return null;
  if (payload['source'] is String && payload['source'] != 'band') return null;
  return (window: _nativeSleepWindow(payload),);
});

bool _isValidPriorNativeDayRow(Map<String, dynamic>? row) {
  if (row == null) return false;
  if (((row['partial'] as num?)?.toInt() ?? 0) != 0) return false;
  if (((row['skipped'] as num?)?.toInt() ?? 0) != 0) return false;
  if (!LocalDb.isMeasuredDayRow(row)) return false;
  return true;
}

bool _isEligibleNativePayload(
  Map<String, dynamic>? payload, {
  required bool requireAbsentNote,
}) {
  if (payload == null) return false;
  if (payload['imported'] == true || payload['skipped'] == true) return false;
  if (payload['source'] is String && payload['source'] != 'band') return false;

  final scalars = payload['scalars'];
  if (scalars is Map && scalars['readiness'] != null) return false;

  final diagRaw = payload['readiness_absent_diag'];
  final diag = diagRaw is Map ? diagRaw.cast<String, dynamic>() : null;

  String? compositeNote;
  final clinical = payload['clinical'];
  if (clinical is Map) {
    final rc = clinical['readiness_composite'];
    if (rc is Map) {
      // Metric.absent.toJson() emits a dash, not a null value.
      if (rc['provisional'] == true ||
          (rc['value'] != null && rc['value'] != '—')) {
        return false;
      }
      compositeNote = rc['note']?.toString();
    }
  }

  if (diag != null) {
    return _isEligibleAbsence(readinessNote: compositeNote, absentDiag: diag);
  }
  if (compositeNote != null) {
    return _isEligibleAbsence(readinessNote: compositeNote);
  }
  return !requireAbsentNote;
}

typedef _BandMeta = ({
  String deviceFamily,
  String family,
  String coverageDevices,
});

_BandMeta? _extractBandMeta(
  Map<String, dynamic>? versionRow, {
  int? expectedAlgo,
}) {
  if (versionRow == null) return null;
  if (expectedAlgo != null) {
    final algo = (versionRow['algo_version'] as num?)?.toInt();
    if (algo == null || algo != expectedAlgo) return null;
  }
  if (versionRow['source'] != 'band') return null;

  final deviceFamily = versionRow['device_family'];
  if (deviceFamily is! String || deviceFamily.isEmpty) return null;
  final fam = methodFamily(deviceFamily);
  if (fam == null || fam.isEmpty) return null;

  final cov = versionRow['coverage_devices'];
  // Empty string is the primary band; NULL is unrecorded; comma means multiple
  // contributors.
  if (cov is! String || cov.contains(',')) return null;

  return (deviceFamily: deviceFamily, family: fam, coverageDevices: cov);
}

Map<String, double> _seriesMap(
  List<Map<String, dynamic>> rows, {
  required Set<String> notOurs,
  required Map<String, String> families,
  required String expectedFamily,
  required bool positiveOnly,
}) {
  final out = <String, double>{};
  for (final r in rows) {
    final d = r['date'];
    final raw = r['value'];
    if (d is! String || d.isEmpty || raw is! num) continue;
    if (notOurs.contains(d)) continue;
    final mf = families[d];
    if (mf != null && mf != expectedFamily) continue;
    final v = raw.toDouble();
    if (!v.isFinite) continue;
    if (positiveOnly && v <= 0) continue;
    out[d] = v;
  }
  return out;
}

// ── Cross-Source Sleep Window Matching ───────────────────────────────────────

({int onset, int wake})? _nativeSleepWindow(Map<String, dynamic> payload) {
  final sleep = payload['sleep'];
  if (sleep is! Map) return null;
  final window = sleep['window'];
  if (window is! Map) return null;
  final value = window['value'];
  if (value is! Map) return null;
  final onsetMs = value['onset_ms'];
  final offsetMs = value['offset_ms'];
  if (onsetMs is! num || offsetMs is! num) return null;
  final onset = onsetMs.toInt() ~/ 1000;
  final wake = offsetMs.toInt() ~/ 1000;
  if (onset <= 0 || wake <= onset) return null;
  return (onset: onset, wake: wake);
}

({int onset, int wake})? _whoopSleepWindow(Map<String, dynamic> ref) {
  final onsetRaw = ref['sleepOnset'];
  final wakeRaw = ref['sleepWake'];
  if (onsetRaw is! num || wakeRaw is! num) return null;
  final onset = onsetRaw.toInt();
  final wake = wakeRaw.toInt();
  if (onset <= 0 || wake <= onset) return null;
  return (onset: onset, wake: wake);
}

bool _sameWakeNight(
  ({int onset, int wake})? nativeWin,
  ({int onset, int wake})? whoopWin,
) {
  if (nativeWin == null || whoopWin == null) return false;
  if ((nativeWin.wake - whoopWin.wake).abs() > _kPairMaxWakeDiffSec) {
    return false;
  }
  final overlapStart = math.max(nativeWin.onset, whoopWin.onset);
  final overlapEnd = math.min(nativeWin.wake, whoopWin.wake);
  final overlap = overlapEnd - overlapStart;
  if (overlap <= 0) return false;
  final minDur = math.min(
    nativeWin.wake - nativeWin.onset,
    whoopWin.wake - whoopWin.onset,
  );
  if (minDur <= 0) return false;
  return overlap >= minDur * _kPairMinOverlapFraction;
}

// ── Sanitization & JSON Codec ────────────────────────────────────────────────

bool _isValidPriorDate(String d, {required String before}) =>
    d.isNotEmpty && d.compareTo(before) < 0 && dayLabelBefore(d, 0) == d;

SeedNight _sanitizeNight(SeedNight n) => (
  day: n.day,
  lnHrv: n.lnHrv != null && n.lnHrv!.isFinite ? n.lnHrv : null,
  rhr: n.rhr != null && n.rhr!.isFinite && n.rhr! > 0 ? n.rhr : null,
  resp: n.resp != null && n.resp!.isFinite && n.resp! > 0 ? n.resp : null,
);

bool _hasAnyValue(SeedNight n) =>
    n.lnHrv != null || n.rhr != null || n.resp != null;

double? _lnFromRmssd(Object? raw) {
  if (raw is! num) return null;
  final v = raw.toDouble();
  if (!v.isFinite || v <= 0) return null;
  final ln = math.log(v);
  return ln.isFinite ? ln : null;
}

double? _posFinite(Object? raw) {
  if (raw is! num) return null;
  final v = raw.toDouble();
  return v.isFinite && v > 0 ? v : null;
}

Map<String, dynamic>? _decodePayload(Object? raw) {
  if (raw is! String || raw.isEmpty) return null;
  return SeriesCodec.decodePayloadJson(raw);
}

Map<String, dynamic>? _decodeJsonMap(String raw) {
  try {
    final decoded = jsonDecode(raw);
    return decoded is Map ? decoded.cast<String, dynamic>() : null;
  } catch (_) {
    return null;
  }
}

String _encodeStoredSeed({
  required SeedRecovery recovery,
  required int algoVersion,
  required int engineVersion,
  required int modelVersion,
  required String deviceFamily,
  required String family,
  required String coverageDevices,
  required String storeIdentity,
}) => jsonEncode({
  'day': recovery.day,
  'algo_version': algoVersion,
  'engine_version': engineVersion,
  'model_version': modelVersion,
  'device_family': deviceFamily,
  'family': family,
  'coverage_devices': coverageDevices,
  'store_identity': storeIdentity,
  'score': recovery.score,
  'native_nights': recovery.nativeNights,
  'inputs': [
    for (final inp in recovery.inputs)
      {
        'label': inp.label,
        'offset': inp.offset,
        'offset_source': inp.offsetSource,
        'seed_nights': inp.seedNights,
        'native_nights': inp.nativeNights,
        'refusal': inp.refusal,
      },
  ],
  'drivers': [
    for (final d in recovery.drivers)
      {'label': d.label, 'contribution': d.contribution},
  ],
});

class _StoredSeed {
  final SeedRecovery recovery;
  final int algoVersion;
  final int engineVersion;
  final int modelVersion;
  final String deviceFamily;
  final String family;
  final String coverageDevices;
  final String storeIdentity;

  const _StoredSeed({
    required this.recovery,
    required this.algoVersion,
    required this.engineVersion,
    required this.modelVersion,
    required this.deviceFamily,
    required this.family,
    required this.coverageDevices,
    required this.storeIdentity,
  });

  bool matches({
    required String day,
    required int algoVersion,
    required int engineVersion,
    required int modelVersion,
    required String deviceFamily,
    required String family,
    required String coverageDevices,
    required String storeIdentity,
  }) =>
      recovery.day == day &&
      this.algoVersion == algoVersion &&
      this.engineVersion == engineVersion &&
      this.modelVersion == modelVersion &&
      this.deviceFamily == deviceFamily &&
      this.family == family &&
      this.coverageDevices == coverageDevices &&
      this.storeIdentity == storeIdentity;
}

_StoredSeed? _decodeStoredSeed(String raw) {
  final m = _decodeJsonMap(raw);
  if (m == null) return null;

  final day = m['day'];
  final algoVersion = m['algo_version'];
  final engineVersion = m['engine_version'];
  final modelVersion = m['model_version'];
  final deviceFamily = m['device_family'];
  final family = m['family'];
  final coverageDevices = m['coverage_devices'];
  final storeIdentity = m['store_identity'];
  final scoreRaw = m['score'];
  final nativeNightsRaw = m['native_nights'];
  final inputsRaw = m['inputs'];
  final driversRaw = m['drivers'];

  if (day is! String ||
      algoVersion is! int ||
      engineVersion is! int ||
      modelVersion is! int ||
      deviceFamily is! String ||
      family is! String ||
      coverageDevices is! String ||
      storeIdentity is! String ||
      scoreRaw is! num ||
      !scoreRaw.toDouble().isFinite ||
      nativeNightsRaw is! int ||
      inputsRaw is! List ||
      driversRaw is! List) {
    return null;
  }

  final inputs = <SeedInput>[];
  for (final item in inputsRaw) {
    if (item is! Map) return null;
    final label = item['label'];
    final offsetRaw = item['offset'];
    final offsetSource = item['offset_source'];
    final seedNights = item['seed_nights'];
    final nativeNights = item['native_nights'];
    final refusal = item['refusal'];
    if (label is! String ||
        offsetSource is! String ||
        seedNights is! int ||
        nativeNights is! int ||
        (refusal != null && refusal is! String)) {
      return null;
    }
    double? offset;
    if (offsetRaw != null) {
      if (offsetRaw is! num || !offsetRaw.toDouble().isFinite) return null;
      offset = offsetRaw.toDouble();
    }
    inputs.add((
      label: label,
      offset: offset,
      offsetSource: offsetSource,
      seedNights: seedNights,
      nativeNights: nativeNights,
      refusal: refusal as String?,
    ));
  }

  final drivers = <({String label, double contribution})>[];
  for (final item in driversRaw) {
    if (item is! Map) return null;
    final label = item['label'];
    final contrib = item['contribution'];
    if (label is! String ||
        contrib is! num ||
        !contrib.toDouble().isFinite) {
      return null;
    }
    drivers.add((label: label, contribution: contrib.toDouble()));
  }

  return _StoredSeed(
    recovery: (
      day: day,
      score: scoreRaw.toDouble(),
      nativeNights: nativeNightsRaw,
      inputs: List.unmodifiable(inputs),
      drivers: List.unmodifiable(drivers),
    ),
    algoVersion: algoVersion,
    engineVersion: engineVersion,
    modelVersion: modelVersion,
    deviceFamily: deviceFamily,
    family: family,
    coverageDevices: coverageDevices,
    storeIdentity: storeIdentity,
  );
}
