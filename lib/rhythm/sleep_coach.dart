// Pure Sleep Coach and Sleep breakdown summary models for Ryme.
//
// Composes existing HomeData, getDaySleepV2, getInsights, WHOOP reference
// fields, four-night schedule overlap, and optional sleep-stress percentage
// without recomputing analytics or importing E4 stress modules.

import '../data/day_label.dart' show localDayEndSec, localDayStartSec;
import '../data/journal_fields.dart' show formatMinuteOfDay;
import '../ui2/screens/home_screen.dart' show HomeData;

typedef SleepCoach = ({
  num? needMin,
  num? debtMin,
  num? consistencyPct,
  num? sri,
  num? sleepStressPct,
  String? bedtime,
  String? wake,
  bool consistencyIsOverlap,
  num? minimumMin,
  num? strainMin,
  num? appliedDebtMin,
  num? napCreditMin,
});

/// Normalized stage, restorative, efficiency, and wake-event summary off
/// [HomeData] + `getDaySleepV2(day)`, keeping missing values null and
/// preserving measured zeros and unobserved gaps.
typedef SleepStagesSummary = ({
  num? durationMin,
  num? inBedMin,
  num? awakeMin,
  num? lightMin,
  num? deepMin,
  num? remMin,
  num? restorativeMin,
  num? efficiencyPct,
  double? confidence,
  int? wakeEvents,
  bool hasUnknownSpans,
});

/// Builds the Sleep Coach model for [day] without leaking today's plan onto
/// historical dates, mixing incompatible need totals, or fabricating zeros.
SleepCoach sleepCoachOf({
  required HomeData home,
  required String day,
  Map<String, dynamic>? night,
  Map<String, dynamic>? insights,
  Map<String, dynamic>? reference,
  double? overlap,
  double? sleepStressPct,
}) {
  final settled = _isSettled(home);
  final homeMatchesDay = home.dayId == null || home.dayId == day;
  final Map<String, num>? vendor =
      settled && homeMatchesDay ? home.whoopExport : null;

  final Map<String, dynamic>? freshInsights =
      insights != null &&
          insights['stale'] == null &&
          home.insightsStale == null &&
          insights['built_for_day'] is String &&
          insights['built_for_day'] == day
      ? insights
      : null;
  final insightsStaleOrOtherDay =
      home.insightsStale != null ||
      (insights != null && freshInsights == null);

  final Map<String, dynamic>? validNight =
      _nightMatchesDay(night, day, settled: settled) ? night : null;
  final coachMap = freshInsights == null
      ? null
      : _map(freshInsights['sleep_coach']);
  final coachNeedMin = _positiveMinutesFromSec(
    _envelopeField(coachMap, 'need', 'need_sec'),
  );

  // ── Sleep need (minutes) ─────────────────────────────────────────────────
  final num? needMin;
  if (vendor != null) {
    needMin =
        _positiveNum(vendor['whoop_need_min']) ??
        _refPositive(reference, const ['needMin', 'whoop_need_min', 'need_min']);
  } else if (freshInsights != null) {
    needMin =
        (homeMatchesDay ? _positiveNum(home.sleepNeedMin.value) : null) ??
        coachNeedMin ??
        _positiveNum(validNight?['need_min']);
  } else if (insightsStaleOrOtherDay) {
    // Historical day or withheld rollup: never project today's need or a
    // stale cross-day need. Prefer the night's own stored need_min; fall back
    // to HomeData.sleepNeedMin only when insights were not stale and HomeData
    // was explicitly loaded for this exact day.
    final stale = home.insightsStale != null || insights?['stale'] != null;
    needMin =
        _positiveNum(validNight?['need_min']) ??
        (!stale && home.dayId == day
            ? _positiveNum(home.sleepNeedMin.value)
            : null);
  } else {
    needMin =
        (homeMatchesDay ? _positiveNum(home.sleepNeedMin.value) : null) ??
        _positiveNum(validNight?['need_min']);
  }

  // ── Sleep debt (minutes) ─────────────────────────────────────────────────
  // Never substitute one-night `night['debt_min']` for multi-night sleep debt.
  final num? debtMin;
  if (vendor != null) {
    debtMin =
        _nonNegNum(vendor['whoop_debt_min']) ??
        _refNonNeg(reference, const ['debtMin', 'whoop_debt_min', 'debt_min']);
  } else if (freshInsights != null) {
    final debtHours = _envelopeField(freshInsights, 'sleep_debt', 'debt_hours');
    debtMin = debtHours == null ? null : debtHours * 60.0;
  } else {
    debtMin = null;
  }

  // ── Need breakdown segments (only measured segments of the same total) ───
  // Never infer a healthy minimum by subtraction.
  num? minimumMin;
  num? strainMin;
  num? appliedDebtMin;
  num? napCreditMin;
  if (vendor != null && needMin != null && reference != null) {
    final refNeed = _refPositive(reference, const [
      'needMin',
      'whoop_need_min',
      'need_min',
    ]);
    final sameTotal =
        refNeed == null || (refNeed - needMin).abs() <= 2.0;
    if (sameTotal) {
      minimumMin = _refMinimumMin(reference);
      strainMin = _refStrainMin(reference);
      appliedDebtMin = _refAppliedDebtMin(reference);
      napCreditMin = _refNapCreditMin(reference);
    }
  } else if (vendor == null &&
      freshInsights != null &&
      needMin != null &&
      coachNeedMin != null &&
      (coachNeedMin - needMin).abs() <= 2.0) {
    // OpenStrap's sleep_coach applies strain bonus and nap credit directly;
    // sleep_debt is not added into need_sec and no separate healthy minimum
    // segment is emitted.
    strainMin = _nonNegNum(coachMap?['strain_bonus_min']);
    napCreditMin = _nonNegNum(coachMap?['nap_credit_min']);
  }

  // ── Consistency: imported WHOOP % > native SRI (-100..100) > 4-night overlap
  final whoopConsistency = vendor != null
      ? (_pctNum(vendor['whoop_consistency_pct']) ??
            _refPct(reference, const [
              'consistencyPct',
              'whoop_consistency_pct',
              'consistency_pct',
            ]))
      : null;
  final nativeSri = vendor == null && freshInsights != null
      ? _sriNum(_envelopeField(freshInsights, 'regularity', 'sri'))
      : null;
  final validOverlap = settled ? _pctNum(overlap) : null;

  final num? consistencyPct;
  final num? sri;
  final bool consistencyIsOverlap;
  if (whoopConsistency != null) {
    consistencyPct = whoopConsistency;
    sri = null;
    consistencyIsOverlap = false;
  } else if (nativeSri != null) {
    consistencyPct = null;
    sri = nativeSri;
    consistencyIsOverlap = false;
  } else if (validOverlap != null) {
    consistencyPct = validOverlap;
    sri = null;
    consistencyIsOverlap = true;
  } else {
    consistencyPct = null;
    sri = null;
    consistencyIsOverlap = false;
  }

  // ── Bedtime and suggested wake (forward-looking plan for today only) ─────
  String? bedtime;
  String? wake;
  if (vendor == null && homeMatchesDay && !insightsStaleOrOtherDay) {
    final bedMin =
        _minuteOfDay(home.bedtime.value) ??
        (freshInsights != null
            ? _minuteOfDay(
                _envelopeField(coachMap, 'bedtime', 'bedtime_min_of_day'),
              )
            : null);
    if (bedMin != null) {
      bedtime = formatMinuteOfDay(bedMin.round());
    }
    if (freshInsights != null) {
      final wakeMin = _minuteOfDay(
        _envelopeField(coachMap, 'wake', 'wake_min_of_day'),
      );
      if (wakeMin != null) {
        wake = formatMinuteOfDay(wakeMin.round());
      }
    }
  }

  return (
    needMin: needMin,
    debtMin: debtMin,
    consistencyPct: consistencyPct,
    sri: sri,
    sleepStressPct: _pctNum(sleepStressPct),
    bedtime: bedtime,
    wake: wake,
    consistencyIsOverlap: consistencyIsOverlap,
    minimumMin: minimumMin,
    strainMin: strainMin,
    appliedDebtMin: appliedDebtMin,
    napCreditMin: napCreditMin,
  );
}

/// Extracts stage durations, restorative sleep (Deep + REM only when both
/// exist), efficiency % (normalizing native 0..1 fraction vs WHOOP 0..100%),
/// confidence, and interior wake-event count from [home] and [night].
SleepStagesSummary sleepStagesSummaryOf({
  required HomeData home,
  required String day,
  Map<String, dynamic>? night,
}) {
  final settled = _isSettled(home);
  final homeMatchesDay = home.dayId == null || home.dayId == day;
  if (!settled || !homeMatchesDay) {
    return (
      durationMin: null,
      inBedMin: null,
      awakeMin: null,
      lightMin: null,
      deepMin: null,
      remMin: null,
      restorativeMin: null,
      efficiencyPct: null,
      confidence: null,
      wakeEvents: null,
      hasUnknownSpans: false,
    );
  }

  final Map<String, dynamic>? validNight =
      _nightMatchesDay(night, day, settled: settled) ? night : null;
  final vendor = home.whoopExport;
  final stages = home.sleepStages;

  final durationMin =
      _nonNegNum(validNight?['duration_min']) ?? _nonNegNum(home.sleepMin.value);
  final inBedMin = _nonNegNum(validNight?['in_bed_min']);
  final awakeMin =
      _nonNegNum(validNight?['awake_min']) ?? _nonNegNum(stages?.awake);
  final lightMin =
      _nonNegNum(validNight?['light_min']) ?? _nonNegNum(stages?.light);
  final deepMin =
      _nonNegNum(validNight?['deep_min']) ?? _nonNegNum(stages?.deep);
  final remMin =
      _nonNegNum(validNight?['rem_min']) ?? _nonNegNum(stages?.rem);
  final restorativeMin =
      deepMin != null && remMin != null ? deepMin + remMin : null;

  final efficiencyPct =
      _pctNum(vendor?['efficiency']) ??
      _efficiencyFractionToPct(validNight?['efficiency']);
  final confidence = _unitInterval(validNight?['stages_confidence']);
  final ({int? wakeEvents, bool hasUnknownSpans}) hyp = validNight == null
      ? (wakeEvents: null, hasUnknownSpans: false)
      : _analyzeHypnogram(validNight['hypnogram']);

  return (
    durationMin: durationMin,
    inBedMin: inBedMin,
    awakeMin: awakeMin,
    lightMin: lightMin,
    deepMin: deepMin,
    remMin: remMin,
    restorativeMin: restorativeMin,
    efficiencyPct: efficiencyPct,
    confidence: confidence,
    wakeEvents: hyp.wakeEvents,
    hasUnknownSpans: hyp.hasUnknownSpans,
  );
}

// ── internal helpers (pure, type-tested, never cast) ─────────────────────────

bool _isSettled(HomeData home) =>
    home.heldOverNight == null &&
    !home.sleepProvisional &&
    home.recoveryState != 'night_in_progress' &&
    home.recoveryState != 'provisional';

bool _nightMatchesDay(
  Map<String, dynamic>? night,
  String day, {
  required bool settled,
}) {
  if (!settled || night == null || night.isEmpty) return false;
  if (night['has_sleep'] == false) return false;
  final dateField = night['date'];
  if (dateField is String && dateField.isNotEmpty && dateField != day) {
    return false;
  }
  final wakeRaw = night['wake_ts'];
  if (wakeRaw != null) {
    final wake = _finiteNum(wakeRaw);
    final start = localDayStartSec(day);
    final end = localDayEndSec(day);
    if (wake == null || start == null || end == null) return false;
    if (wake < start || wake >= end) return false;
    final onsetRaw = night['onset_ts'];
    if (onsetRaw != null) {
      final onset = _finiteNum(onsetRaw);
      if (onset == null || wake <= onset || wake - onset > 86400) return false;
    }
  }
  return true;
}

Map<String, dynamic>? _map(Object? v) =>
    v is Map ? v.cast<String, dynamic>() : null;

double? _finiteNum(Object? v) => v is num && v.isFinite ? v.toDouble() : null;

double? _positiveNum(Object? v) {
  final n = _finiteNum(v);
  return n != null && n > 0 ? n : null;
}

double? _nonNegNum(Object? v) {
  final n = _finiteNum(v);
  return n != null && n >= 0 ? n : null;
}

double? _pctNum(Object? v) {
  final n = _finiteNum(v);
  return n != null && n >= 0 && n <= 100 ? n : null;
}

double? _sriNum(Object? v) {
  final n = _finiteNum(v);
  return n != null && n >= -100 && n <= 100 ? n : null;
}

double? _minuteOfDay(Object? v) {
  final n = _finiteNum(v);
  return n != null && n >= 0 && n <= 1440 ? n : null;
}

double? _unitInterval(Object? v) {
  final n = _finiteNum(v);
  return n != null && n >= 0 && n <= 1 ? n : null;
}

double? _efficiencyFractionToPct(Object? v) {
  final f = _unitInterval(v);
  return f == null ? null : f * 100.0;
}

double? _positiveMinutesFromSec(double? sec) =>
    sec != null && sec > 0 ? sec / 60.0 : null;

double? _envelopeField(
  Map<String, dynamic>? parent,
  String key,
  String field,
) {
  final env = _map(parent?[key]);
  if (env == null) return null;
  final v = env['value'];
  // An absent envelope may literally contain '—' rather than a Map.
  if (v is! Map) return null;
  return _finiteNum(v[field]);
}

double? _refPositive(Map<String, dynamic>? ref, List<String> keys) {
  if (ref == null) return null;
  for (final k in keys) {
    final v = _positiveNum(ref[k]);
    if (v != null) return v;
  }
  return null;
}

double? _refNonNeg(Map<String, dynamic>? ref, List<String> keys) {
  if (ref == null) return null;
  for (final k in keys) {
    final v = _nonNegNum(ref[k]);
    if (v != null) return v;
  }
  return null;
}

double? _refPct(Map<String, dynamic>? ref, List<String> keys) {
  if (ref == null) return null;
  for (final k in keys) {
    final v = _pctNum(ref[k]);
    if (v != null) return v;
  }
  return null;
}

Map<String, dynamic>? _nestedSleepNeeded(Map<String, dynamic> ref) =>
    _map(ref['sleepNeeded']) ?? _map(ref['sleep_needed']);

double? _refMinimumMin(Map<String, dynamic> ref) {
  final direct = _refPositive(ref, const [
    'minimumMin',
    'needBaselineMin',
    'baselineNeedMin',
    'need_baseline_min',
    'baseline_min',
  ]);
  if (direct != null) return direct;
  final nested = _nestedSleepNeeded(ref);
  if (nested == null) return null;
  final nestedMin = _refPositive(nested, const [
    'minimumMin',
    'baselineMin',
    'baseline_min',
  ]);
  if (nestedMin != null) return nestedMin;
  final ms = _positiveNum(nested['baseline_milli']);
  return ms == null ? null : ms / 60000.0;
}

double? _refStrainMin(Map<String, dynamic> ref) {
  final direct = _refNonNeg(ref, const [
    'strainMin',
    'needStrainMin',
    'strainNeedMin',
    'strainBonusMin',
    'need_strain_min',
    'need_from_recent_strain_min',
  ]);
  if (direct != null) return direct;
  final nested = _nestedSleepNeeded(ref);
  if (nested == null) return null;
  final nestedMin = _refNonNeg(nested, const [
    'strainMin',
    'need_from_recent_strain_min',
  ]);
  if (nestedMin != null) return nestedMin;
  final ms = _nonNegNum(nested['need_from_recent_strain_milli']);
  return ms == null ? null : ms / 60000.0;
}

double? _refAppliedDebtMin(Map<String, dynamic> ref) {
  final direct = _refNonNeg(ref, const [
    'appliedDebtMin',
    'needDebtMin',
    'debtNeedMin',
    'need_debt_min',
    'need_from_sleep_debt_min',
  ]);
  if (direct != null) return direct;
  final nested = _nestedSleepNeeded(ref);
  if (nested == null) return null;
  final nestedMin = _refNonNeg(nested, const [
    'appliedDebtMin',
    'debtMin',
    'need_from_sleep_debt_min',
  ]);
  if (nestedMin != null) return nestedMin;
  final ms = _nonNegNum(nested['need_from_sleep_debt_milli']);
  return ms == null ? null : ms / 60000.0;
}

double? _refNapCreditMin(Map<String, dynamic> ref) {
  final explicitCredit = _refNonNeg(ref, const [
    'napCreditMin',
    'nap_credit_min',
  ]);
  if (explicitCredit != null) return explicitCredit;
  for (final k in const [
    'needNapMin',
    'napNeedMin',
    'need_nap_min',
    'need_from_recent_nap_min',
  ]) {
    final signed = _finiteNum(ref[k]);
    if (signed != null) {
      return signed == 0 ? 0.0 : signed.abs();
    }
  }
  final nested = _nestedSleepNeeded(ref);
  if (nested == null) return null;
  final nestedCredit = _refNonNeg(nested, const [
    'napCreditMin',
    'nap_credit_min',
  ]);
  if (nestedCredit != null) return nestedCredit;
  final nestedSigned = _finiteNum(nested['need_from_recent_nap_min']);
  if (nestedSigned != null) {
    return nestedSigned == 0 ? 0.0 : nestedSigned.abs();
  }
  final ms = _finiteNum(nested['need_from_recent_nap_milli']);
  if (ms == null) return null;
  return ms == 0 ? 0.0 : (ms / 60000.0).abs();
}

({int? wakeEvents, bool hasUnknownSpans}) _analyzeHypnogram(Object? raw) {
  if (raw is! List || raw.isEmpty) {
    return (wakeEvents: null, hasUnknownSpans: false);
  }
  var hasSleep = false;
  var hasUnknown = false;
  var inAwakeAfterSleep = false;
  var wakeEvents = 0;

  for (final entry in raw) {
    if (entry is! Map) continue;
    final stage = entry['stage']?.toString();
    switch (stage) {
      case 'light':
      case 'nrem':
      case 'deep':
      case 'rem':
        if (inAwakeAfterSleep) {
          wakeEvents++;
          inAwakeAfterSleep = false;
        }
        hasSleep = true;
      case 'awake':
      case 'wake':
        if (hasSleep) {
          inAwakeAfterSleep = true;
        }
      default:
        hasUnknown = true;
        // An unobserved span breaks continuity; do not treat it as a wake event.
        inAwakeAfterSleep = false;
    }
  }
  return (
    wakeEvents: hasSleep ? wakeEvents : null,
    hasUnknownSpans: hasUnknown,
  );
}
