// One-shot idempotent backfill populating `ryme_whoop_ref` from pre-existing
// `source == 'whoop_export'` rows in `day_result`.
//
// Runs off the UI isolate in bounded batches, fills gaps only (never overwrites
// fresher references), and records completion in `compute_freshness` keyed to
// `LocalDb.storeIdentity()` so a restore automatically triggers a fresh pass.

import 'dart:convert';
import 'dart:isolate';

import '../data/db.dart';
import '../data/series_codec.dart';
import '../import/whoop_import.dart';
import '../sync/reset_gate.dart';

const String kWhoopRefBackfillFreshnessKey = 'ryme_whoop_ref_backfill';
const int _kBackfillBatchSize = 16;
const int _kBackfillVersion = 1;

Future<int>? _inFlight;

/// Backfills `ryme_whoop_ref` from existing `source == 'whoop_export'`
/// `day_result` rows for the current store identity. Returns the number of
/// reference rows written. Safe to call repeatedly or concurrently.
Future<int> backfillWhoopRefFromImports() {
  final active = _inFlight;
  if (active != null) return active;
  final run = _runBackfill();
  _inFlight = run;
  return run.whenComplete(() {
    if (identical(_inFlight, run)) _inFlight = null;
  });
}

Future<int> _runBackfill() async {
  final gen = ResetGate.generation;
  if (ResetGate.active) return 0;
  final identity = await LocalDb.storeIdentity();
  final guard = (generation: gen, identity: identity);

  final marker = await LocalDb.computeFreshness(kWhoopRefBackfillFreshnessKey);
  if (_isCompletedFor(marker?['payload_json'], identity)) {
    return 0;
  }

  final imported = (await LocalDb.importedDates()).toList()..sort();
  if (imported.isEmpty) {
    if (await _guardValid(guard)) {
      await _writeCompletionMarker(identity);
    }
    return 0;
  }

  final existingRefs = {
    for (final r in await LocalDb.rymeWhoopRef()) r['date'] as String,
  };
  final missing = [
    for (final d in imported)
      if (!existingRefs.contains(d)) d,
  ];

  var written = 0;
  final nowMs = DateTime.now().millisecondsSinceEpoch;

  for (var i = 0; i < missing.length; i += _kBackfillBatchSize) {
    if (!await _guardValid(guard)) return written;
    final slice = missing.skip(i).take(_kBackfillBatchSize).toList();
    final rawBatch = await LocalDb.withReadExecutor((db) async {
      final rows = <Map<String, Object?>>[];
      for (final date in slice) {
        final row = await LocalDb.dayResult(date, executor: db);
        if (row == null) continue;
        final payloadJson = row['payload_json'];
        if (payloadJson == null) continue;
        rows.add({
          'date': date,
          'payload_json': payloadJson,
          'computed_at': row['computed_at'],
        });
      }
      return rows;
    });

    if (rawBatch.isEmpty) continue;
    final prepared = await Isolate.run(
      () => _extractWhoopRefBatch(rawBatch, nowMs),
    );
    if (prepared.isEmpty) continue;
    if (!await _guardValid(guard)) return written;

    await LocalDb.putRymeWhoopRef(prepared, guard: guard, fillOnly: true);
    written += prepared.length;
  }

  if (await _guardValid(guard)) {
    await _writeCompletionMarker(identity);
  }
  return written;
}

bool _isCompletedFor(Object? rawPayload, String identity) {
  if (rawPayload is! String || rawPayload.isEmpty) return false;
  try {
    final decoded = jsonDecode(rawPayload);
    if (decoded is! Map) return false;
    return decoded['identity'] == identity &&
        decoded['version'] == _kBackfillVersion &&
        decoded['complete'] == true;
  } catch (_) {
    return false;
  }
}

Future<bool> _guardValid(RymeWriteGuard guard) async {
  if (ResetGate.changedSince(guard.generation)) return false;
  return await LocalDb.storeIdentity() == guard.identity;
}

Future<void> _writeCompletionMarker(String identity) =>
    LocalDb.putComputeFreshness(
      kWhoopRefBackfillFreshnessKey,
      jsonEncode({
        'identity': identity,
        'version': _kBackfillVersion,
        'complete': true,
      }),
    );

/// Pure, isolate-safe batch decoder: skips non-`whoop_export` rows and
/// extracts importer-unit reference maps via [WhoopImporter].
List<Map<String, Object?>> _extractWhoopRefBatch(
  List<Map<String, Object?>> rawBatch,
  int fallbackNowMs,
) {
  final out = <Map<String, Object?>>[];
  for (final row in rawBatch) {
    final date = row['date'];
    if (date is! String || date.isEmpty) continue;
    final decoded = SeriesCodec.decodePayloadJson(row['payload_json']);
    final fields = WhoopImporter.extractReferenceFromPayload(decoded);
    if (fields == null || fields.isEmpty) continue;
    final channel = decoded?['import_channel'] == 'api' ? 'api' : 'zip';
    final computedAt = row['computed_at'];
    final updatedAt = computedAt is num && computedAt.isFinite
        ? computedAt.toInt()
        : fallbackNowMs;
    out.add({
      'date': date,
      'json': jsonEncode(fields),
      'channel': channel,
      'updated_at': updatedAt,
    });
  }
  return out;
}
