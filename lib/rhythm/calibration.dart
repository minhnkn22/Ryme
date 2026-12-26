// Personal, opt-in display calibration. Never changes stored physiological
// measurements, workout targets, notification bands, exports or health writes.
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import '../compute/derivation_engine.dart' show kAlgoVersion;
import '../state/prefs.dart';

typedef MatchDay = ({String day, double local, double reference});

class Calibration {
  final double shift;
  final String through;
  final double before, after;
  final int validationDays;
  const Calibration(
    this.shift,
    this.through,
    this.before,
    this.after,
    this.validationDays,
  );

  /// A robust correction for a systematic personal bias. Train on earlier
  /// dates only. Do not refit on the later validation set.
  static Calibration? fit(List<MatchDay> input, {required bool strain}) {
    final ceil = strain ? 21.0 : 100.0;
    final pairs =
        input
            .where(
              (p) =>
                  p.reference.isFinite &&
                  p.local.isFinite &&
                  p.local > 0 &&
                  p.local <= ceil &&
                  p.reference >= 0 &&
                  p.reference <= ceil,
            )
            .toList()
          ..sort((a, b) => a.day.compareTo(b.day));
    if (pairs.length < 28 ||
        pairs.map((p) => p.day).toSet().length != pairs.length) {
      return null;
    }
    final hold = math.max(7, pairs.length ~/ 4);
    final split = pairs.length - hold;
    final residuals =
        pairs.take(split).map((p) => p.reference - p.local).toList()..sort();
    final median = (residuals[(split - 1) ~/ 2] + residuals[split ~/ 2]) / 2;
    final shift = double.parse(median.toStringAsFixed(strain ? 1 : 0));
    if (shift == 0 || shift.abs() > ceil * .2) return null;
    double before = 0, after = 0, worst = 0, adjustedWorst = 0;
    int wins = 0;
    for (final p in pairs.skip(split)) {
      final a = (p.local - p.reference).abs();
      final b = ((p.local + shift).clamp(0.0, ceil) - p.reference).abs();
      before += a;
      after += b;
      worst = math.max(worst, a);
      adjustedWorst = math.max(adjustedWorst, b);
      if (b < a) wins++;
    }
    if (wins * 3 < hold * 2 ||
        after >= before * .9 ||
        adjustedWorst > worst + 1e-6) {
      return null;
    }
    return Calibration(
      shift,
      pairs.last.day,
      before / hold,
      after / hold,
      hold,
    );
  }
}

class PersonalDials {
  static const _key = 'rhythm.displayCalibration.v1';
  static final revision = ValueNotifier<int>(0);
  static Future<bool> save(Map<String, Calibration> data) async {
    final value = data.isEmpty
        ? ''
        : jsonEncode({
            'version': kAlgoVersion,
            for (final e in data.entries)
              e.key: {'through': e.value.through, 'shift': e.value.shift},
          });
    final ok = await Prefs.setStringAcked(_key, value);
    if (ok) revision.value++;
    return ok;
  }

  static bool get enabled => Prefs.getString(_key, '').isNotEmpty;
  static Map<String, double> forDay(
    String day, {
    required bool today,
    String? source,
  }) {
    try {
      final raw = source ?? Prefs.getString(_key, '');
      if (raw.isEmpty) return const {};
      final data = jsonDecode(raw);
      if (data is! Map || data['version'] != kAlgoVersion) return const {};
      final out = <String, double>{};
      for (final key in ['sleep', 'recovery', if (!today) 'strain']) {
        final entry = data[key];
        if (entry is! Map) continue;
        final end = entry['through'], shift = entry['shift'];
        if (end is! String ||
            DateTime.tryParse(end) == null ||
            day.compareTo(end) <= 0) {
          continue;
        }
        if (shift is num &&
            shift.isFinite &&
            shift.abs() <= (key == 'strain' ? 4.2 : 20)) {
          out[key] = shift.toDouble();
        }
      }
      return out;
    } catch (_) {
      return const {};
    }
  }
}
