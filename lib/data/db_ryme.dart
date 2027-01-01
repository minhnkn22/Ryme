// Ryme additive storage tables and guarded operations (no schemaVersion bump).
part of 'db.dart';

Future<void> _ldbEnsureRymeTables(Database db) async {
  await db.execute(
    'CREATE TABLE IF NOT EXISTS ryme_stress_day ('
    'day TEXT PRIMARY KEY, start_sec INTEGER NOT NULL, end_sec INTEGER NOT NULL, '
    'slots TEXT NOT NULL, through_ts INTEGER NOT NULL, '
    'final INTEGER NOT NULL DEFAULT 0, algo INTEGER NOT NULL, '
    'cache_version INTEGER NOT NULL, input_stamp TEXT NOT NULL)',
  );
  await db.execute(
    'CREATE TABLE IF NOT EXISTS ryme_whoop_ref ('
    'date TEXT PRIMARY KEY, json TEXT NOT NULL, '
    'channel TEXT NOT NULL, updated_at INTEGER NOT NULL)',
  );
  await db.execute(
    'CREATE TABLE IF NOT EXISTS ryme_seed ('
    'day TEXT PRIMARY KEY, json TEXT NOT NULL)',
  );
}

Future<void> _ldbAssertRymeGuard(
  Transaction txn,
  RymeWriteGuard guard,
) async {
  if (ResetGate.changedSince(guard.generation)) {
    throw StateError('data reset in progress');
  }
  final identity = await LocalDb.storeIdentity(executor: txn);
  if (identity != guard.identity) {
    throw StateError('store identity changed');
  }
}

Future<Map<String, Object?>?> _ldbRymeStressDay(
  Database db,
  String day,
) async {
  final rows = await db.query(
    'ryme_stress_day',
    columns: const [
      'day',
      'start_sec',
      'end_sec',
      'slots',
      'through_ts',
      'final',
      'algo',
      'cache_version',
      'input_stamp',
    ],
    where: 'day = ?',
    whereArgs: [day],
    limit: 1,
  );
  return rows.isEmpty ? null : Map<String, Object?>.from(rows.first);
}

Future<void> _ldbPutRymeStressDay(
  Database db,
  Map<String, Object?> row,
  RymeWriteGuard guard,
) async {
  await db.transaction((txn) async {
    await _ldbAssertRymeGuard(txn, guard);
    await txn.insert(
      'ryme_stress_day',
      {
        'day': row['day'],
        'start_sec': row['start_sec'],
        'end_sec': row['end_sec'],
        'slots': row['slots'],
        'through_ts': row['through_ts'],
        'final': row['final'] ?? 0,
        'algo': row['algo'],
        'cache_version': row['cache_version'],
        'input_stamp': row['input_stamp'],
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  });
}

Future<Map<int, int>> _ldbRymeInputRevisions(
  Database db,
  int fromSec,
  int beforeSec,
) async {
  if (beforeSec <= fromSec || beforeSec <= 0) return const {};
  final lo = fromSec < 0 ? 0 : fromSec;
  final firstBucket = lo ~/ 900;
  final lastBucket = (beforeSec - 1) ~/ 900;
  final rows = await db.rawQuery(
    'SELECT bucket, rev FROM input_rev '
    'WHERE bucket >= ? AND bucket <= ? ORDER BY bucket ASC',
    [firstBucket, lastBucket],
  );
  return {
    for (final r in rows)
      (r['bucket'] as num).toInt(): (r['rev'] as num).toInt(),
  };
}

Future<List<Map<String, Object?>>> _ldbRymeSessionsOverlapping(
  Database db,
  int fromSec,
  int beforeSec,
) async {
  if (beforeSec <= fromSec) return const [];
  final rows = await db.rawQuery(
    'SELECT id, type, source, start_ts, end_ts, status, private '
    'FROM sessions '
    "WHERE status = 'done' AND end_ts IS NOT NULL AND end_ts > start_ts "
    'AND start_ts < ? AND end_ts > ? '
    'ORDER BY start_ts ASC, id ASC',
    [beforeSec, fromSec],
  );
  return [for (final r in rows) Map<String, Object?>.from(r)];
}

Future<List<Map<String, Object?>>> _ldbRymeWhoopRef(
  Database db, {
  String? from,
  String? before,
}) async {
  if (from != null && before != null && from.compareTo(before) >= 0) {
    return const [];
  }
  final clauses = <String>[];
  final args = <Object?>[];
  if (from != null) {
    clauses.add('date >= ?');
    args.add(from);
  }
  if (before != null) {
    clauses.add('date < ?');
    args.add(before);
  }
  final rows = await db.query(
    'ryme_whoop_ref',
    columns: const ['date', 'json', 'channel', 'updated_at'],
    where: clauses.isEmpty ? null : clauses.join(' AND '),
    whereArgs: args.isEmpty ? null : args,
    orderBy: 'date ASC',
  );
  return [for (final r in rows) Map<String, Object?>.from(r)];
}

String _ldbMergeWhoopRefJson(String? existingRaw, String incomingRaw) {
  if (existingRaw == null) return incomingRaw;
  final Object? decodedIncoming;
  final Object? decodedExisting;
  try {
    decodedIncoming = jsonDecode(incomingRaw);
    decodedExisting = jsonDecode(existingRaw);
  } catch (_) {
    return incomingRaw;
  }
  if (decodedIncoming is! Map || decodedExisting is! Map) {
    return incomingRaw;
  }
  final incoming = Map<String, dynamic>.from(decodedIncoming);
  final existing = Map<String, dynamic>.from(decodedExisting);

  const sleepGroupKeys = {
    'asleepMin',
    'inBedMin',
    'lightMin',
    'deepMin',
    'remMin',
    'awakeMin',
    'effPct',
  };
  const sleepWindowKeys = {'sleepOnset', 'sleepWake'};
  const sleepScoreKeys = {
    'performancePct',
    'consistencyPct',
    'needMin',
    'debtMin',
    'baselineNeedMin',
    'strainNeedMin',
    'debtNeedMin',
    'napCreditMin',
    'sleepNeeded',
  };

  final onset = existing['sleepOnset'];
  final wake = existing['sleepWake'];
  final inOnset = incoming['sleepOnset'];
  final inWake = incoming['sleepWake'];
  final sameWindow =
      (inOnset == null || inOnset == onset) &&
      (inWake == null || inWake == wake);
  final noNewSleep = !sleepGroupKeys.any((k) => incoming[k] != null);
  final exactWindow =
      onset != null && wake != null && inOnset == onset && inWake == wake;

  final merged = <String, dynamic>{
    for (final e in incoming.entries)
      if (e.value != null) e.key: e.value,
  };
  for (final e in existing.entries) {
    if (e.value == null || merged.containsKey(e.key)) continue;
    if (sleepGroupKeys.contains(e.key) || sleepWindowKeys.contains(e.key)) {
      if (sameWindow && noNewSleep) merged[e.key] = e.value;
    } else if (sleepScoreKeys.contains(e.key)) {
      if (exactWindow || (sameWindow && noNewSleep)) merged[e.key] = e.value;
    } else {
      merged[e.key] = e.value;
    }
  }
  return jsonEncode(merged);
}

Future<void> _ldbPutRymeWhoopRef(
  Database db,
  List<Map<String, Object?>> rows,
  RymeWriteGuard guard, {
  bool fillOnly = false,
}) async {
  await db.transaction((txn) async {
    await _ldbAssertRymeGuard(txn, guard);
    for (final row in rows) {
      final date = row['date'] as String;
      final incomingJson = row['json'] as String;
      final channel = row['channel'] as String;
      final updatedAt =
          (row['updated_at'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch;
      if (fillOnly) {
        await txn.insert(
          'ryme_whoop_ref',
          {
            'date': date,
            'json': incomingJson,
            'channel': channel,
            'updated_at': updatedAt,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        continue;
      }
      final existing = await txn.query(
        'ryme_whoop_ref',
        columns: const ['json'],
        where: 'date = ?',
        whereArgs: [date],
        limit: 1,
      );
      final mergedJson = existing.isEmpty
          ? incomingJson
          : _ldbMergeWhoopRefJson(
              existing.first['json'] as String?,
              incomingJson,
            );
      await txn.insert(
        'ryme_whoop_ref',
        {
          'date': date,
          'json': mergedJson,
          'channel': channel,
          'updated_at': updatedAt,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  });
}

Future<Map<String, String>> _ldbRymeSeeds(
  Database db,
  String from,
  String before,
) async {
  if (from.compareTo(before) >= 0) return const {};
  final rows = await db.query(
    'ryme_seed',
    columns: const ['day', 'json'],
    where: 'day >= ? AND day < ?',
    whereArgs: [from, before],
    orderBy: 'day ASC',
  );
  return {for (final r in rows) r['day'] as String: r['json'] as String};
}

bool _ldbRymeSeedsCompatible(String existingRaw, String incomingRaw) {
  final Object? decodedExisting;
  final Object? decodedIncoming;
  try {
    decodedExisting = jsonDecode(existingRaw);
    decodedIncoming = jsonDecode(incomingRaw);
  } catch (_) {
    return false;
  }
  if (decodedExisting is! Map || decodedIncoming is! Map) {
    return false;
  }
  const compatKeys = [
    'algo_version',
    'engine',
    'engine_version',
    'model_version',
    'model',
    'seed_version',
    'schema_version',
    'device_family',
    'family',
    'coverage_devices',
    'contributors',
    'store_identity',
    'identity',
  ];
  for (final k in compatKeys) {
    if (jsonEncode(decodedExisting[k]) != jsonEncode(decodedIncoming[k])) {
      return false;
    }
  }
  return true;
}

Future<String> _ldbPublishRymeSeed(
  Database db,
  String day,
  String json,
  RymeWriteGuard guard,
) async {
  return db.transaction((txn) async {
    await _ldbAssertRymeGuard(txn, guard);
    final existing = await txn.query(
      'ryme_seed',
      columns: const ['json'],
      where: 'day = ?',
      whereArgs: [day],
      limit: 1,
    );
    if (existing.isEmpty) {
      await txn.insert(
        'ryme_seed',
        {'day': day, 'json': json},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    } else {
      final stored = existing.first['json'] as String;
      if (!_ldbRymeSeedsCompatible(stored, json)) {
        await txn.insert(
          'ryme_seed',
          {'day': day, 'json': json},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    }
    final committed = await txn.query(
      'ryme_seed',
      columns: const ['json'],
      where: 'day = ?',
      whereArgs: [day],
      limit: 1,
    );
    return committed.single['json'] as String;
  });
}

Future<void> _ldbInvalidateRymeCachesOnRestore(DatabaseExecutor db) async {
  await db.delete('ryme_stress_day');
  await db.delete('ryme_seed');
}
