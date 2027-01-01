// Pure presentation model for Journal Impact cards.
//
// Reads the exact map returned by `LocalRepository.getJournalInsights`
// (`insights` + `numeric_insights`) without recalculating any statistics,
// altering selection, or inventing confidence tiers.

import 'sleep_journal_copy.dart';

typedef ImpactLine = ({
  String outcome,
  String figure,
  bool helped,
  String? evidence,
  String? confidence,
});

typedef ImpactCard = ({
  String behaviour,
  bool dose,
  List<ImpactLine> lines,
});

/// Distinguishes a successful read (possibly with zero findings) from a failed
/// read that should offer a retry action.
sealed class JournalImpactState {
  const JournalImpactState();
}

final class JournalImpactLoaded extends JournalImpactState {
  final List<ImpactCard> cards;
  const JournalImpactLoaded(this.cards);
  bool get isEmpty => cards.isEmpty;
}

final class JournalImpactFailed extends JournalImpactState {
  const JournalImpactFailed();
}

/// Runs [read] and separates an empty result from a read error.
Future<JournalImpactState> loadJournalImpact(
  Future<Map<String, dynamic>> Function() read,
) async {
  try {
    final raw = await read();
    return JournalImpactLoaded(impactCards(raw));
  } catch (_) {
    return const JournalImpactFailed();
  }
}

/// Groups tag (`insights`) and numeric (`numeric_insights`) findings from
/// `getJournalInsights` into ordered [ImpactCard]s keyed by `(source, id)`.
///
/// Both lists are read independently so a numeric-only or tag-only response
/// renders intact, malformed rows are skipped without losing valid siblings,
/// and unknown keys are ignored.
List<ImpactCard> impactCards(Map<String, dynamic> journalInsights) {
  final grouped = <({String source, String id}), _CardBuilder>{};

  final rawTags = journalInsights['insights'];
  if (rawTags is List) {
    for (final item in rawTags) {
      if (item is! Map) continue;
      final parsed = _parseTagRow(item);
      if (parsed == null) continue;
      final key = (source: 'tag', id: parsed.id);
      grouped
          .putIfAbsent(
            key,
            () => _CardBuilder(behaviour: parsed.behaviour, dose: false),
          )
          .lines
          .add(parsed.line);
    }
  }

  final rawNumeric = journalInsights['numeric_insights'];
  if (rawNumeric is List) {
    for (final item in rawNumeric) {
      if (item is! Map) continue;
      final parsed = _parseNumericRow(item);
      if (parsed == null) continue;
      final key = (
        source: parsed.dose ? 'numeric_dose' : 'numeric_binary',
        id: parsed.id,
      );
      grouped
          .putIfAbsent(
            key,
            () => _CardBuilder(behaviour: parsed.behaviour, dose: parsed.dose),
          )
          .lines
          .add(parsed.line);
    }
  }

  return [
    for (final builder in grouped.values)
      (
        behaviour: builder.behaviour,
        dose: builder.dose,
        lines: List<ImpactLine>.unmodifiable(builder.lines),
      ),
  ];
}

// ── internal parsing & formatting ────────────────────────────────────────────

class _CardBuilder {
  final String behaviour;
  final bool dose;
  final List<ImpactLine> lines = <ImpactLine>[];
  _CardBuilder({required this.behaviour, required this.dose});
}

({String id, String behaviour, ImpactLine line})? _parseTagRow(Map row) {
  final tag = _nonEmptyString(row['tag']);
  final outcomeKey = _nonEmptyString(row['outcome']);
  final helped = row['helped'];
  if (tag == null || outcomeKey == null || helped is! bool) return null;

  final deltaPct = _finiteNum(row['delta_pct']);
  final delta = _finiteNum(row['delta']);
  if (deltaPct == null && delta == null) return null;

  final unit = _stringOrEmpty(row['unit']);
  final outcome = _outcomeLabel(outcomeKey, row['outcome_label']);
  final figure = deltaPct != null
      ? _formatSignedPercent(deltaPct)
      : _formatOutcomeDelta(delta!, outcomeKey, unit);

  final nWith = _positiveInt(row['n_with']);
  final nWithout = _positiveInt(row['n_without']);
  final counts = formatImpactCounts(nWith: nWith, nWithout: nWithout);
  final evidenceParts = <String>[
    if (deltaPct != null && delta != null)
      _formatOutcomeDelta(delta, outcomeKey, unit),
    ?counts,
  ];
  final evidence = evidenceParts.isEmpty ? null : evidenceParts.join(' · ');

  // Tag correlations do not return a q-value; never invent a confidence tier.
  final confidence = formatAdjustedQ(_finiteNum(row['q']));

  return (
    id: tag,
    behaviour: _humanizeKey(tag),
    line: (
      outcome: outcome,
      figure: figure,
      helped: helped,
      evidence: evidence,
      confidence: confidence,
    ),
  );
}

({String id, String behaviour, bool dose, ImpactLine line})? _parseNumericRow(
  Map row,
) {
  final field = _nonEmptyString(row['field']);
  final outcomeKey = _nonEmptyString(row['outcome']);
  final helped = row['helped'];
  if (field == null || outcomeKey == null || helped is! bool) return null;

  final behaviour = _nonEmptyString(row['field_label']) ?? _humanizeKey(field);
  final outcome = _outcomeLabel(outcomeKey, row['outcome_label']);
  final unit = _stringOrEmpty(row['unit']);
  final confidence = formatAdjustedQ(_finiteNum(row['q']));
  final isBinary = row['binary'] == true;

  if (isBinary) {
    final delta = _finiteNum(row['delta']);
    if (delta == null) return null;
    final figure = _formatOutcomeDelta(delta, outcomeKey, unit);
    final evidence = formatImpactCounts(
      nWith: _positiveInt(row['n_with']),
      nWithout: _positiveInt(row['n_without']),
      n: _positiveInt(row['n']),
    );
    return (
      id: field,
      behaviour: behaviour,
      dose: false,
      line: (
        outcome: outcome,
        figure: figure,
        helped: helped,
        evidence: evidence,
        confidence: confidence,
      ),
    );
  }

  final rho = _finiteNum(row['rho']);
  if (rho == null || rho < -1 || rho > 1 || rho == 0) return null;

  final slope = _finiteNum(row['slope_per_unit']);
  final String figure;
  if (slope != null && slope != 0) {
    final (scale, stepUnit) = _doseStep(field, _stringOrEmpty(row['field_unit']));
    final perStep = slope * scale;
    figure = '${_formatOutcomeDelta(perStep, outcomeKey, unit)} / $stepUnit';
  } else if (field == 'caffeine_last_min') {
    figure = rho > 0 ? higherWhenLaterLabel : lowerWhenLaterLabel;
  } else {
    figure = rho > 0 ? higherWithMoreLabel : lowerWithMoreLabel;
  }

  final n = _positiveInt(row['n']);
  final counts = formatImpactCounts(n: n);
  final lo = _finiteNum(row['rho_low']);
  final hi = _finiteNum(row['rho_high']);
  final intervalText =
      lo != null && hi != null && lo >= -1 && lo <= 1 && hi >= -1 && hi <= 1
      ? ' (${lo.toStringAsFixed(2)} to ${hi.toStringAsFixed(2)})'
      : '';
  final corrText = 'rank correlation ${rho.toStringAsFixed(2)}$intervalText';

  final evidenceParts = <String>[
    ?counts,
    corrText,
    if (field == 'caffeine_last_min') caffeineTimingCaveat,
  ];

  return (
    id: field,
    behaviour: behaviour,
    dose: true,
    line: (
      outcome: outcome,
      figure: figure,
      helped: helped,
      evidence: evidenceParts.join(' · '),
      confidence: confidence,
    ),
  );
}

(double, String) _doseStep(String field, String rawFieldUnit) {
  if (field == 'caffeine_last_min') {
    return (60.0, hourLaterUnit);
  }
  if (rawFieldUnit.isEmpty) {
    return (1.0, pointUnit);
  }
  final singular =
      rawFieldUnit.endsWith('s') && rawFieldUnit.length > 1
      ? rawFieldUnit.substring(0, rawFieldUnit.length - 1)
      : rawFieldUnit;
  return (1.0, singular);
}

String _outcomeLabel(String outcomeKey, Object? rawLabel) {
  final label = _nonEmptyString(rawLabel);
  if (label != null) {
    return label.toLowerCase() == 'readiness' ? 'Recovery' : label;
  }
  return switch (outcomeKey) {
    'readiness' => 'Recovery',
    'rmssd' => 'HRV',
    'rhr' => 'Resting HR',
    'efficiency' => 'Sleep efficiency',
    _ => _humanizeKey(outcomeKey),
  };
}

String _formatSignedPercent(double pct) {
  if (pct == 0) return '0%';
  final sign = pct > 0 ? '+' : '-';
  final abs = pct.abs();
  final mag = abs >= 1 ? abs.round().toString() : abs.toStringAsFixed(1);
  return '$sign$mag%';
}

String _formatOutcomeDelta(double delta, String outcomeKey, String unit) {
  final signed = _signedAmount(delta);
  if (unit == '%' || outcomeKey == 'efficiency') {
    return '$signed percentage pts';
  }
  if (unit.isEmpty || outcomeKey == 'readiness') {
    return '$signed pts';
  }
  return '$signed $unit';
}

String _signedAmount(double v) {
  if (v == 0) return '0';
  final sign = v > 0 ? '+' : '-';
  final abs = v.abs();
  final String mag;
  if (abs >= 10) {
    mag = abs.round().toString();
  } else if ((abs - abs.roundToDouble()).abs() < 1e-9) {
    mag = abs.round().toString();
  } else if (abs >= 0.1) {
    mag = abs.toStringAsFixed(1);
  } else {
    mag = abs.toStringAsFixed(2);
  }
  return '$sign$mag';
}

String _humanizeKey(String raw) {
  final cleaned = raw.trim().replaceAll(RegExp(r'[_-]+'), ' ').replaceAll(
    RegExp(r'\s+'),
    ' ',
  );
  if (cleaned.isEmpty) return raw;
  if (cleaned == cleaned.toLowerCase()) {
    return cleaned[0].toUpperCase() + cleaned.substring(1);
  }
  return cleaned;
}

String? _nonEmptyString(Object? v) {
  if (v is! String) return null;
  final s = v.trim();
  return s.isEmpty ? null : s;
}

String _stringOrEmpty(Object? v) => v is String ? v.trim() : '';

double? _finiteNum(Object? v) => v is num && v.isFinite ? v.toDouble() : null;

int? _positiveInt(Object? v) {
  if (v is int && v > 0) return v;
  if (v is num && v.isFinite && v > 0 && v == v.truncateToDouble()) {
    return v.toInt();
  }
  return null;
}
