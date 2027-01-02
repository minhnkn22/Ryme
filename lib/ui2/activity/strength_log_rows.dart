// `strength_set` DB row decoding shared between the Activity tab and Ryme
// muscular load scoring. Preserves rest_sec, hold_sec, rpe, load_kg (keeping
// null distinct from 0) and malformed-safe UTF-8 notes.

import 'dart:convert' show utf8;

import 'summary.dart' show LoggedSet, StrengthLog;

/// Decode a `strength_set.note` column value safely to a string.
String parseStrengthNote(Object? val) {
  if (val == null) return '';
  if (val is String) return val;
  if (val is List<int>) {
    try {
      return utf8.decode(val, allowMalformed: true);
    } catch (_) {
      return '';
    }
  }
  return '$val';
}

/// `strength_set` rows → the log the summary renders and muscular load scores.
/// `load_kg` stays null when it was null: a bodyweight set is not a zero-kilo
/// set.
StrengthLog strengthLogFromRows(List<Map<String, Object?>> rows) => StrengthLog([
      for (final r in rows)
        LoggedSet(
          (r['exercise_key'] as String?) ?? '',
          (r['reps'] as num?)?.toInt() ?? 0,
          loadKg: (r['load_kg'] as num?)?.toDouble(),
          rpe: (r['rpe'] as num?)?.toInt(),
          restSec: (r['rest_sec'] as num?)?.toInt(),
          holdSec: (r['hold_sec'] as num?)?.toInt(),
          note: parseStrengthNote(r['note']),
          at: DateTime.fromMillisecondsSinceEpoch(
              ((r['at_ts'] as num?)?.toInt() ?? 0) * 1000),
        ),
    ]);
