// Store only versioned opt-in choices and coefficients, never comparison rows.
import 'dart:convert';
import '../compute/derivation_engine.dart' show kAlgoVersion;
import '../state/prefs.dart';
import 'band_model.dart';
import 'calibration.dart';
import 'score_fit.dart';

class ModelSettings {
  static const key = 'rhythm.openDials.v1';
  static const revision = 1;
  final bool enabled;
  final Map<String, CurveFit> fits;
  const ModelSettings({this.enabled = false, this.fits = const {}});
  String encode() => jsonEncode({
    'engine': kAlgoVersion,
    'revision': revision,
    'enabled': enabled,
    'fits': {for (final item in fits.entries) item.key: item.value.toJson()},
  });
  static ModelSettings load([String? source]) {
    try {
      final raw = source ?? Prefs.getString(key, '');
      if (raw.isEmpty) return const ModelSettings();
      final value = jsonDecode(raw);
      if (value is! Map ||
          value['engine'] != kAlgoVersion ||
          value['revision'] != revision ||
          value['fits'] is! Map) {
        return const ModelSettings();
      }
      final fits = <String, CurveFit>{};
      for (final k in ['sleep', 'strain', 'recovery']) {
        final curve = CurveFit.parse(
          value['fits'][k],
          k == 'strain' ? 21 : 100,
        );
        if (curve != null) fits[k] = curve;
      }
      return ModelSettings(enabled: value['enabled'] == true, fits: fits);
    } catch (_) {
      return const ModelSettings();
    }
  }

  Future<bool> save() async {
    final ok = await Prefs.setStringAcked(key, encode());
    if (ok) PersonalDials.revision.value++;
    return ok;
  }

  ({Map<String, double> values, Set<String> corrected}) project(
    Projection p, {
    required bool today,
  }) {
    final out = <String, double>{};
    final corrected = <String>{};
    if (enabled) {
      for (final e in p.values.entries) {
        if (today && e.key == 'strain') continue;
        final model = fits[e.key];
        double? adjusted;
        if (model != null && p.day.compareTo(model.through) > 0) {
          adjusted = model.apply(e.value, p.feature(e.key));
        }
        if (adjusted != null) corrected.add(e.key);
        out[e.key] = adjusted ?? e.value;
      }
    }
    return (values: out, corrected: corrected);
  }
}
