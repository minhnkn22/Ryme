import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart' show kAlgoVersion;
import 'package:openstrap_edge/compute/stress_windows.dart' show stressBlock;
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/series_codec.dart';
import 'package:openstrap_edge/rhythm/live_stress.dart' show BeatWindow;
import 'package:openstrap_edge/rhythm/rr_history.dart';
import 'package:openstrap_edge/rhythm/stress_cache.dart';
import 'package:openstrap_edge/rhythm/stress_copy.dart';
import 'package:openstrap_edge/rhythm/stress_day.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _TestPaths extends PathProviderPlatform {
  _TestPaths(this.root);
  final String root;
  @override
  Future<String?> getTemporaryPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

/// Generates a clean 290-beat RR sequence (~289s span) that reliably passes
/// `stressBlock`. Vary [amplitudeMs] / [baseMs] to produce distinct stress
/// scores (smaller spread => higher Baevsky SI => higher stress score).
List<double> _syntheticRr({
  double baseMs = 820.0,
  double amplitudeMs = 45.0,
  int count = 290,
}) => List<double>.generate(
  count,
  (i) => baseMs + amplitudeMs * math.sin(i * 0.25) + 6.0 * math.cos(i * 0.71),
);

/// Inserts one clean 5-minute slot of `decoded_rr` rows at `[slotStart, slotStart + 289]`
/// and returns the expected integer tenths score computed directly by `stressBlock`.
Future<int> _insertCleanSlotRr(
  Database db, {
  required int slotStart,
  String deviceId = '',
  double baseMs = 820.0,
  double amplitudeMs = 45.0,
}) async {
  final rr = _syntheticRr(baseMs: baseMs, amplitudeMs: amplitudeMs);
  final times = List<double>.generate(
    rr.length,
    (i) => (slotStart + i) * 1000.0,
  );
  final expectedScore = stressBlock(rr, times);
  expect(expectedScore, isNotNull, reason: 'fixture beats must score cleanly');

  final batch = db.batch();
  for (var i = 0; i < rr.length; i++) {
    final sec = slotStart + i;
    batch.insert(
      'decoded_rr',
      {
        'device_id': deviceId,
        'ts_ms': sec * 1000,
        'beat_index': 0,
        'rec_ts': sec,
        'rr_ts_ms': sec * 1000,
        'rr_ms': rr[i],
        'beat_ts_ms': times[i].toInt(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
  await batch.commit(noResult: true);
  return (expectedScore! * 10).round().clamp(0, 30);
}

/// Inserts a primary-band `decoded_onehz` row at [recTs] so
/// `LocalDb.lastDecodedRecTs()` advances to at least [recTs].
Future<void> _setBandEdge(Database db, int recTs, {int counter = 1}) async {
  await db.insert(
    'decoded_onehz',
    {
      'device_id': '',
      'ts_ms': recTs * 1000,
      'rec_ts': recTs,
      'counter': counter,
      'hr': 62,
    },
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

Future<void> _insertDayResultActivityCurve(
  Database db, {
  required String day,
  required List<Map<String, Object?>> activityCurve,
  int algoVersion = kAlgoVersion,
  int computedAt = 1770000000,
  int finalized = 0,
}) async {
  final payload = SeriesCodec.encodePayload(<String, dynamic>{
    'activity_curve': activityCurve,
  });
  await db.insert(
    'day_result',
    {
      'day_id': day,
      'algo_version': algoVersion,
      'payload_json': jsonEncode(payload),
      'window_json': '{}',
      'computed_at': computedAt,
      'finalized': finalized,
    },
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

Future<void> _insertSession(
  Database db, {
  required String id,
  required int start,
  required int end,
  String type = 'running',
  String status = 'done',
  String source = 'manual',
  int private = 0,
}) async {
  await db.insert(
    'sessions',
    {
      'id': id,
      'start_ts': start,
      'end_ts': end,
      'type': type,
      'status': status,
      'source': source,
      'private': private,
      'created_at': start,
    },
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late String dbName;
  late Directory tmpDir;
  late PathProviderPlatform prevPaths;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    prevPaths = PathProviderPlatform.instance;
  });

  setUp(() async {
    ResetGate.resetForTest();
    resetStressCacheForTest();
    tmpDir = Directory.systemTemp.createTempSync('rhythm_stress_day_test_');
    PathProviderPlatform.instance = _TestPaths(tmpDir.path);
    await LocalDb.close();
    dbName = p.join(tmpDir.path, 'rhythm_stress_day_test.db');
    LocalDb.dbName = dbName;
  });

  tearDown(() async {
    ResetGate.resetForTest();
    resetStressCacheForTest();
    await LocalDb.close();
    PathProviderPlatform.instance = prevPaths;
    try {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('pure slot math, DST lengths, and masking', () {
    test('slot counts cover 24h (288), 23h (276), 25h (300), and 30m DST (282/294)', () {
      const base = 1773000000;
      expect(stressSlotCount(base, base + 86400), 288); // 24h
      expect(stressSlotCount(base, base + 82800), 276); // 23h spring-forward
      expect(stressSlotCount(base, base + 90000), 300); // 25h fall-back
      expect(stressSlotCount(base, base + 84600), 282); // 23.5h Lord Howe spring
      expect(stressSlotCount(base, base + 88200), 294); // 24.5h Lord Howe fall
      expect(stressSlotCount(base, base), 0);
      expect(stressSlotCount(base, base - 300), 0);
    });

    test('local calendar DST transitions produce exact slot counts in active TZ', () {
      // Normal day in every zone
      const normalDay = '2026-06-15';
      final nStart = localDayStartSec(normalDay)!;
      final nEnd = localDayEndSec(normalDay)!;
      expect(stressSlotCount(nStart, nEnd), (nEnd - nStart) ~/ 300);
      expect(stressSlotCount(nStart, nEnd), 288);

      // America/New_York transitions: 2026-03-08 (23h = 276) & 2026-11-01 (25h = 300)
      final nySpringLen = localDayLengthSec('2026-03-08')!;
      final nyFallLen = localDayLengthSec('2026-11-01')!;
      expect(
        stressSlotCount(
          localDayStartSec('2026-03-08')!,
          localDayEndSec('2026-03-08')!,
        ),
        nySpringLen ~/ 300,
      );
      expect(
        stressSlotCount(
          localDayStartSec('2026-11-01')!,
          localDayEndSec('2026-11-01')!,
        ),
        nyFallLen ~/ 300,
      );
      if (nySpringLen == 82800) {
        expect(
          stressSlotCount(
            localDayStartSec('2026-03-08')!,
            localDayEndSec('2026-03-08')!,
          ),
          276,
        );
      }
      if (nyFallLen == 90000) {
        expect(
          stressSlotCount(
            localDayStartSec('2026-11-01')!,
            localDayEndSec('2026-11-01')!,
          ),
          300,
        );
      }

      // Australia/Lord_Howe transitions: 2026-10-04 (23.5h = 282) & 2026-04-05 (24.5h = 294)
      final lhSpringLen = localDayLengthSec('2026-10-04')!;
      final lhFallLen = localDayLengthSec('2026-04-05')!;
      expect(
        stressSlotCount(
          localDayStartSec('2026-10-04')!,
          localDayEndSec('2026-10-04')!,
        ),
        lhSpringLen ~/ 300,
      );
      expect(
        stressSlotCount(
          localDayStartSec('2026-04-05')!,
          localDayEndSec('2026-04-05')!,
        ),
        lhFallLen ~/ 300,
      );
      if (lhSpringLen == 84600) {
        expect(
          stressSlotCount(
            localDayStartSec('2026-10-04')!,
            localDayEndSec('2026-10-04')!,
          ),
          282,
        );
      }
      if (lhFallLen == 88200) {
        expect(
          stressSlotCount(
            localDayStartSec('2026-04-05')!,
            localDayEndSec('2026-04-05')!,
          ),
          294,
        );
      }
    });

    test('completedThroughTs never rounds a partial slot upward', () {
      const start = 1773000000;
      const end = start + 86400;
      expect(completedThroughTs(start: start, end: end, edgeSec: null), start);
      expect(
        completedThroughTs(start: start, end: end, edgeSec: start + 299),
        start,
      );
      expect(
        completedThroughTs(start: start, end: end, edgeSec: start + 300),
        start + 300,
      );
      expect(
        completedThroughTs(start: start, end: end, edgeSec: start + 599),
        start + 300,
      );
      expect(
        completedThroughTs(start: start, end: end, edgeSec: end - 1),
        end - 300,
      );
      expect(completedThroughTs(start: start, end: end, edgeSec: end), end);
      expect(
        completedThroughTs(start: start, end: end, edgeSec: end + 500),
        end,
      );
    });

    test(
      'workout masks handle prior-midnight crossings, exact boundaries, private sessions, motion 0.599/0.600, and missing buckets',
      () {
        const start = 1773000000;
        const slots = 12; // 1 hour window for clean assertions
        const end = start + slots * 300;
        // 10 completed slots (slots 0..9), 2 future slots (10..11)
        const throughTs = start + 10 * 300;

        final rawScores = <int?>[
          5, // 0: overlapped by prior-midnight session -> workout (-1)
          9, // 1: exact boundary test (prior ends at start+300, next starts at start+600) -> Low (9)
          10, // 2: Medium (10), motion = 0.599 -> stays Medium (10)
          19, // 3: Medium (19), motion = 0.600 -> motion masked (-2)
          20, // 4: High (20), missing motion bucket -> stays High (20)
          25, // 5: overlapped by private done workout AND motion 0.8 -> workout (-1) wins
          null, // 6: no reading
          15, // 7: overlapped by non-done 'live' session -> stays Medium (15)
          12, // 8: misaligned motion bucket -> stays Medium (12)
          22, // 9: High (22)
          28, // 10: future slot -> must stay null and excluded from all sums
          8, // 11: future slot -> must stay null
        ];

        final curve = <Map<String, Object?>>[
          {'t': start + 2 * 300, 'v': 0.599},
          {'t': start + 3 * 300, 'v': 0.600},
          {'t': start + 5 * 300, 'v': 0.85},
          // Misaligned timestamp (+150s) must be ignored (unknown)
          {'t': start + 8 * 300 + 150, 'v': 0.95},
          // Non-finite / negative values ignored
          {'t': start + 9 * 300, 'v': -0.2},
        ];
        final extractedMotion = motionFlagsFromActivityCurve(
          curve,
          start: start,
          end: end,
        );
        expect(extractedMotion[2], isFalse);
        expect(extractedMotion[3], isTrue);
        expect(extractedMotion[4], isNull);
        expect(extractedMotion[5], isTrue);
        expect(extractedMotion.containsKey(8), isFalse);
        expect(extractedMotion.containsKey(9), isFalse);

        final motionFlags = List<bool?>.generate(
          slots,
          (i) => extractedMotion[i],
        );

        final sessions = <Map<String, Object?>>[
          // Crosses midnight from prior day, ends exactly at slot 1 start -> masks slot 0 ONLY
          {
            'id': 'prior_midnight',
            'type': 'running',
            'source': 'manual',
            'start_ts': start - 1800,
            'end_ts': start + 300,
            'status': 'done',
            'private': 0,
          },
          // Starts at exact end of slot 1 and ends at slot 1 end? No, starts at slot 5 start + 120, ends at slot 5 start + 180 (private)
          {
            'id': 'private_run',
            'type': 'therapy',
            'source': 'manual',
            'start_ts': start + 5 * 300 + 120,
            'end_ts': start + 5 * 300 + 180,
            'status': 'done',
            'private': 1,
          },
          // Live session (not done) overlapping slot 7 -> must NOT mask
          {
            'id': 'still_live',
            'type': 'cycling',
            'source': 'live',
            'start_ts': start + 7 * 300,
            'end_ts': start + 8 * 300,
            'status': 'live',
            'private': 0,
          },
        ];

        final day = buildStressDay(
          day: '2026-06-15',
          start: start,
          end: end,
          throughTs: throughTs,
          rawScores: rawScores,
          motionFlags: motionFlags,
          isFinal: false,
          sessions: sessions,
        );

        expect(day.motionMasked, isTrue);
        expect(day.slots[0], kStressSlotWorkout);
        expect(day.slots[1], 9);
        expect(day.slots[2], 10);
        expect(day.slots[3], kStressSlotMotion);
        expect(day.slots[4], 20);
        expect(day.slots[5], kStressSlotWorkout);
        expect(day.slots[6], isNull);
        expect(day.slots[7], 15);
        expect(day.slots[8], 12);
        expect(day.slots[9], 22);
        // Future slots must remain blank
        expect(day.slots[10], isNull);
        expect(day.slots[11], isNull);

        // Band sums:
        // Low: slot 1 (5m)
        // Medium: slots 2, 7, 8 (15m)
        // High: slots 4, 9 (10m)
        // Excluded: slots 0, 3, 5 (15m)
        // No reading: slot 6 (5m)
        expect(day.lowMin, 5);
        expect(day.mediumMin, 15);
        expect(day.highMin, 10);
        expect(day.excludedMin, 15);
        expect(day.noReadingMin, 5);
        expect(
          day.lowMin +
              day.mediumMin +
              day.highMin +
              day.excludedMin +
              day.noReadingMin,
          10 * 5,
        );
        // Masked slots are excluded from points too
        expect(day.points.map((p) => p.at), [
          start + 1 * 300,
          start + 2 * 300,
          start + 4 * 300,
          start + 7 * 300,
          start + 8 * 300,
          start + 9 * 300,
        ]);
        expect(day.excludedSpans, [
          (start: start, end: start + 300),
          (start: start + 3 * 300, end: start + 4 * 300),
          (start: start + 5 * 300, end: start + 6 * 300),
        ]);
      },
    );

    test('contiguous masked slots merge into one excluded span and absent motion sets motionMasked false', () {
      const start = 1773000000;
      const end = start + 6 * 300;
      final day = buildStressDay(
        day: '2026-06-15',
        start: start,
        end: end,
        throughTs: end,
        rawScores: [12, 14, 16, 18, 20, 22],
        motionFlags: List<bool?>.filled(6, null),
        isFinal: true,
        sessions: [
          {
            'id': 'w1',
            'start_ts': start + 300,
            'end_ts': start + 4 * 300,
            'status': 'done',
          },
        ],
      );
      expect(day.motionMasked, isFalse);
      expect(day.excludedMin, 15);
      expect(day.excludedSpans, [(start: start + 300, end: start + 4 * 300)]);
    });

    test('slotsForRows indexes by original bucket before monotonic timestamp repair', () {
      const dayStart = 1773000000;
      final rr = _syntheticRr();
      // Place all beats inside slot 0 [dayStart, dayStart + 300), with the
      // last few beats sharing timestamp dayStart + 299s so monotonic repair
      // pushes `times.last` across dayStart + 300s into slot 1's second range.
      final rows = <Map<String, dynamic>>[];
      for (var i = 0; i < rr.length; i++) {
        final tsSec = i < rr.length - 5 ? dayStart + i : dayStart + 299;
        rows.add({
          'device_id': '',
          'beat_ts_ms': tsSec * 1000,
          'rr_ts_ms': tsSec * 1000,
          'rr_ms': rr[i],
        });
      }
      final res = slotsForRows(
        rows,
        dayStart: dayStart,
        windowStart: dayStart,
        windowEnd: dayStart + 3600,
      );
      expect(res.seenSlots, {0});
      expect(res.scores.keys, [0]);
      expect(res.scores[0], inInclusiveRange(0, 30));
    });
  });

  group('sleepStressOf cross-day & DST clipping and 70% coverage gate', () {
    test('clips across midnight, excludes masked slots, and never averages daily percentages', () {
      // Day 1: 23:00–24:00 (last 12 slots of day 1) all High (25)
      // Day 2: 00:00–07:00 (first 84 slots of day 2) all Low (5)
      // Daily percentages would be 100% High on day 1 and 0% High on day 2
      // (naive average = 50%). Actual share of observed sleep = 12 / 96 = 12.5%!
      const day1Start = 1773000000;
      const day1End = day1Start + 288 * 300;
      const day2Start = day1End;
      const day2End = day2Start + 288 * 300;

      final d1Raw = List<int?>.filled(288, null);
      for (var i = 276; i < 288; i++) {
        d1Raw[i] = 25; // High
      }
      final d2Raw = List<int?>.filled(288, null);
      for (var i = 0; i < 84; i++) {
        d2Raw[i] = 5; // Low
      }

      final d1 = buildStressDay(
        day: '2026-06-14',
        start: day1Start,
        end: day1End,
        throughTs: day1End,
        rawScores: d1Raw,
        motionFlags: List<bool?>.filled(288, false),
        isFinal: true,
      );
      final d2 = buildStressDay(
        day: '2026-06-15',
        start: day2Start,
        end: day2End,
        throughTs: day2End,
        rawScores: d2Raw,
        motionFlags: List<bool?>.filled(288, false),
        isFinal: true,
      );

      final onset = day1Start + 276 * 300; // 23:00
      final wake = day2Start + 84 * 300; // 07:00 (8h = 28800s)
      final sleep = sleepStressOf([d1, d2], onset, wake);
      expect(sleep, isNotNull);
      expect(sleep!.start, onset);
      expect(sleep.end, wake);
      expect(sleep.highSec, 12 * 300);
      expect(sleep.lowSec, 84 * 300);
      expect(sleep.mediumSec, 0);
      expect(sleep.coverage, closeTo(1.0, 1e-9));
      expect(sleep.highPct, closeTo(12.5, 1e-9));
      expect(sleep.points.length, 96);

      final shares = sleepStressBandShares(sleep);
      expect(shares.lowPct, closeTo(87.5, 1e-9));
      expect(shares.mediumPct, 0.0);
      expect(shares.highPct, closeTo(12.5, 1e-9));
    });

    test('abstains on invalid bounds or below 70% coverage and passes at exact 70%', () {
      const start = 1773000000;
      const end = start + 10 * 300; // 10 slots = 3000s

      // 6 of 10 observed (60%) + 1 masked workout slot (must not count as observed!)
      final lowCovDay = buildStressDay(
        day: '2026-06-15',
        start: start,
        end: end,
        throughTs: end,
        rawScores: [5, 5, 5, 15, 15, 25, 25, null, null, null],
        motionFlags: List<bool?>.filled(10, false),
        isFinal: true,
        sessions: [
          {'id': 'w', 'start_ts': start + 6 * 300, 'end_ts': start + 7 * 300, 'status': 'done'},
        ],
      );
      expect(sleepStressOf([lowCovDay], start, end), isNull);
      expect(sleepStressOf([lowCovDay], end, start), isNull);
      expect(sleepStressOf([lowCovDay], start, start), isNull);
      expect(sleepStressOf(const [], start, end), isNull);

      // 7 of 10 observed = exact 70.0% -> passes
      final exact70Day = buildStressDay(
        day: '2026-06-15',
        start: start,
        end: end,
        throughTs: end,
        rawScores: [5, 5, 5, 15, 15, 25, 25, null, null, null],
        motionFlags: List<bool?>.filled(10, false),
        isFinal: true,
      );
      final res = sleepStressOf([exact70Day], start, end);
      expect(res, isNotNull);
      expect(res!.coverage, closeTo(0.70, 1e-9));
      expect(res.lowSec, 900);
      expect(res.mediumSec, 600);
      expect(res.highSec, 600);
      expect(res.highPct, closeTo(600 * 100 / 2100, 1e-9));

      // 69.9% (drop 3 seconds from partial boundary slot) -> abstains
      expect(sleepStressOf([exact70Day], start, end + 5), isNull);
    });

    test('clips accurately across real local DST night bounds', () {
      // Uses active TZ calendar bounds for 2026-03-07..08 (NY spring-forward),
      // 2026-10-31..11-01 (NY fall-back), and 2026-04-04..05 (Lord Howe fall-back).
      for (final (d1Label, d2Label) in const [
        ('2026-03-07', '2026-03-08'),
        ('2026-10-31', '2026-11-01'),
        ('2026-04-04', '2026-04-05'),
        ('2026-10-03', '2026-10-04'),
      ]) {
        final s1 = localDayStartSec(d1Label)!;
        final e1 = localDayEndSec(d1Label)!;
        final s2 = localDayStartSec(d2Label)!;
        final e2 = localDayEndSec(d2Label)!;
        expect(e1, s2);

        final c1 = stressSlotCount(s1, e1);
        final c2 = stressSlotCount(s2, e2);
        final d1 = buildStressDay(
          day: d1Label,
          start: s1,
          end: e1,
          throughTs: e1,
          rawScores: List<int?>.filled(c1, 8),
          motionFlags: List<bool?>.filled(c1, false),
          isFinal: true,
        );
        final d2 = buildStressDay(
          day: d2Label,
          start: s2,
          end: e2,
          throughTs: e2,
          rawScores: List<int?>.filled(c2, 14),
          motionFlags: List<bool?>.filled(c2, false),
          isFinal: true,
        );

        // 23:00 on d1 to 07:00 on d2 in real local wall clock
        final onset = DateTime(
          int.parse(d1Label.substring(0, 4)),
          int.parse(d1Label.substring(5, 7)),
          int.parse(d1Label.substring(8, 10)),
          23,
        ).millisecondsSinceEpoch ~/ 1000;
        final wake = DateTime(
          int.parse(d2Label.substring(0, 4)),
          int.parse(d2Label.substring(5, 7)),
          int.parse(d2Label.substring(8, 10)),
          7,
        ).millisecondsSinceEpoch ~/ 1000;

        final sleep = sleepStressOf([d1, d2], onset, wake);
        expect(sleep, isNotNull, reason: '$d1Label->$d2Label');
        expect(sleep!.lowSec + sleep.mediumSec + sleep.highSec, wake - onset);
        expect(sleep.coverage, closeTo(1.0, 1e-9));
      }
    });
  });

  group('SQLite incremental stress cache, refill, prune, and concurrency', () {
    test('populates day, sets final only after edge >= end, and survives beat prune', () async {
      final db = await LocalDb.instance;
      const day = '2026-06-15';
      final start = localDayStartSec(day)!;
      final end = localDayEndSec(day)!;

      final expected0 = await _insertCleanSlotRr(
        db,
        slotStart: start,
        amplitudeMs: 55.0,
      );
      final expected1 = await _insertCleanSlotRr(
        db,
        slotStart: start + 300,
        amplitudeMs: 18.0,
      );
      // Edge inside slot 1 (start + 450): only slot 0 is complete!
      await _setBandEdge(db, start + 450, counter: 1);

      final revBefore = stressCacheRevision.value;
      await catchUpStressCache();
      expect(stressCacheRevision.value, revBefore + 1);

      var cached = await readStressDay(day);
      expect(cached, isNotNull);
      expect(cached!.isFinal, isFalse);
      expect(cached.throughTs, start + 300);
      expect(cached.slots.length, 288);
      expect(cached.slots[0], expected0);
      expect(cached.slots[1], isNull); // partial slot left blank

      // Advance edge past slot 1 (still before day end) -> still not final
      await _setBandEdge(db, end - 1, counter: 2);
      await catchUpStressCache();
      cached = await readStressDay(day);
      expect(cached!.isFinal, isFalse);
      expect(cached.throughTs, end - 300);
      expect(cached.slots[0], expected0);
      expect(cached.slots[1], expected1);

      // Advance edge to exact day end -> marks final
      await _setBandEdge(db, end, counter: 3);
      await catchUpStressCache();
      cached = await readStressDay(day);
      expect(cached!.isFinal, isTrue);
      expect(cached.throughTs, end);

      // Simulate prune: delete raw beats and advance prune cursor -> stored
      // slots MUST survive a refresh!
      await db.delete('decoded_rr', where: 'rec_ts < ?', whereArgs: [end]);
      await LocalDb.setCursor(LocalDb.kDecodedPrunedBeforeCursor, '$end');

      final afterPrune = await readStressDay(day, refresh: true);
      expect(afterPrune, isNotNull);
      expect(afterPrune!.isFinal, isTrue);
      expect(afterPrune.slots[0], expected0);
      expect(afterPrune.slots[1], expected1);

      // Also verify survival when beats are deleted WITHOUT advancing cursor
      await LocalDb.setCursor(LocalDb.kDecodedPrunedBeforeCursor, '0');
      final afterNoCursorPrune = await readStressDay(day, refresh: true);
      expect(afterNoCursorPrune!.slots[0], expected0);
      expect(afterNoCursorPrune.slots[1], expected1);

      // Refill with NEW beats in slot 0 replaces stored score!
      final replaced0 = await _insertCleanSlotRr(
        db,
        slotStart: start,
        amplitudeMs: 12.0,
      );
      expect(replaced0, isNot(expected0));
      final afterRefill = await readStressDay(day, refresh: true);
      expect(afterRefill!.slots[0], replaced0);
      expect(afterRefill.slots[1], expected1);
    });

    test('two devices in one slot abstain and clear a previously stored retained score', () async {
      final db = await LocalDb.instance;
      const day = '2026-06-15';
      final start = localDayStartSec(day)!;
      final end = localDayEndSec(day)!;

      final expected0 = await _insertCleanSlotRr(
        db,
        slotStart: start,
        deviceId: '',
      );
      await _setBandEdge(db, end, counter: 1);

      final first = await readStressDay(day, refresh: true);
      expect(first!.slots[0], expected0);

      // Insert a second device's beat into slot 0 -> now unscorable -> cleared!
      await db.insert('decoded_rr', {
        'device_id': 'second_band',
        'ts_ms': (start + 10) * 1000,
        'beat_index': 0,
        'rec_ts': start + 10,
        'rr_ts_ms': (start + 10) * 1000,
        'rr_ms': 800.0,
        'beat_ts_ms': (start + 10) * 1000,
      });

      final second = await readStressDay(day, refresh: true);
      expect(second!.slots[0], isNull);
    });

    test('unchanged refresh performs zero RR chunk queries and late same-hour correction rescores only that hour', () async {
      final db = await LocalDb.instance;
      const day = '2026-06-15';
      final start = localDayStartSec(day)!;
      final end = localDayEndSec(day)!;

      await _insertCleanSlotRr(db, slotStart: start + 2 * 3600, amplitudeMs: 50);
      await _insertCleanSlotRr(db, slotStart: start + 6 * 3600, amplitudeMs: 40);
      await _setBandEdge(db, end, counter: 1);

      var chunkCalls = 0;
      final calledChunkStarts = <int>[];
      debugStressChunkScorer = ({
        required int dayStart,
        required int chunkStart,
        required int chunkEnd,
      }) {
        chunkCalls++;
        calledChunkStarts.add(chunkStart);
        return scoreStressChunk(
          dayStart: dayStart,
          chunkStart: chunkStart,
          chunkEnd: chunkEnd,
        );
      };

      await catchUpStressCache();
      // Only the 2 hours with beats (+ adjacent hour whose ±3s pad shares hour
      // 2/6's starting 15-min bucket, plus the final hour containing band edge
      // `end`) need scoring; empty hours with zero input_rev are skipped.
      expect(chunkCalls, lessThan(24));

      // Unchanged refresh: ZERO chunk queries, ZERO revision bump!
      chunkCalls = 0;
      calledChunkStarts.clear();
      final revBefore = stressCacheRevision.value;
      await readStressDay(day, refresh: true);
      await catchUpStressCache();
      expect(chunkCalls, 0);
      expect(stressCacheRevision.value, revBefore);

      // Late mid-hour correction in hour 2 (slot 2*12 + 6, outside adjacent
      // hours' ±3s padded 15-min buckets) rescores ONLY hour 2!
      final newScore = await _insertCleanSlotRr(
        db,
        slotStart: start + 2 * 3600 + 1800,
        amplitudeMs: 14,
      );
      await readStressDay(day, refresh: true);
      expect(chunkCalls, 1);
      expect(calledChunkStarts, [start + 2 * 3600]);
      final updated = await readStressDay(day);
      expect(updated!.slots[2 * 12 + 6], newScore);

      // Late boundary-adjacent correction at start of hour 2 (+3s into hour 2,
      // inside hour 1's padded ±3s range) detects and revisits both hours.
      chunkCalls = 0;
      calledChunkStarts.clear();
      final boundaryScore = await _insertCleanSlotRr(
        db,
        slotStart: start + 2 * 3600,
        amplitudeMs: 16,
      );
      await readStressDay(day, refresh: true);
      expect(calledChunkStarts, contains(start + 2 * 3600));
      expect(calledChunkStarts, contains(start + 1 * 3600));
      final updatedBoundary = await readStressDay(day);
      expect(updatedBoundary!.slots[2 * 12], boundaryScore);
    });

    test('motion refreshes independently of beat revisions with zero RR chunk queries', () async {
      final db = await LocalDb.instance;
      const day = '2026-06-15';
      final start = localDayStartSec(day)!;
      final end = localDayEndSec(day)!;

      final score0 = await _insertCleanSlotRr(db, slotStart: start);
      final score1 = await _insertCleanSlotRr(db, slotStart: start + 300);
      await _setBandEdge(db, end, counter: 1);

      await catchUpStressCache();
      final beforeBundle = await readStressDay(day);
      expect(beforeBundle!.motionMasked, isFalse);
      expect(beforeBundle.slots[0], score0);
      expect(beforeBundle.slots[1], score1);

      var chunkCalls = 0;
      debugStressChunkScorer = ({
        required int dayStart,
        required int chunkStart,
        required int chunkEnd,
      }) {
        chunkCalls++;
        return scoreStressChunk(
          dayStart: dayStart,
          chunkStart: chunkStart,
          chunkEnd: chunkEnd,
        );
      };

      // Later derive writes day_result with activity_curve (0.599 vs 0.600)
      await _insertDayResultActivityCurve(
        db,
        day: day,
        activityCurve: [
          {'t': start, 'v': 0.599},
          {'t': start + 300, 'v': 0.600},
        ],
        computedAt: 1773090000,
      );

      final afterBundle = await readStressDay(day, refresh: true);
      expect(chunkCalls, 0); // Zero RR queries!
      expect(afterBundle!.motionMasked, isTrue);
      expect(afterBundle.slots[0], score0);
      expect(afterBundle.slots[1], kStressSlotMotion);
      expect(afterBundle.excludedMin, 5);

      await _insertDayResultActivityCurve(
        db,
        day: day,
        activityCurve: [],
        computedAt: 1773090001,
      );
      final retracted = await readStressDay(day, refresh: true);
      expect(retracted!.motionMasked, isFalse);
      expect(retracted.slots[1], score1);
      expect(chunkCalls, 0);
    });

    test('session edits and deletions after raw prune re-mask stored scores cleanly', () async {
      final db = await LocalDb.instance;
      const day = '2026-06-15';
      final start = localDayStartSec(day)!;
      final end = localDayEndSec(day)!;

      final score2 = await _insertCleanSlotRr(db, slotStart: start + 2 * 300);
      final score5 = await _insertCleanSlotRr(db, slotStart: start + 5 * 300);
      await _setBandEdge(db, end, counter: 1);
      await catchUpStressCache();

      // Prune all raw beats
      await db.delete('decoded_rr', where: 'rec_ts < ?', whereArgs: [end]);
      await LocalDb.setCursor(LocalDb.kDecodedPrunedBeforeCursor, '$end');

      // Add a done workout overlapping slot 2
      await _insertSession(
        db,
        id: 'edit_me',
        start: start + 2 * 300,
        end: start + 3 * 300,
      );
      var view = await readStressDay(day);
      expect(view!.slots[2], kStressSlotWorkout);
      expect(view.slots[5], score5);
      expect(view.excludedMin, 5);

      // Edit workout to move it to slot 5 -> slot 2 restores raw score!
      await db.update(
        'sessions',
        {'start_ts': start + 5 * 300, 'end_ts': start + 6 * 300},
        where: 'id = ?',
        whereArgs: ['edit_me'],
      );
      view = await readStressDay(day);
      expect(view!.slots[2], score2);
      expect(view.slots[5], kStressSlotWorkout);

      // Delete workout -> both restore raw scores!
      await db.delete('sessions', where: 'id = ?', whereArgs: ['edit_me']);
      view = await readStressDay(day);
      expect(view!.slots[2], score2);
      expect(view.slots[5], score5);
      expect(view.excludedMin, 0);
    });

    test('catchUpStressCache called twice concurrently runs once and a thrown read leaves no sticky state', () async {
      final db = await LocalDb.instance;
      const day = '2026-06-15';
      final start = localDayStartSec(day)!;
      final end = localDayEndSec(day)!;
      await _insertCleanSlotRr(db, slotStart: start);
      await _setBandEdge(db, start + 300, counter: 1);

      final gate = Completer<void>();
      var scoreCalls = 0;
      debugStressChunkScorer = ({
        required int dayStart,
        required int chunkStart,
        required int chunkEnd,
      }) async {
        scoreCalls++;
        await gate.future;
        return scoreStressChunk(
          dayStart: dayStart,
          chunkStart: chunkStart,
          chunkEnd: chunkEnd,
        );
      };

      final f1 = catchUpStressCache();
      final f2 = catchUpStressCache();
      expect(identical(f1, f2), isTrue);
      expect(debugStressCatchUpInFlight, isTrue);

      gate.complete();
      await Future.wait([f1, f2]);
      expect(debugStressCatchUpInFlight, isFalse);
      expect(scoreCalls, 1);

      // Now inject a throw on read: existing good row stays intact and no
      // in-flight state leaks!
      await _setBandEdge(db, end, counter: 2);
      debugStressChunkScorer = ({
        required int dayStart,
        required int chunkStart,
        required int chunkEnd,
      }) async => throw StateError('simulated I/O failure');

      await expectLater(catchUpStressCache(), throwsStateError);
      expect(debugStressCatchUpInFlight, isFalse);

      // Stored row from earlier run is preserved intact!
      final preserved = await readStressDay(day);
      expect(preserved, isNotNull);
      expect(preserved!.throughTs, start + 300);
      expect(preserved.slots[0], isNotNull);

      // Subsequent run recovers cleanly without sticky latch.
      debugStressChunkScorer = null;
      await catchUpStressCache();
      final recovered = await readStressDay(day);
      expect(recovered!.isFinal, isTrue);
      expect(recovered.throughTs, end);
    });

    test('changed stamp during compute retries instead of committing stale data', () async {
      final db = await LocalDb.instance;
      const day = '2026-06-15';
      final start = localDayStartSec(day)!;
      final end = localDayEndSec(day)!;
      await _insertCleanSlotRr(db, slotStart: start, amplitudeMs: 55);
      await _setBandEdge(db, end, counter: 1);

      var injected = false;
      int? updatedExpected;
      debugBeforeStressCommit = () async {
        if (injected) return;
        injected = true;
        // Mutate slot 0 right before commit to simulate concurrent BLE drain.
        updatedExpected = await _insertCleanSlotRr(
          db,
          slotStart: start,
          amplitudeMs: 12,
        );
      };

      final res = await readStressDay(day, refresh: true);
      expect(injected, isTrue);
      expect(updatedExpected, isNotNull);
      expect(res!.slots[0], updatedExpected);
    });

    test('ResetGate during catch-up aborts commit without leaking stale row', () async {
      final db = await LocalDb.instance;
      const day = '2026-06-15';
      final start = localDayStartSec(day)!;
      final end = localDayEndSec(day)!;
      await _insertCleanSlotRr(db, slotStart: start);
      await _setBandEdge(db, end, counter: 1);

      debugBeforeStressCommit = () async {
        ResetGate.enter();
      };

      await catchUpStressCache();
      ResetGate.leave();

      expect(await LocalDb.rymeStressDay(day), isNull);
    });

    test('saved row with shifted timezone bounds keeps saved axis after prune', () async {
      final db = await LocalDb.instance;
      const day = '2026-06-15';
      final currentStart = localDayStartSec(day)!;
      // Pretend this row was persisted in a timezone 5 hours ahead.
      final savedStart = currentStart - 5 * 3600;
      final savedEnd = savedStart + 86400;
      final scores = List<int?>.filled(288, null);
      scores[0] = 17;
      final guard = (
        generation: ResetGate.generation,
        identity: await LocalDb.storeIdentity(),
      );
      await LocalDb.putRymeStressDay(
        {
          'day': day,
          'start_sec': savedStart,
          'end_sec': savedEnd,
          'slots': encodeStoredStressSlots(
            scores: scores,
            motion: List<bool?>.filled(288, false),
          ),
          'through_ts': savedEnd,
          'final': 1,
          'algo': kAlgoVersion - 1,
          'cache_version': kStressCacheVersion,
          'input_stamp': '{}',
        },
        guard: guard,
      );
      // Mark raw pruned past currentStart so we must NOT discard saved axis.
      await LocalDb.setCursor(
        LocalDb.kDecodedPrunedBeforeCursor,
        '${currentStart + 3600}',
      );

      // Session overlaps slot 0 on the SAVED axis (outside currentStart!).
      await _insertSession(
        db,
        id: 'saved_axis_workout',
        start: savedStart,
        end: savedStart + 300,
      );

      final loaded = await readStressDay(day, refresh: true);
      expect(loaded, isNotNull);
      expect(loaded!.start, savedStart);
      expect(loaded.end, savedEnd);
      expect(loaded.slots[0], kStressSlotWorkout);
      // Stored algo metadata preserved on pruned row
      final rawRow = await LocalDb.rymeStressDay(day);
      expect(rawRow?['algo'], kAlgoVersion - 1);
    });

    test('DST fall-back day stores repeated hour as distinct slots end-to-end', () async {
      // Runs on real fall-back day when TZ has one (NY 2026-11-01 or Lord Howe
      // 2026-04-05); otherwise validates 2026-11-01 cleanly in active TZ.
      final db = await LocalDb.instance;
      final day = localDayLengthSec('2026-04-05') == 88200
          ? '2026-04-05'
          : '2026-11-01';
      final start = localDayStartSec(day)!;
      final end = localDayEndSec(day)!;
      final expectedSlots = stressSlotCount(start, end);

      // First occurrence of 01:00 (slot 12) and second occurrence / 02:00 (slot 24)
      final sA = await _insertCleanSlotRr(
        db,
        slotStart: start + 12 * 300,
        amplitudeMs: 55,
      );
      final sB = await _insertCleanSlotRr(
        db,
        slotStart: start + 24 * 300,
        amplitudeMs: 14,
      );
      await _setBandEdge(db, end, counter: 1);

      await catchUpStressCache();
      final res = await readStressDay(day);
      expect(res, isNotNull);
      expect(res!.slots.length, expectedSlots);
      expect(res.isFinal, isTrue);
      expect(res.slots[12], sA);
      expect(res.slots[24], sB);
      expect(sA, isNot(sB));
    });

    test('indexed query plans use indexes on decoded_rr and input_rev', () async {
      final db = await LocalDb.instance;
      final rrPlan = await db.rawQuery(
        'EXPLAIN QUERY PLAN '
        'SELECT rec_ts, beat_index, rr_ts_ms, rr_ms, beat_ts_ms, device_id '
        'FROM decoded_rr WHERE rec_ts >= ? AND rec_ts <= ? '
        'ORDER BY rec_ts ASC, beat_index ASC',
        [1773000000, 1773003600],
      );
      final rrDetails = rrPlan.map((r) => '${r['detail']}').join(' | ');
      expect(rrDetails, contains('SEARCH'));
      expect(rrDetails, isNot(contains('SCAN decoded_rr')));

      final revPlan = await db.rawQuery(
        'EXPLAIN QUERY PLAN '
        'SELECT bucket, rev FROM input_rev '
        'WHERE bucket >= ? AND bucket <= ? ORDER BY bucket ASC',
        [1900000, 1900100],
      );
      final revDetails = revPlan.map((r) => '${r['detail']}').join(' | ');
      expect(revDetails, contains('SEARCH'));
      expect(revDetails, isNot(contains('SCAN input_rev')));
    });

    test('live BeatWindow stays RAM-only and never persists into ryme_stress_day', () async {
      final db = await LocalDb.instance;
      final nowMs = 1773000500 * 1000;
      final rr = _syntheticRr();
      final window = BeatWindow();
      for (var i = 0; i < rr.length; i++) {
        final ts = 1773000500 - rr.length + 1 + i;
        window.add('band-1', ts, [rr[i].round()], ts * 1000);
      }
      final livePoint = window.read('band-1', nowMs);
      expect(livePoint, isNotNull);

      final rows = await db.query('ryme_stress_day');
      expect(rows, isEmpty);
    });
  });

  group('locked copy jargon guard and formatters', () {
    final jargon = RegExp(
      r'\b(Readiness|readiness|RMSSD|SDNN|TRIMP|baselines?|Baselines?|'
      r'z-scores?|percentiles?|Baevsky|Lipponen|Tarvainen|Keytel|Mifflin|'
      r'derived?|MET)\b',
    );

    test('all stress_copy constants and formatter outputs are free of banned jargon', () {
      final samples = <String>[
        ...allStressCopyStrings,
        stressInspectingHeader('09:15'),
        stressTimestampCaption(selected: true, live: false, clock: '09:15'),
        stressTimestampCaption(selected: false, live: true, clock: '09:15'),
        stressTimestampCaption(selected: false, live: false, clock: '09:15'),
        formatStressMinutes(null),
        formatStressMinutes(0),
        formatStressMinutes(45),
        formatStressMinutes(125),
        formatStressHoursMinutes(null),
        formatStressHoursMinutes(0),
        formatStressHoursMinutes(85),
        stressBandDurationLine(stressBandHigh, 35, 18),
        formatStressSpan('08:00', '08:45'),
        stressCoverageSummary(observedMin: 0, excludedMin: 0, noReadingMin: 60),
        stressCoverageSummary(
          observedMin: 300,
          excludedMin: 45,
          noReadingMin: 15,
        ),
        stressRecordedWindowsCount(1),
        stressRecordedWindowsCount(42),
        stressFooterEstimate(),
        stressFooterEstimate(overnight: 28),
        healthHighStressText(observedMin: 0, highMin: 0),
        healthHighStressText(observedMin: 60, highMin: 25),
        sleepStressCoverageText(0.84),
      ];

      final hits = <String>[
        for (final s in samples)
          if (jargon.hasMatch(s)) '$s -> ${jargon.firstMatch(s)!.group(0)}',
      ];
      expect(hits, isEmpty);
    });

    test('formatters enforce honest absence and exact formatting', () {
      // No observed windows => absent '—', NEVER '0:00 hrs'
      expect(
        healthHighStressText(observedMin: 0, highMin: 0),
        stressAbsentValue,
      );
      expect(
        healthHighStressText(observedMin: 0, highMin: 30),
        stressAbsentValue,
      );
      // Observed windows present with 0 high stress => genuine '0:00 hrs'
      expect(healthHighStressText(observedMin: 60, highMin: 0), '0:00 hrs');
      expect(healthHighStressText(observedMin: 90, highMin: 75), '1:15 hrs');

      expect(formatStressMinutes(null), '—');
      expect(formatStressMinutes(-5), '—');
      expect(formatStressMinutes(0), '0m');
      expect(formatStressMinutes(55), '55m');
      expect(formatStressMinutes(60), '1h 00m');
      expect(formatStressMinutes(125), '2h 05m');

      expect(formatStressHoursMinutes(null), '—');
      expect(formatStressHoursMinutes(-1), '—');
      expect(formatStressHoursMinutes(0), '0:00 hrs');
      expect(formatStressHoursMinutes(5), '0:05 hrs');
      expect(formatStressHoursMinutes(130), '2:10 hrs');

      expect(
        stressCoverageSummary(observedMin: 0, excludedMin: 15, noReadingMin: 60),
        stressNoObservedSummary,
      );
      expect(
        stressCoverageSummary(
          observedMin: 120,
          excludedMin: 30,
          noReadingMin: 15,
        ),
        'Observed 2h 00m · Excluded 30m · No reading 15m',
      );
    });
  });
}
