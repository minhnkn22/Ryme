// Pure presentation model for Journal Impact cards, plus a strictly WHOOP-only
// BH-corrected fallback when native measured insights are still empty.
//
// Reads the exact map returned by `LocalRepository.getJournalInsights`
// (`insights` + `numeric_insights`) without recalculating any statistics,
// altering selection, or inventing confidence tiers. When native insights are
// empty, falls back to running pinned `openstrap_analytics`
// `journalCorrelations` off the UI isolate strictly over `ryme_whoop_ref`
// outcomes (never mixing WHOOP and native days).

import 'dart:convert';
import 'dart:isolate';

import 'package:openstrap_analytics/onehz.dart' as ana;

import '../data/day_label.dart' show dayLabelBefore, todayLabel;
import '../data/db.dart' show LocalDb;
import 'sleep_journal_copy.dart';

/// Trailing calendar-day window for the WHOOP-only journal insights fallback.
const int kWhoopJournalWindowDays = 365;

/// Minimum distinct journaled dates before correlating behaviours.
const int _kMinJournalDates = 4;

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
  final bool imported;
  const JournalImpactLoaded(this.cards, {this.imported = false});
  bool get isEmpty => cards.isEmpty;
}

final class JournalImpactFailed extends JournalImpactState {
  const JournalImpactFailed();
}

/// Runs [read] and separates an empty result from a read error.
///
/// Native measured insights always take precedence. When [read] succeeds with
/// zero cards and [whoopFallback] is true, falls back to running pinned
/// `openstrap_analytics` `journalCorrelations` off the UI isolate strictly over
/// `ryme_whoop_ref` outcomes from the trailing 365 days (never mixing native
/// and WHOOP days), transparently tagged with [fromWhoopHistory].
Future<JournalImpactState> loadJournalImpact(
  Future<Map<String, dynamic>> Function() read, {
  bool whoopFallback = true,
  String? today,
}) async {
  try {
    final raw = await read();
    final native = impactCards(raw);
    if (native.isNotEmpty || !whoopFallback) {
      return JournalImpactLoaded(native);
    }
    final whoop = await _loadWhoopJournalImpact(today: today);
    return JournalImpactLoaded(whoop, imported: whoop.isNotEmpty);
  } catch (_) {
    return const JournalImpactFailed();
  }
}

Future<List<ImpactCard>> _loadWhoopJournalImpact({String? today}) async {
  final anchor = today ?? todayLabel();
  final since = dayLabelBefore(anchor, kWhoopJournalWindowDays - 1);
  if (since == null || dayLabelBefore(anchor, 0) != anchor) return const [];
  final journalSince =
      dayLabelBefore(anchor, kWhoopJournalWindowDays + 1) ?? since;

  final journal = await LocalDb.journalRows(sinceDaysEpoch: journalSince);
  if (journal.isEmpty) return const [];

  final journalDates = <String>{
    for (final j in journal)
      if (j['date'] case final String d when d.isNotEmpty && d.compareTo(anchor) <= 0) d,
  };
  if (journalDates.length < _kMinJournalDates) return const [];

  final refRows = await LocalDb.rymeWhoopRef(
    from: since, before: dayLabelBefore(anchor, -1),
  );
  if (refRows.isEmpty) return const [];

  // Copy to plain sendable records before crossing into Isolate.run.
  final plainJournal = <({String date, String tagsJson, int? lags})>[
    for (final j in journal)
      if (j['date'] case final String d when d.isNotEmpty && d.compareTo(anchor) <= 0)
        (date: d, tagsJson: (j['tags_json'] as String?) ?? '', lags: j['whoop_lags'] as int?),
  ];
  final plainRefs = <({String date, String json})>[
    for (final r in refRows)
      if (r['date'] case final String d when d.isNotEmpty)
        if (r['json'] case final String raw when raw.isNotEmpty)
          (date: d, json: raw),
  ];
  if (plainRefs.isEmpty) return const [];

  final whoopRaw = await Isolate.run(
    () => _computeWhoopJournalInsights(plainJournal, plainRefs),
  );
  final cards = impactCards(whoopRaw);
  if (cards.isEmpty) return const [];
  return _withSourceDisclosure(cards, fromWhoopHistory);
}

const _whoopOutcomeDefs = <({
  String key,
  String refKey,
  String label,
  bool higherBetter,
  String unit,
})>[
  (
    key: 'readiness',
    refKey: 'recovery',
    label: 'Recovery',
    higherBetter: true,
    unit: '',
  ),
  (
    key: 'rmssd',
    refKey: 'rmssd',
    label: 'HRV',
    higherBetter: true,
    unit: 'ms',
  ),
  (
    key: 'rhr',
    refKey: 'rhr',
    label: 'Resting HR',
    higherBetter: false,
    unit: 'bpm',
  ),
  (
    key: 'efficiency',
    refKey: 'effPct',
    label: 'Sleep efficiency',
    higherBetter: true,
    unit: '%',
  ),
];

/// Pure, isolate-safe BH-corrected tag correlation over strictly WHOOP-only
/// outcomes from `ryme_whoop_ref`. Mirrors `LocalRepositoryImpl.getJournalInsights`
/// including next-day padding (`shiftDayLabel(d, 1)`) for lag-1 evening habits.
Map<String, dynamic> _computeWhoopJournalInsights(
  List<({String date, String tagsJson, int? lags})> journal,
  List<({String date, String json})> refs,
) {
  final tagsByDate = <String, Set<String>>{};
  for (final j in journal) {
    final tags = (tagsByDate[j.date] ??= <String>{});
    tags.addAll(_decodeTagList(j.tagsJson));
  }
  final journalDates = tagsByDate.keys;
  if (journalDates.length < _kMinJournalDates) {
    return const {'insights': [], 'numeric_insights': []};
  }

  final maps = <String, Map<String, double>>{
    for (final od in _whoopOutcomeDefs) od.key: <String, double>{},
  };
  final lagsByDate = {for (final j in journal) j.date: j.lags};
  for (final r in refs) {
    final decoded = _decodeJsonMap(r.json);
    if (decoded == null) continue;
    for (final od in _whoopOutcomeDefs) {
      final v = _finiteNum(decoded[od.refKey]);
      if (v != null && (switch (od.refKey) {
        'rhr' || 'rmssd' => v > 0,
        _ => v >= 0 && v <= 100,
      })) {
        maps[od.key]![r.date] = v;
      }
    }
  }

  // Include each journal day's next day so lag-1 evening habits (alcohol, late
  // meal, etc.) pair with the following morning's Recovery without turning
  // unjournaled padding dates into untagged rows.
  final dates = <String>{
    ...journalDates,
    for (final d in journalDates) ?ana.shiftDayLabel(d, 1),
  }.toList()
    ..sort();

  final outcomes = <String, List<double?>>{
    for (final od in _whoopOutcomeDefs)
      od.key: [for (final d in dates) maps[od.key]![d]],
  };

  // A lag-1 answer alone cannot establish a lag-0 control, or vice versa.
  // Let analytics apply its usual effect floors on each observed set, then
  // adjust the permutation p-values once across the entire family.
  final corr = <ana.JournalTagCorrelation>[];
  for (final lag in [0, 1]) {
    final journalForLag = <ana.JournalDay>[];
    for (final entry in tagsByDate.entries) {
      final tags = {
        for (final tag in entry.value)
          if ((ana.journalTagLagDays[tag] ?? 0) == lag) tag,
      };
      final mask = lagsByDate[entry.key];
      if (mask != null && (mask & (1 << lag)) == 0) {
        continue;
      }
      journalForLag.add(ana.JournalDay(entry.key, tags));
    }
    corr.addAll(ana.journalCorrelations(
      journal: journalForLag,
      dates: dates,
      outcomes: outcomes,
      fdrAlpha: 1,
    ));
  }
  final adjusted = ana.benjaminiHochberg([
    for (final tc in corr) for (final effect in tc.effects) effect.p,
  ]);
  var index = 0;

  final unitOf = {for (final od in _whoopOutcomeDefs) od.key: od.unit};
  final betterOf = {
    for (final od in _whoopOutcomeDefs) od.key: od.higherBetter,
  };
  final labelOf = {for (final od in _whoopOutcomeDefs) od.key: od.label};

  final insights = <Map<String, dynamic>>[];
  for (final tc in corr) {
    for (final e in tc.effects) {
      final q = adjusted[index++];
      if (q == null || !q.isFinite || q > 0.10 ||
          e.insufficient || !e.meaningful || e.pctChange == null) {
        continue;
      }
      final higherOnTag = e.higherSide == 'tagged';
      final betterWhenHigher = betterOf[e.outcome] ?? true;
      final helped = higherOnTag == betterWhenHigher;
      insights.add({
        'tag': tc.tag,
        'outcome': e.outcome,
        'outcome_label': labelOf[e.outcome],
        'delta': e.delta,
        'delta_pct': e.pctChange,
        'unit': unitOf[e.outcome],
        'helped': helped,
        'n_with': e.nTagged,
        'n_without': e.nUntagged,
        'q': q,
      });
    }
  }
  insights.sort(
    (a, b) => (b['delta_pct'] as double).abs().compareTo(
      (a['delta_pct'] as double).abs(),
    ),
  );
  return <String, dynamic>{
    'insights': insights,
    'numeric_insights': const <Map<String, dynamic>>[],
  };
}

List<ImpactCard> _withSourceDisclosure(List<ImpactCard> cards, String note) => [
  for (final card in cards)
    (
      behaviour: card.behaviour,
      dose: card.dose,
      lines: List<ImpactLine>.unmodifiable([
        for (final line in card.lines)
          (
            outcome: line.outcome,
            figure: line.figure,
            helped: line.helped,
            evidence: line.evidence == null
                ? note
                : '${line.evidence} · $note',
            confidence: line.confidence,
          ),
      ]),
    ),
];

List<String> _decodeTagList(String raw) {
  if (raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return [for (final item in decoded) item.toString()];
  } catch (_) {
    return const [];
  }
}

Map<String, dynamic>? _decodeJsonMap(String raw) {
  try {
    final decoded = jsonDecode(raw);
    return decoded is Map ? decoded.cast<String, dynamic>() : null;
  } catch (_) {
    return null;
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

  // Native responses can omit q. Never invent a confidence tier.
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
