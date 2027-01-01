// Read-only muscular load estimation from logged strength sets (`strength_set`)
// and load-space blending into Ryme Day Strain via analytics' strain curve.
//
// Never persisted into `day_result` or `metric_series`; canonical OpenStrap
// cardio strain stays untouched and is always shown beside any blend.

import 'dart:math' as math;

import 'package:openstrap_analytics/onehz.dart'
    show maximalNetTrimp, strainCurvature, strainFromNetTrimp;

import '../data/day_label.dart'
    show dayLabelBefore, dayLabelOf, localDayEndSec, localDayStartSec;
import '../data/db.dart' show LocalDb;
import '../ui2/activity/catalogue.dart' show exerciseByKey;
import '../ui2/activity/strength_log_rows.dart' show strengthLogFromRows;
import '../ui2/activity/strength_progress.dart'
    show kOneRepMaxReps, strengthProgressFrom;
import '../ui2/activity/summary.dart' show LoggedSet, StrengthLog, oneRepMax;

/// Stated design anchor converting muscular load points to equivalent net TRIMP:
/// 20 hard compound sets (8 reps at 75% of 1RM, RPE 8, neutral rest, w = 1.0)
/// give 90 load points → 60.3 net TRIMP → strain ≈ 8.8 on their own.
const double kMuscularLoadBeta = 0.67;

/// Daily muscular net-TRIMP ceiling (maps to strain ≈ 14.2 from lifting alone).
const double kMuscularNetTrimpCap = 150.0;

/// Trailing calendar-day window for per-exercise Epley 1RM history.
const int kMuscularOneRmWindowDays = 90;

typedef MuscularLoad = ({
  double? points,
  int scoredSets,
  int totalSets,
  double? strainAlone,
  Map<String, double> byExercise,
});

const MuscularLoad _emptyMuscularLoad = (
  points: null,
  scoredSets: 0,
  totalSets: 0,
  strainAlone: null,
  byExercise: <String, double>{},
);

/// Muscle-group weighting factor `w_e` for an exercise category from
/// `ExerciseDef.category`. Unknown or missing categories default to `0.7`.
double muscularCategoryWeight(String? category) {
  switch (category?.trim().toLowerCase()) {
    case 'legs':
    case 'back':
      return 1.0;
    case 'chest':
      return 0.8;
    case 'shoulders':
      return 0.7;
    case 'arms':
      return 0.5;
    case 'calves':
    case 'abs':
      return 0.4;
    default:
      return 0.7;
  }
}

/// Exact inverse of `strainFromNetTrimp` below saturation (minimal equivalent
/// net TRIMP at 21).
double netTrimpFromStrain(double strain) {
  if (!strain.isFinite || strain <= 0) return 0.0;
  final s = strain.clamp(0.0, 21.0).toDouble();
  return maximalNetTrimp *
      (math.pow(strainCurvature, s / 21.0).toDouble() - 1.0) /
      (strainCurvature - 1.0);
}

/// Score muscular load points over a list of logged sets.
///
/// Each set requires `reps > 0` and either (finite positive load + finite
/// positive 1RM estimate) or a valid recorded RPE (1–10). Zero kg is treated as
/// unloaded; negative/non-finite loads, out-of-range RPEs, and holds without
/// reps are unscored. If fewer than half of the sets are scored, [points] and
/// [strainAlone] are null.
MuscularLoad muscularLoadOf(
  List<LoggedSet> sets, {
  required Map<String, double> oneRm,
  required String? Function(String exerciseKey) category,
}) {
  final total = sets.length;
  if (total == 0) return _emptyMuscularLoad;

  var scored = 0;
  var sum = 0.0;
  final byExercise = <String, double>{};

  for (final set in sets) {
    final score = _scoreSet(set, oneRm: oneRm, category: category);
    if (score == null) continue;
    scored++;
    sum += score;
    byExercise[set.exerciseKey] = (byExercise[set.exerciseKey] ?? 0.0) + score;
  }

  // Fewer than half of logged sets scored → abstain honestly.
  if (scored == 0 || scored * 2 < total) {
    return (
      points: null,
      scoredSets: scored,
      totalSets: total,
      strainAlone: null,
      byExercise: const <String, double>{},
    );
  }

  final netMusc = math.min(kMuscularNetTrimpCap, kMuscularLoadBeta * sum);
  final alone = strainFromNetTrimp(netMusc);
  return (
    points: sum,
    scoredSets: scored,
    totalSets: total,
    strainAlone: alone,
    byExercise: Map<String, double>.unmodifiable(byExercise),
  );
}

double? _scoreSet(
  LoggedSet set, {
  required Map<String, double> oneRm,
  required String? Function(String exerciseKey) category,
}) {
  final reps = set.reps;
  if (reps <= 0) return null;

  final rawLoad = set.loadKg;
  if (rawLoad != null && (!rawLoad.isFinite || rawLoad < 0)) return null;
  final load = rawLoad != null && rawLoad > 0 ? rawLoad : null;

  final rpe = set.rpe;
  if (rpe != null && (rpe < 1 || rpe > 10)) return null;

  final rawOneRm = oneRm[set.exerciseKey];
  final e1rm =
      rawOneRm != null && rawOneRm.isFinite && rawOneRm > 0 ? rawOneRm : null;

  final double intensity;
  final double rir;

  if (load != null && e1rm != null) {
    intensity = load / e1rm;
    if (!intensity.isFinite || intensity <= 0) return null;
    rir = rpe != null
        ? (10 - rpe).toDouble()
        : math.max(0.0, 30.0 * (1.0 / intensity - 1.0) - reps);
  } else if (rpe != null) {
    rir = (10 - rpe).toDouble();
    intensity = 1.0 / (1.0 + (reps + rir) / 30.0);
  } else {
    return null;
  }

  final clampedIntensity = intensity.clamp(0.3, 1.0).toDouble();
  final proximity = (1.25 - 0.125 * rir).clamp(0.5, 1.25).toDouble();

  final rest = set.restSec;
  final density = rest != null && rest >= 0
      ? 1.0 + 0.1 * ((120.0 - rest) / 60.0).clamp(-1.0, 1.0).toDouble()
      : 1.0;

  final weight = muscularCategoryWeight(category(set.exerciseKey));
  final points =
      reps * clampedIntensity * clampedIntensity * proximity * density * weight;
  return points.isFinite && points > 0 ? points : null;
}

/// Blend canonical OpenStrap cardio strain (0–21) with daily muscular load
/// points in net-TRIMP load space through analytics' strain map.
///
/// Returns null if either side is absent, non-finite, or negative. Returns the
/// exact cardio strain when [muscularPoints] is zero, and never exceeds 21.
double? blendedStrain(num? cardioStrain, double? muscularPoints) {
  if (cardioStrain == null || muscularPoints == null) return null;
  final cardio = cardioStrain.toDouble();
  if (!cardio.isFinite || !muscularPoints.isFinite) return null;
  if (cardio < 0 || muscularPoints < 0) return null;
  final clampedCardio = cardio.clamp(0.0, 21.0).toDouble();
  if (muscularPoints == 0) return clampedCardio;

  final netCardio = netTrimpFromStrain(clampedCardio);
  final netMusc =
      math.min(kMuscularNetTrimpCap, kMuscularLoadBeta * muscularPoints);
  return strainFromNetTrimp(netCardio + netMusc);
}

/// Compute muscular load for a single session (saved or draft/edited).
///
/// When [currentLog] is supplied, it replaces any DB rows for [sessionId] so
/// unsaved drafts and live edits are scored accurately and counted once in the
/// trailing 90-day 1RM calculation. Prior 1RM history includes only finished,
/// non-private sessions starting on or before this session (never future sets).
Future<MuscularLoad> readSessionMuscularLoad(
  String sessionId, {
  StrengthLog? currentLog,
}) async {
  final sessionRow =
      sessionId.isEmpty ? null : await LocalDb.session(sessionId);

  final List<LoggedSet> sets;
  if (currentLog != null) {
    sets = currentLog.sets;
  } else if (sessionId.isEmpty) {
    return _emptyMuscularLoad;
  } else {
    final rows = await LocalDb.strengthSets(sessionId);
    sets = strengthLogFromRows(rows).sets;
  }

  if (sets.isEmpty) return _emptyMuscularLoad;

  final targetTs = _inferTargetTs(sessionRow, sets);
  final windowStartSec = _windowStartSecFor(targetTs);

  final loadedKeys = _loadedExerciseKeys(sets);
  Map<String, double> oneRm = const {};
  if (loadedKeys.isNotEmpty) {
    final sessions = await LocalDb.sessionsInRange(windowStartSec, targetTs);
    final eligibleIds = <String>{
      for (final s in sessions)
        if (_isEligibleHistorySession(s, excludeId: sessionId))
          s['id'] as String,
    };
    final historyRows = eligibleIds.isEmpty
        ? const <Map<String, Object?>>[]
        : await LocalDb.strengthProgressRows();
    oneRm = _buildOneRmMap(
      targetSets: sets,
      loadedKeys: loadedKeys,
      historyRows: historyRows,
      eligibleSessionIds: eligibleIds,
      windowStartSec: windowStartSec,
      targetTs: targetTs,
    );
  }

  return muscularLoadOf(
    sets,
    oneRm: oneRm,
    category: (key) => exerciseByKey(key)?.category,
  );
}

/// Sum muscular load points across all finished, non-private strength sessions
/// starting in local calendar [day] (`[local midnight, next midnight)`), once
/// per session ID. Returns null when the day has no usable strength sessions.
Future<double?> readDayMuscularPoints(String day) async {
  final dayStart = localDayStartSec(day);
  final dayEnd = localDayEndSec(day);
  if (dayStart == null || dayEnd == null || dayEnd <= dayStart) return null;

  final dayRows = await LocalDb.sessionsInRange(dayStart, dayEnd - 1);
  final daySessions = <({String id, int startTs})>[];
  final seenIds = <String>{};
  for (final s in dayRows) {
    if (!_isEligibleHistorySession(s)) continue;
    final id = s['id'] as String;
    final startTs = (s['start_ts'] as num?)?.toInt();
    if (startTs == null || startTs < dayStart || startTs >= dayEnd) continue;
    if (!seenIds.add(id)) continue;
    daySessions.add((id: id, startTs: startTs));
  }
  if (daySessions.isEmpty) return null;

  // Score chronologically so an earlier session on the same day never sees a
  // later session's 1RM.
  daySessions.sort((a, b) => a.startTs.compareTo(b.startTs));

  final sessionLogs = <({String id, int startTs, List<LoggedSet> sets})>[];
  var anyLoaded = false;
  for (final s in daySessions) {
    final rows = await LocalDb.strengthSets(s.id);
    if (rows.isEmpty) continue;
    final sets = strengthLogFromRows(rows).sets;
    if (sets.isEmpty) continue;
    if (!anyLoaded && _loadedExerciseKeys(sets).isNotEmpty) {
      anyLoaded = true;
    }
    sessionLogs.add((id: s.id, startTs: s.startTs, sets: sets));
  }
  if (sessionLogs.isEmpty) return null;

  List<Map<String, dynamic>> historySessions = const [];
  List<Map<String, Object?>> progressRows = const [];
  if (anyLoaded) {
    final earliestWindowStart = _windowStartSecFor(sessionLogs.first.startTs);
    final latestTargetTs = sessionLogs.last.startTs;
    historySessions =
        await LocalDb.sessionsInRange(earliestWindowStart, latestTargetTs);
    progressRows = await LocalDb.strengthProgressRows();
  }

  var totalPoints = 0.0;
  var anyScored = false;

  for (final entry in sessionLogs) {
    final loadedKeys = _loadedExerciseKeys(entry.sets);
    Map<String, double> oneRm = const {};
    if (loadedKeys.isNotEmpty) {
      final winStart = _windowStartSecFor(entry.startTs);
      final eligibleIds = <String>{
        for (final s in historySessions)
          if (_isEligibleHistorySession(s, excludeId: entry.id))
            if ((s['start_ts'] as num?)?.toInt() case final ts?
                when ts >= winStart && ts <= entry.startTs)
              s['id'] as String,
      };
      oneRm = _buildOneRmMap(
        targetSets: entry.sets,
        loadedKeys: loadedKeys,
        historyRows: progressRows,
        eligibleSessionIds: eligibleIds,
        windowStartSec: winStart,
        targetTs: entry.startTs,
      );
    }

    final load = muscularLoadOf(
      entry.sets,
      oneRm: oneRm,
      category: (key) => exerciseByKey(key)?.category,
    );
    if (load.points != null && load.points! > 0) {
      totalPoints += load.points!;
      anyScored = true;
    }
  }

  return anyScored ? totalPoints : null;
}

int _inferTargetTs(Map<String, dynamic>? sessionRow, List<LoggedSet> sets) {
  final startTs = (sessionRow?['start_ts'] as num?)?.toInt();
  if (startTs != null && startTs > 0) return startTs;
  int? earliest;
  for (final s in sets) {
    final ts = s.at.millisecondsSinceEpoch ~/ 1000;
    if (ts > 0 && (earliest == null || ts < earliest)) {
      earliest = ts;
    }
  }
  return earliest ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
}

int _windowStartSecFor(int targetTs) {
  final targetDay =
      dayLabelOf(DateTime.fromMillisecondsSinceEpoch(targetTs * 1000));
  final startDay = dayLabelBefore(targetDay, kMuscularOneRmWindowDays);
  final startSec = startDay != null ? localDayStartSec(startDay) : null;
  return startSec ?? (targetTs - kMuscularOneRmWindowDays * 86400);
}

bool _isEligibleHistorySession(
  Map<String, dynamic> row, {
  String? excludeId,
}) {
  final id = row['id'];
  if (id is! String || id.isEmpty) return false;
  if (excludeId != null && id == excludeId) return false;
  if (row['status'] != 'done') return false;
  final isPrivate = (row['private'] as num?)?.toInt() ?? 0;
  return isPrivate == 0;
}

Set<String> _loadedExerciseKeys(List<LoggedSet> sets) => {
      for (final s in sets)
        if (s.reps > 0 && s.loadKg != null && s.loadKg!.isFinite && s.loadKg! > 0)
          s.exerciseKey,
    };

Map<String, double> _buildOneRmMap({
  required List<LoggedSet> targetSets,
  required Set<String> loadedKeys,
  required List<Map<String, Object?>> historyRows,
  required Set<String> eligibleSessionIds,
  required int windowStartSec,
  required int targetTs,
}) {
  final filtered = <Map<String, Object?>>[
    for (final r in historyRows)
      if (loadedKeys.contains(r['exercise_key']) &&
          eligibleSessionIds.contains(r['session_id']))
        if ((r['session_ts'] as num?)?.toInt() case final ts?
            when ts >= windowStartSec && ts <= targetTs)
          r,
  ];

  final best = <String, double>{};
  for (final progress in strengthProgressFrom(filtered)) {
    final est = oneRepMax(progress.bestOneRepMax?.bestOneRepMax);
    if (est != null && est.isFinite && est > 0) {
      best[progress.key] = est;
    }
  }

  // Include the target session's own sets once (sets of ≤ kOneRepMaxReps only).
  for (final s in targetSets) {
    if (s.reps < 1 || s.reps > kOneRepMaxReps) continue;
    final kg = s.loadKg;
    if (kg == null || !kg.isFinite || kg <= 0) continue;
    final est = oneRepMax(s);
    if (est == null || !est.isFinite || est <= 0) continue;
    final prev = best[s.exerciseKey];
    if (prev == null || est > prev) {
      best[s.exerciseKey] = est;
    }
  }

  return best;
}
