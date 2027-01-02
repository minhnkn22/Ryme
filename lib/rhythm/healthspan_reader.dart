// Healthspan DB reader, isolate batch decoder, in-memory cache, and dated lean
// body mass persistence (Slice E3).
//
// Reads the union of the current 180-day window and the prior-week 180-day
// window (187 calendar days ending on `through`) once through `LocalDb`,
// decodes native day bundles off the UI isolate in batches of 8 (matching
// `model_reader.dart`), computes Phillips SRI off the UI isolate via
// `sriNightGrid` + `phillipsSri`, and returns a cached `Healthspan` result.

import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:openstrap_analytics/onehz.dart' as ana;

import '../compute/crossday_pipeline.dart'
    show recordedClockShiftSec, sriNightGrid;
import '../compute/profile.dart';
import '../compute/vo2max_standing_read.dart'
    show kVo2maxStandingWindowSec, readVo2maxStanding;
import '../data/day_label.dart';
import '../data/db.dart';
import '../data/series_codec.dart';
import '../data/session_load.dart' show sessionCarriedLoad;
import '../state/prefs.dart';
import 'healthspan.dart';
import 'strength_duration.dart' show strengthDuration;

/// Maximum plausible lean mass entry in kilograms (typo guard).
const double _kMaxLeanMassKg = 300.0;

/// Decode batch size matching `model_reader.dart`.
const int _kDecodeBatchSize = 8;

/// Maximum cached Healthspan entries held in RAM.
const int _kMaxCacheEntries = 8;

final Map<String, Healthspan> _healthspanCache = <String, Healthspan>{};

/// Clears the in-memory Healthspan read cache. Called automatically on
/// [saveLeanMass] and exposed for tests and reset hooks.
@visibleForTesting
void clearHealthspanCache() => _healthspanCache.clear();

/// Reads the saved manual lean mass entry from `Prefs.rymeLeanMassJson`, or
/// null when unset or malformed.
({double kg, String day})? readSavedLeanMass() {
  final raw = Prefs.rymeLeanMassJson.trim();
  if (raw.isEmpty) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    final kgRaw = decoded['kg'];
    final dayRaw = decoded['day'];
    if (kgRaw is! num || dayRaw is! String) return null;
    final kg = kgRaw.toDouble();
    if (!kg.isFinite || kg <= 0 || kg > _kMaxLeanMassKg) return null;
    if (dayLabelBefore(dayRaw, 0) != dayRaw) return null;
    return (kg: kg, day: dayRaw);
  } catch (_) {
    return null;
  }
}

/// Persists (or clears when [kg] is null) the dated manual lean body mass entry
/// via `Prefs.setRymeLeanMassJson`.
///
/// Rejects malformed dates, future dates (`measuredDay > todayLabel(now)`), and
/// non-positive or implausible weights without modifying stored preferences.
Future<bool> saveLeanMass({
  required double? kg,
  required String measuredDay,
  @visibleForTesting DateTime? now,
}) async {
  if (kg == null) {
    final ok = await Prefs.setRymeLeanMassJson('');
    if (ok) _healthspanCache.clear();
    return ok;
  }
  if (!kg.isFinite || kg <= 0 || kg > _kMaxLeanMassKg) return false;
  if (dayLabelBefore(measuredDay, 0) != measuredDay) return false;
  final today = todayLabel(now);
  if (measuredDay.compareTo(today) > 0) return false;

  final ok = await Prefs.setRymeLeanMassJson(
    jsonEncode({'kg': kg, 'day': measuredDay}),
  );
  if (ok) _healthspanCache.clear();
  return ok;
}

/// Reads and evaluates Healthspan through local calendar date [through]
/// (defaulting to yesterday — the latest completed local calendar day).
///
/// Results are cached in memory per `(through, deriveRevision)` along with a
/// cheap store fingerprint, profile signature, and lean-mass setting so stale
/// entries never survive imports, deletions, resets, or profile/lean-mass edits.
/// Honors [cancelled] between isolate batches and never caches cancelled reads.
Future<Healthspan> readHealthspan({
  required Profile profile,
  String? through,
  bool Function()? cancelled,
  int? deriveRevision,
}) async {
  if (cancelled?.call() == true) {
    return _cancelledHealthspan(profile);
  }

  final effectiveThrough =
      through ?? dayLabelBefore(todayLabel(), 1) ?? todayLabel();
  if (dayLabelBefore(effectiveThrough, 0) != effectiveThrough) {
    return _emptyHealthspan(profile, reason: 'Invalid target date');
  }

  final leanJson = Prefs.rymeLeanMassJson;
  final fingerprint = await _readStoreFingerprint();
  if (cancelled?.call() == true) {
    return _cancelledHealthspan(profile);
  }

  final cacheKey = _buildCacheKey(
    through: effectiveThrough,
    deriveRevision: deriveRevision,
    fingerprint: fingerprint,
    profile: profile,
    leanJson: leanJson,
  );
  final cached = _healthspanCache[cacheKey];
  if (cached != null) return cached;

  // Union window: prior week's 180-day window starts 186 days before `through`.
  final priorThrough = dayLabelBefore(effectiveThrough, 7)!;
  final unionFrom = dayLabelBefore(
    priorThrough,
    kHealthspanBaselineWindowDays - 1,
  )!;
  final unionBefore = dayLabelBefore(effectiveThrough, -1)!;

  // 1. Read metadata, metric series, WHOOP references, and sessions in one
  //    read-executor pass (no full payloads yet).
  final meta = await LocalDb.withReadExecutor((db) async {
    final versions = await LocalDb.metricSeriesVersions(executor: db);
    final tstAll = await LocalDb.metricSeries(
      'tst_min',
      from: unionFrom,
      measuredOnly: false,
      executor: db,
    );
    final tstMeasured = await LocalDb.metricSeries(
      'tst_min',
      from: unionFrom,
      measuredOnly: true,
      executor: db,
    );
    final rhrAll = await LocalDb.metricSeries(
      'rhr',
      from: unionFrom,
      measuredOnly: false,
      executor: db,
    );
    final rhrMeasured = await LocalDb.metricSeries(
      'rhr',
      from: unionFrom,
      measuredOnly: true,
      executor: db,
    );
    final stepsMeasured = await LocalDb.metricSeries(
      'steps',
      from: unionFrom,
      measuredOnly: true,
      executor: db,
    );
    final wornMeasured = await LocalDb.metricSeries(
      'worn_min',
      from: unionFrom,
      measuredOnly: true,
      executor: db,
    );
    return (
      versions: versions,
      tstAll: tstAll,
      tstMeasured: tstMeasured,
      rhrAll: rhrAll,
      rhrMeasured: rhrMeasured,
      stepsMeasured: stepsMeasured,
      wornMeasured: wornMeasured,
    );
  });
  if (cancelled?.call() == true) return _cancelledHealthspan(profile);

  final importedDates = await LocalDb.importedDates();
  final whoopRefs = await LocalDb.rymeWhoopRef(
    from: unionFrom,
    before: unionBefore,
  );
  if (cancelled?.call() == true) return _cancelledHealthspan(profile);

  // Establish current band family from the most recent single-device native
  // stamped day in the union window (consistent with engine baseline policy).
  String? currentFamily;
  for (final v in meta.versions.reversed) {
    final d = v['date'];
    if (d is! String ||
        d.compareTo(unionFrom) < 0 ||
        d.compareTo(effectiveThrough) > 0) {
      continue;
    }
    if (v['source'] != 'band') continue;
    final devices = v['coverage_devices'] as String?;
    if (devices != null && devices.contains(',')) continue;
    final fam = v['device_family'] as String?;
    if (fam != null && fam.isNotEmpty) {
      currentFamily = fam;
      break;
    }
  }

  // Native candidate dates and their version stamps.
  final nativeStamps = <String, int>{};
  final whoopVersionDates = <String>{};
  final importedVersionDates = <String>{...importedDates};
  for (final v in meta.versions) {
    final d = v['date'];
    if (d is! String ||
        d.compareTo(unionFrom) < 0 ||
        d.compareTo(effectiveThrough) > 0) {
      continue;
    }
    final src = v['source'] as String?;
    if (src == 'whoop_export') whoopVersionDates.add(d);
    if (src != 'band') {
      if (src != null && src.isNotEmpty) importedVersionDates.add(d);
      continue;
    }
    final devices = v['coverage_devices'] as String?;
    if (devices != null && devices.contains(',')) continue;
    final fam = v['device_family'] as String?;
    if (currentFamily != null && fam != null && fam != currentFamily) {
      continue;
    }
    final algo = v['algo_version'];
    if (algo is int) {
      nativeStamps[d] = algo;
    }
  }

  // 2. Decode native day bundles in batches of 8 off the UI isolate.
  final nativeDatesSorted = nativeStamps.keys.toList()..sort();
  final decodedDays = <String, _DecodedDay>{};
  for (var i = 0; i < nativeDatesSorted.length; i += _kDecodeBatchSize) {
    if (cancelled?.call() == true) return _cancelledHealthspan(profile);
    final slice = nativeDatesSorted.skip(i).take(_kDecodeBatchSize).toList();
    final rows = await LocalDb.withReadExecutor((db) async {
      final batch = <Map<String, dynamic>>[];
      for (final day in slice) {
        final stamp = nativeStamps[day]!;
        final row = await LocalDb.dayResult(day, executor: db);
        if (row == null || row['algo_version'] != stamp) continue;
        batch.add(row);
      }
      return batch;
    });
    if (cancelled?.call() == true) return _cancelledHealthspan(profile);
    if (rows.isEmpty) continue;
    final decoded = await Isolate.run(() => _decodeBatch(rows));
    for (final d in decoded) {
      decodedDays[d.day] = d;
    }
  }
  if (cancelled?.call() == true) return _cancelledHealthspan(profile);

  // Build lookup maps bounded to [unionFrom, effectiveThrough].
  final allowedNativeDates = decodedDays.keys.toSet();
  final nativeTst = _seriesMap(
    meta.tstMeasured,
    unionFrom,
    effectiveThrough,
    allowedNativeDates,
  );
  final nativeRhr = _seriesMap(
    meta.rhrMeasured,
    unionFrom,
    effectiveThrough,
    allowedNativeDates,
  );
  final nativeSteps = _seriesMap(
    meta.stepsMeasured,
    unionFrom,
    effectiveThrough,
    allowedNativeDates,
  );
  final nativeWorn = _seriesMap(
    meta.wornMeasured,
    unionFrom,
    effectiveThrough,
    allowedNativeDates,
  );

  // Supplement with decoded bundle scalars when series rows are absent.
  for (final d in decodedDays.values) {
    if (d.tstMin != null && !nativeTst.containsKey(d.day)) {
      nativeTst[d.day] = d.tstMin!;
    }
    if (d.rhr != null && !nativeRhr.containsKey(d.day)) {
      nativeRhr[d.day] = d.rhr!;
    }
    if (d.steps != null && !nativeSteps.containsKey(d.day)) {
      nativeSteps[d.day] = d.steps!;
    }
    if (d.wornMin != null && !nativeWorn.containsKey(d.day)) {
      nativeWorn[d.day] = d.wornMin!;
    }
  }

  // Imported data maps (from non-measured metric_series and ryme_whoop_ref).
  // Combined pillars deduplicate with native priority; scale-separated
  // WHOOP-only fallbacks (`whoopRhr`, `whoopZones`) keep all valid WHOOP rows
  // so that while native days are below `minDays` the fallback runs on the
  // complete consistent WHOOP scale without mixing native and imported scales.
  final importedTst = <String, double>{};
  final whoopRhr = <String, double>{};
  final whoopZones = <String, ({double z13, double z45})>{};
  final importedStepDates = <String>{};
  final importedObservedDates = <String>{};

  for (final r in meta.tstAll) {
    final d = r['date'];
    final v = r['value'];
    if (d is! String ||
        v is! num ||
        !v.isFinite ||
        v <= 0 ||
        d.compareTo(unionFrom) < 0 ||
        d.compareTo(effectiveThrough) > 0 ||
        allowedNativeDates.contains(d)) {
      continue;
    }
    if (importedVersionDates.contains(d)) {
      importedTst[d] = v.toDouble();
      importedObservedDates.add(d);
    }
  }
  for (final r in meta.rhrAll) {
    final d = r['date'];
    final v = r['value'];
    if (d is! String ||
        v is! num ||
        !v.isFinite ||
        v <= 0 ||
        d.compareTo(unionFrom) < 0 ||
        d.compareTo(effectiveThrough) > 0 ||
        allowedNativeDates.contains(d)) {
      continue;
    }
    if (importedVersionDates.contains(d)) {
      if (whoopVersionDates.contains(d)) whoopRhr[d] = v.toDouble();
      importedObservedDates.add(d);
    }
  }

  for (final row in whoopRefs) {
    final d = row['date'];
    final raw = row['json'];
    if (d is! String ||
        raw is! String ||
        d.compareTo(unionFrom) < 0 ||
        d.compareTo(effectiveThrough) > 0) {
      continue;
    }
    Map<String, dynamic>? ref;
    try {
      final dec = jsonDecode(raw);
      if (dec is Map) ref = dec.cast<String, dynamic>();
    } catch (_) {
      continue;
    }
    if (ref == null) continue;

    final rhrVal = _finitePos(ref['rhr']);
    if (rhrVal != null) {
      whoopRhr[d] = rhrVal;
    }
    if (ref['workoutsZonesImported'] == true) {
      final z13 = _finiteNonNeg(ref['zone13Min']);
      final z45 = _finiteNonNeg(ref['zone45Min']);
      if (z13 != null && z45 != null) {
        whoopZones[d] = (z13: z13, z45: z45);
      }
    }

    if (allowedNativeDates.contains(d)) continue;

    final asleep = _finitePos(ref['asleepMin']);
    if (asleep != null && !importedTst.containsKey(d)) {
      importedTst[d] = asleep;
    }
    final st = ref['steps'];
    if (st is num && st.isFinite && st >= 0) {
      importedStepDates.add(d);
    }
    if (asleep != null ||
        rhrVal != null ||
        _finitePos(ref['strain']) != null ||
        _finitePos(ref['recovery']) != null) {
      importedObservedDates.add(d);
    }
  }

  // 3. Load overlapping finished sessions once for strength duration across
  //    the full union window.
  final unionStartSec = localDayStartSec(unionFrom)!;
  final unionEndSec = localDayEndSec(effectiveThrough)!;
  List<Map<String, dynamic>>? strengthSessions;
  try {
    final rawSessions = await LocalDb.rymeSessionsOverlapping(
      unionStartSec,
      unionEndSec,
    );
    strengthSessions = [
      for (final s in rawSessions)
        if (s['private'] != 1) Map<String, dynamic>.from(s),
    ];
  } catch (_) {
    strengthSessions = null; // missing/unreadable log stays unknown
  }
  if (cancelled?.call() == true) return _cancelledHealthspan(profile);

  // 4. Load guarded VO2max sessions once covering the union of current and
  //    prior 90-day standing windows (inclusive through 23:59:59 local).
  final priorCutoffSec = localDayEndSec(priorThrough)! - 1;
  final currentCutoffSec = unionEndSec - 1;
  List<Map<String, dynamic>> vo2Sessions = const [];
  try {
    await LocalDb.clearPreGuardVo2maxEstimates();
    final rows = await LocalDb.sessionsInRange(
      priorCutoffSec - kVo2maxStandingWindowSec,
      currentCutoffSec,
    );
    vo2Sessions = [
      for (final r in rows)
        if (r['private'] != 1 &&
            r['status'] != 'live' &&
            !sessionCarriedLoad(r))
          r,
    ];
  } catch (_) {
    vo2Sessions = const [];
  }
  if (cancelled?.call() == true) return _cancelledHealthspan(profile);

  // 5. Read manual dated lean mass entry.
  final leanMass = readSavedLeanMass();

  final ctx = _ReaderContext(
    profile: profile,
    decodedDays: decodedDays,
    nativeTst: nativeTst,
    importedTst: importedTst,
    nativeRhr: nativeRhr,
    whoopRhr: whoopRhr,
    whoopZones: whoopZones,
    nativeSteps: nativeSteps,
    importedStepDates: importedStepDates,
    nativeWorn: nativeWorn,
    importedObservedDates: importedObservedDates,
    strengthSessions: strengthSessions,
    vo2Sessions: vo2Sessions,
    leanMass: leanMass,
  );

  // 6. Build all four windows (current 180d, current 30d, prior 180d, prior 30d).
  final currentBaseline = await _buildWindow(
    ctx,
    through: effectiveThrough,
    windowDays: kHealthspanBaselineWindowDays,
    minDays: kHealthspanMinBaselineDays,
    isRecentWindow: false,
    cancelled: cancelled,
  );
  if (cancelled?.call() == true) return _cancelledHealthspan(profile);

  final currentRecent = await _buildWindow(
    ctx,
    through: effectiveThrough,
    windowDays: kHealthspanRecentWindowDays,
    minDays: kHealthspanMinRecentDays,
    isRecentWindow: true,
    cancelled: cancelled,
  );
  if (cancelled?.call() == true) return _cancelledHealthspan(profile);

  final priorBaseline = await _buildWindow(
    ctx,
    through: priorThrough,
    windowDays: kHealthspanBaselineWindowDays,
    minDays: kHealthspanMinBaselineDays,
    isRecentWindow: false,
    cancelled: cancelled,
  );
  if (cancelled?.call() == true) return _cancelledHealthspan(profile);

  final priorRecent = await _buildWindow(
    ctx,
    through: priorThrough,
    windowDays: kHealthspanRecentWindowDays,
    minDays: kHealthspanMinRecentDays,
    isRecentWindow: true,
    cancelled: cancelled,
  );
  if (cancelled?.call() == true) return _cancelledHealthspan(profile);

  final result = healthspanOf(
    currentBaseline,
    currentRecent,
    age: profile.ageYears,
    sex: profile.sex,
    priorBaseline: priorBaseline,
    priorRecent: priorRecent,
  );

  if (cancelled?.call() == true) return _cancelledHealthspan(profile);

  if (_healthspanCache.length >= _kMaxCacheEntries) {
    _healthspanCache.remove(_healthspanCache.keys.first);
  }
  _healthspanCache[cacheKey] = result;
  return result;
}

Future<HealthspanInputs> _buildWindow(
  _ReaderContext ctx, {
  required String through,
  required int windowDays,
  required int minDays,
  required bool isRecentWindow,
  bool Function()? cancelled,
}) async {
  final from = dayLabelBefore(through, windowDays - 1)!;
  bool inWin(String d) => d.compareTo(from) >= 0 && d.compareTo(through) <= 0;

  final pillars = <Pillar, PillarInput>{};

  // ── 1. Sleep hours (native + imported nights) ─────────────────────────────
  {
    final nativeDates = <String>{};
    final importedDates = <String>{};
    final vals = <double>[];
    for (final e in ctx.nativeTst.entries) {
      if (!inWin(e.key)) continue;
      nativeDates.add(e.key);
      vals.add(e.value / 60.0);
    }
    for (final e in ctx.importedTst.entries) {
      if (!inWin(e.key) || nativeDates.contains(e.key)) continue;
      importedDates.add(e.key);
      vals.add(e.value / 60.0);
    }
    final ok = vals.length >= minDays;
    pillars[Pillar.sleepHours] = (
      value: ok ? _mean(vals) : null,
      nativeDates: nativeDates,
      importedDates: importedDates,
      reason: ok ? null : 'Need $minDays nights (have ${vals.length})',
    );
  }

  // ── 2. Sleep consistency (Phillips SRI over native hypnograms, isolate) ──
  {
    final sriDays = [
      for (final d in ctx.decodedDays.values)
        if (inWin(d.day) && d.sriAsleep != null && d.sriCov != null) d,
    ]..sort((a, b) => a.day.compareTo(b.day));
    final nativeDates = {for (final d in sriDays) d.day};
    double? sriValue;
    String? reason;
    if (sriDays.length < minDays) {
      reason = 'Need $minDays nights with sleep stages (have ${sriDays.length})';
    } else if (cancelled?.call() != true) {
      final payload = [
        for (final d in sriDays)
          (day: d.day, asleep: d.sriAsleep!, cov: d.sriCov!),
      ];
      sriValue = await Isolate.run(() => _computeSri(payload));
      if (sriValue == null) {
        reason = 'Need more adjacent nights with overlapping sleep coverage';
      }
    }
    pillars[Pillar.sleepConsistency] = (
      value: sriValue,
      nativeDates: nativeDates,
      importedDates: const {},
      reason: reason,
    );
  }

  // ── 3 & 4. HR Zones 1–3 and Zones 4–5 (native worn ≥ 600 min; WHOOP workout-zone fallback if < minDays) ─
  {
    final nativeZoneDates = <String>{};
    final nativeZ13Daily = <double>[];
    final nativeZ45Daily = <double>[];
    for (final d in ctx.decodedDays.values) {
      if (!inWin(d.day)) continue;
      final worn = ctx.nativeWorn[d.day];
      if (worn == null || worn < kHealthspanMinWornMinutes) continue;
      final z = d.zones;
      if (z == null) continue;
      nativeZoneDates.add(d.day);
      nativeZ13Daily.add(z[0] + z[1] + z[2]);
      nativeZ45Daily.add(z[3] + z[4]);
    }
    final whoopZoneDates = <String>{};
    final whoopZ13Daily = <double>[];
    final whoopZ45Daily = <double>[];
    for (final e in ctx.whoopZones.entries) {
      if (!inWin(e.key)) continue;
      whoopZoneDates.add(e.key);
      whoopZ13Daily.add(e.value.z13);
      whoopZ45Daily.add(e.value.z45);
    }

    // Weekly minutes = 7 * mean daily minutes (calendar-day average, DST-safe).
    if (nativeZoneDates.length >= minDays) {
      final importedOnly = whoopZoneDates.difference(nativeZoneDates);
      pillars[Pillar.zones13] = (
        value: 7.0 * _mean(nativeZ13Daily),
        nativeDates: nativeZoneDates,
        importedDates: importedOnly,
        reason: null,
      );
      pillars[Pillar.zones45] = (
        value: 7.0 * _mean(nativeZ45Daily),
        nativeDates: nativeZoneDates,
        importedDates: importedOnly,
        reason: null,
      );
    } else if (whoopZoneDates.length >= minDays) {
      // Scale-separated WHOOP workout-zone fallback on the exact identical date
      // set for both zones13 and zones45.
      pillars[Pillar.zones13] = (
        value: 7.0 * _mean(whoopZ13Daily),
        nativeDates: const {},
        importedDates: whoopZoneDates,
        reason: null,
      );
      pillars[Pillar.zones45] = (
        value: 7.0 * _mean(whoopZ45Daily),
        nativeDates: const {},
        importedDates: whoopZoneDates,
        reason: null,
      );
    } else {
      final importedOnly = whoopZoneDates.difference(nativeZoneDates);
      final zoneReason = whoopZoneDates.isEmpty
          ? 'Need $minDays worn days with heart rate zones '
                '(have ${nativeZoneDates.length})'
          : 'Need $minDays days with heart rate zones '
                '(have ${nativeZoneDates.length} native, '
                '${whoopZoneDates.length} imported)';
      pillars[Pillar.zones13] = (
        value: null,
        nativeDates: nativeZoneDates,
        importedDates: importedOnly,
        reason: zoneReason,
      );
      pillars[Pillar.zones45] = (
        value: null,
        nativeDates: nativeZoneDates,
        importedDates: importedOnly,
        reason: zoneReason,
      );
    }
  }

  // ── 5. Weekly strength time (native + imported sessions on observed days) ─
  {
    final nativeObs = <String>{
      for (final e in ctx.nativeWorn.entries)
        if (inWin(e.key) && e.value >= kHealthspanMinWornMinutes) e.key,
    };
    final importedObs = <String>{
      for (final d in ctx.importedObservedDates)
        if (inWin(d) && !nativeObs.contains(d)) d,
    };
    final allObs = <String>{...nativeObs, ...importedObs};
    final sessions = ctx.strengthSessions;
    if (sessions == null) {
      pillars[Pillar.strength] = (
        value: null,
        nativeDates: nativeObs,
        importedDates: importedObs,
        reason: 'Workout log unavailable',
      );
    } else if (allObs.length < minDays) {
      pillars[Pillar.strength] = (
        value: null,
        nativeDates: nativeObs,
        importedDates: importedObs,
        reason: 'Need $minDays worn days (have ${allObs.length})',
      );
    } else {
      var totalMin = 0.0;
      for (final day in allObs) {
        final s = localDayStartSec(day);
        final e = localDayEndSec(day);
        if (s == null || e == null) continue;
        final mins = strengthDuration(sessions, s, e);
        if (mins != null && mins > 0) totalMin += mins;
      }
      // Calendar-day mean × 7: invariant across 23h/24h/25h DST weeks.
      final weeklyMin = 7.0 * (totalMin / allObs.length);
      pillars[Pillar.strength] = (
        value: weeklyMin,
        nativeDates: nativeObs,
        importedDates: importedObs,
        reason: null,
      );
    }
  }

  // ── 6. Daily steps (native worn ≥ 600 min; WHOOP steps imported-only) ────
  {
    final nativeDates = <String>{};
    final vals = <double>[];
    for (final e in ctx.nativeSteps.entries) {
      if (!inWin(e.key)) continue;
      final worn = ctx.nativeWorn[e.key];
      if (worn == null || worn < kHealthspanMinWornMinutes) continue;
      nativeDates.add(e.key);
      vals.add(e.value);
    }
    final importedDates = <String>{
      for (final d in ctx.importedStepDates)
        if (inWin(d) && !nativeDates.contains(d)) d,
    };
    final ok = nativeDates.length >= minDays;
    pillars[Pillar.steps] = (
      value: ok ? _mean(vals) : null,
      nativeDates: nativeDates,
      importedDates: importedDates,
      reason: ok
          ? null
          : 'Need $minDays worn days with steps (have ${nativeDates.length})',
    );
  }

  // ── 7. VO2max (endpoint standing: 90d for baseline, 30d-only for recent) ─
  {
    final cutoffSec = localDayEndSec(through)! - 1;
    final minStartSec = isRecentWindow
        ? localDayStartSec(from)!
        : cutoffSec - kVo2maxStandingWindowSec;
    final eligible = <Map<String, dynamic>>[];
    final runDates = <String>{};
    for (final r in ctx.vo2Sessions) {
      final ts = r['start_ts'];
      final v = r['vo2max_estimate'];
      if (ts is! int || v is! num || !v.isFinite || v <= 0) continue;
      if (ts < minStartSec || ts > cutoffSec) continue;
      eligible.add(r);
      runDates.add(dayLabelOf(DateTime.fromMillisecondsSinceEpoch(ts * 1000)));
    }
    final standing = readVo2maxStanding(eligible, nowSec: cutoffSec);
    pillars[Pillar.vo2max] = (
      value: standing,
      nativeDates: runDates,
      importedDates: const {},
      reason: standing != null
          ? null
          : isRecentWindow
          ? 'Need 3 outdoor run estimates in 30 days'
          : 'Need 3 outdoor run estimates in 90 days',
    );
  }

  // ── 8. Resting heart rate (native scale first; WHOOP-only fallback if < minDays) ─
  {
    final nativeDates = <String>{};
    final nativeVals = <double>[];
    for (final e in ctx.nativeRhr.entries) {
      if (!inWin(e.key)) continue;
      nativeDates.add(e.key);
      nativeVals.add(e.value);
    }
    final whoopDates = <String>{};
    final whoopVals = <double>[];
    for (final e in ctx.whoopRhr.entries) {
      if (!inWin(e.key)) continue;
      whoopDates.add(e.key);
      whoopVals.add(e.value);
    }
    if (nativeDates.length >= minDays) {
      final importedOnly = whoopDates.difference(nativeDates);
      pillars[Pillar.restingHr] = (
        value: _median(nativeVals),
        nativeDates: nativeDates,
        importedDates: importedOnly,
        reason: null,
      );
    } else if (whoopDates.length >= minDays) {
      // Scale-separated WHOOP-only median while native nights are below minDays.
      pillars[Pillar.restingHr] = (
        value: _median(whoopVals),
        nativeDates: const {},
        importedDates: whoopDates,
        reason: null,
      );
    } else {
      final importedOnly = whoopDates.difference(nativeDates);
      final reason = whoopDates.isEmpty
          ? 'Need $minDays nights (have ${nativeDates.length} native)'
          : 'Need $minDays nights '
                '(have ${nativeDates.length} native, '
                '${whoopDates.length} imported)';
      pillars[Pillar.restingHr] = (
        value: null,
        nativeDates: nativeDates,
        importedDates: importedOnly,
        reason: reason,
      );
    }
  }

  // ── 9. Lean body mass (optional manual dated entry + profile height) ─────
  {
    final lm = ctx.leanMass;
    final heightCm = ctx.profile.heightCm;
    if (lm == null) {
      pillars[Pillar.leanMass] = (
        value: null,
        nativeDates: const {},
        importedDates: const {},
        reason: 'Optional manual entry',
      );
    } else if (lm.day.compareTo(through) > 0) {
      // Never use an entry dated after the window cutoff.
      pillars[Pillar.leanMass] = (
        value: null,
        nativeDates: const {},
        importedDates: const {},
        reason: 'No entry on or before $through',
      );
    } else if (lm.day.compareTo(from) < 0) {
      // Endpoint measurement: never copy an older 180d entry into the 30d window.
      pillars[Pillar.leanMass] = (
        value: null,
        nativeDates: const {},
        importedDates: const {},
        reason: 'No entry within this $windowDays-day window',
      );
    } else if (heightCm == null || !heightCm.isFinite || heightCm <= 0) {
      pillars[Pillar.leanMass] = (
        value: null,
        nativeDates: {lm.day},
        importedDates: const {},
        reason: 'Add height in Profile to compute fat-free mass index',
      );
    } else {
      final hM = heightCm / 100.0;
      final ffmi = lm.kg / (hM * hM);
      pillars[Pillar.leanMass] = (
        value: ffmi,
        nativeDates: {lm.day},
        importedDates: const {},
        reason: null,
      );
    }
  }

  return (through: through, pillars: pillars);
}

class _ReaderContext {
  final Profile profile;
  final Map<String, _DecodedDay> decodedDays;
  final Map<String, double> nativeTst;
  final Map<String, double> importedTst;
  final Map<String, double> nativeRhr;
  final Map<String, double> whoopRhr;
  final Map<String, ({double z13, double z45})> whoopZones;
  final Map<String, double> nativeSteps;
  final Set<String> importedStepDates;
  final Map<String, double> nativeWorn;
  final Set<String> importedObservedDates;
  final List<Map<String, dynamic>>? strengthSessions;
  final List<Map<String, dynamic>> vo2Sessions;
  final ({double kg, String day})? leanMass;

  const _ReaderContext({
    required this.profile,
    required this.decodedDays,
    required this.nativeTst,
    required this.importedTst,
    required this.nativeRhr,
    required this.whoopRhr,
    required this.whoopZones,
    required this.nativeSteps,
    required this.importedStepDates,
    required this.nativeWorn,
    required this.importedObservedDates,
    required this.strengthSessions,
    required this.vo2Sessions,
    required this.leanMass,
  });
}

class _DecodedDay {
  final String day;
  final List<double>? zones; // z1..z5 in minutes, complete or null
  final double? wornMin;
  final double? tstMin;
  final double? rhr;
  final double? steps;
  final List<bool>? sriAsleep;
  final List<bool>? sriCov;

  const _DecodedDay({
    required this.day,
    this.zones,
    this.wornMin,
    this.tstMin,
    this.rhr,
    this.steps,
    this.sriAsleep,
    this.sriCov,
  });
}

/// Top-level isolate worker decoding one batch of `day_result` rows.
List<_DecodedDay> _decodeBatch(List<Map<String, dynamic>> rows) {
  final out = <_DecodedDay>[];
  for (final row in rows) {
    if (row['partial'] == 1 || row['skipped'] == 1 || row['imported'] == 1) {
      continue;
    }
    final day = row['day_id'];
    if (day is! String || day.isEmpty) continue;
    final bundle = SeriesCodec.decodePayloadJson(row['payload_json']);
    if (bundle == null) continue;
    if (bundle['skipped'] == true ||
        bundle['imported'] == true ||
        bundle['import_snapshot'] == true) {
      continue;
    }
    final src = bundle['source'];
    if (src != null && src != 'band') continue;

    final sc = bundle['scalars'] is Map
        ? (bundle['scalars'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};

    // Complete zones z1..z5 only; any missing zone drops the whole split.
    List<double>? zones;
    final zMap = bundle['zones'];
    if (zMap is Map) {
      final parsed = <double>[];
      var complete = true;
      for (var i = 1; i <= 5; i++) {
        final v = zMap['z$i'];
        if (v is! num || !v.isFinite || v < 0) {
          complete = false;
          break;
        }
        parsed.add(v.toDouble());
      }
      if (complete) zones = parsed;
    }

    // Night hypnogram grid for SRI via the engine's own `sriNightGrid` and
    // `recordedClockShiftSec` metadata.
    List<bool>? sriAsleep;
    List<bool>? sriCov;
    final series = bundle['series'];
    final hyp = series is Map ? series['hypnogram'] : null;
    if (hyp is List && hyp.isNotEmpty) {
      final sleep = bundle['sleep'];
      final win = sleep is Map ? sleep['window'] : null;
      final winVal = win is Map ? win['value'] : null;
      final onsetMs = winVal is Map ? (winVal['onset_ms'] as num?) : null;
      final clockShift = recordedClockShiftSec(
        onsetSec: onsetMs == null ? null : (onsetMs / 1000).round(),
        onsetClockSec: sc['sleep_onset_sec'] as num?,
      );
      final meta = <String, dynamic>{
        if (clockShift != 0) 'clock_shift_sec': clockShift,
      };
      final grid = sriNightGrid(hyp, meta);
      if (grid.cov.any((c) => c)) {
        sriAsleep = grid.asleep;
        sriCov = grid.cov;
      }
    }

    out.add(
      _DecodedDay(
        day: day,
        zones: zones,
        wornMin: _finiteNonNeg(sc['worn_min']),
        tstMin: _finitePos(sc['tst_min']),
        rhr: _finitePos(row['rhr'] ?? sc['rhr']),
        steps: _finiteNonNeg(sc['steps']),
        sriAsleep: sriAsleep,
        sriCov: sriCov,
      ),
    );
  }
  return out;
}

/// Top-level isolate worker running Phillips SRI across sorted native nights
/// with all-invalid padding for missing calendar days (matching
/// `crossday_pipeline.dart`'s `_crossDaySri`).
double? _computeSri(
  List<({String day, List<bool> asleep, List<bool> cov})> days,
) {
  if (days.length < 2) return null;
  const epochsPerDay = 1440;
  final sleepWake = <bool>[];
  final valid = <bool>[];
  String? prevDay;

  for (final d in days) {
    if (prevDay != null) {
      final prev = DateTime.tryParse('${prevDay}T00:00:00Z');
      final cur = DateTime.tryParse('${d.day}T00:00:00Z');
      final gap = prev == null || cur == null ? 1 : cur.difference(prev).inDays;
      // One all-invalid pad breaks any gap ≥ 2 calendar days so non-adjacent
      // nights never pair up.
      for (var k = 1; k < math.min(gap, 2); k++) {
        sleepWake.addAll(List<bool>.filled(epochsPerDay, false));
        valid.addAll(List<bool>.filled(epochsPerDay, false));
      }
    }
    prevDay = d.day;
    sleepWake.addAll(d.asleep);
    valid.addAll(d.cov);
  }

  final m = ana.phillipsSri(
    sleepWake,
    epochsPerDay,
    valid: valid,
    minPairCases: 240,
  );
  final sri = m.value?.sri;
  return sri != null && sri.isFinite ? sri : null;
}

Future<String> _readStoreFingerprint() async {
  try {
    return await LocalDb.withReadExecutor((db) async {
      final id = await LocalDb.storeIdentity(executor: db);
      final dr = await db.rawQuery(
        'SELECT COUNT(*) c, MAX(computed_at) t, MAX(algo_version) a '
        'FROM day_result',
      );
      final ms = await db.rawQuery(
        'SELECT COUNT(*) c FROM metric_series '
        "WHERE key IN ('tst_min','rhr','steps','worn_min')",
      );
      final wr = await db.rawQuery(
        'SELECT COUNT(*) c, MAX(updated_at) t, '
        'SUM(updated_at) s, SUM(LENGTH(json)) l, MAX(rowid) revision '
        'FROM ryme_whoop_ref',
      );
      final ss = await db.rawQuery(
        'SELECT COUNT(*) c, MAX(end_ts) t, COUNT(vo2max_estimate) v '
        'FROM sessions',
      );
      return '$id|'
          '${dr.first['c']}:${dr.first['t']}:${dr.first['a']}|'
          '${ms.first['c']}|'
          '${wr.first['c']}:${wr.first['t']}:${wr.first['s']}:${wr.first['l']}:${wr.first['revision']}|'
          '${ss.first['c']}:${ss.first['t']}:${ss.first['v']}';
    });
  } catch (_) {
    return 'err:${DateTime.now().microsecondsSinceEpoch}';
  }
}

String _buildCacheKey({
  required String through,
  required int? deriveRevision,
  required String fingerprint,
  required Profile profile,
  required String leanJson,
}) =>
    '$through|${deriveRevision ?? -1}|$fingerprint|'
    '${profile.ageYears}|${profile.sex}|${profile.heightCm}|'
    '${profile.hrZoneBounds?.join(',')}|$leanJson';

Map<String, double> _seriesMap(
  List<Map<String, dynamic>> rows,
  String from,
  String through,
  Set<String> allowedDates,
) {
  final out = <String, double>{};
  for (final r in rows) {
    final d = r['date'];
    final v = r['value'];
    if (d is! String ||
        v is! num ||
        !v.isFinite ||
        d.compareTo(from) < 0 ||
        d.compareTo(through) > 0 ||
        !allowedDates.contains(d)) {
      continue;
    }
    out[d] = v.toDouble();
  }
  return out;
}

double? _finitePos(Object? v) =>
    v is num && v.isFinite && v > 0 ? v.toDouble() : null;

double? _finiteNonNeg(Object? v) =>
    v is num && v.isFinite && v >= 0 ? v.toDouble() : null;

double _mean(List<double> xs) {
  var sum = 0.0;
  for (final x in xs) {
    sum += x;
  }
  return sum / xs.length;
}

double _median(List<double> xs) {
  final sorted = List<double>.of(xs)..sort();
  final mid = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[mid]
      : (sorted[mid - 1] + sorted[mid]) / 2.0;
}

Healthspan _cancelledHealthspan(Profile profile) =>
    _emptyHealthspan(profile, reason: 'Cancelled');

Healthspan _emptyHealthspan(Profile profile, {required String reason}) => (
  age: profile.ageYears,
  offsetYears: null,
  physiologicalAge: null,
  pace: null,
  paceClamped: false,
  previousPace: null,
  baseline: [
    for (final p in Pillar.values)
      (
        pillar: p,
        value: null,
        unit: kHealthspanAnchors[p]!.unit,
        years: null,
        scored: false,
        verified: kHealthspanAnchors[p]!.verified,
        clamped: false,
        importedScale: false,
        validDays: 0,
        importedDays: 0,
        reason: reason,
      ),
  ],
  recent: [
    for (final p in Pillar.values)
      (
        pillar: p,
        value: null,
        unit: kHealthspanAnchors[p]!.unit,
        years: null,
        scored: false,
        verified: kHealthspanAnchors[p]!.verified,
        clamped: false,
        importedScale: false,
        validDays: 0,
        importedDays: 0,
        reason: reason,
      ),
  ],
  scoredPillars: 0,
  nativeDays: 0,
  importedDays: 0,
  ageReason: reason,
  paceReason: reason,
);
