import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_analytics/onehz.dart' as ana;
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/rhythm/journal_impact.dart';
import 'package:openstrap_edge/import/journal_csv_import.dart'
    show kMaxTagChars, kMaxTagsPerDay;
import 'package:openstrap_edge/import/whoop_import.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _cyclesHeader =
    'Cycle start time,Cycle end time,Cycle timezone,Recovery score %,'
    'Resting heart rate (bpm),Heart rate variability (ms),Day Strain,'
    'Sleep onset,Wake onset';

const _sleepsHeader =
    'Cycle start time,Cycle end time,Cycle timezone,Sleep onset,Wake onset,'
    'Asleep duration (min),In bed duration (min),Nap';

const _workoutsWithZonesHeader =
    'Cycle start time,Cycle end time,Cycle timezone,Workout start time,'
    'Workout end time,Duration (min),Activity name,Activity Strain,'
    'Energy burned (cal),Max HR (bpm),Average HR (bpm),HR Zone 1 %,'
    'HR Zone 2 %,HR Zone 3 %,HR Zone 4 %,HR Zone 5 %,GPS enabled';

const _workoutsNoZonesHeader =
    'Cycle start time,Cycle end time,Cycle timezone,Workout start time,'
    'Workout end time,Duration (min),Activity name,Activity Strain,'
    'Energy burned (cal),Max HR (bpm)';

const _journalHeader =
    'Cycle start time,Cycle end time,Cycle timezone,Question text,'
    'Answered yes,Notes';

File _writeZip(Directory dir, String name, Map<String, String> files) {
  final archive = Archive();
  for (final e in files.entries) {
    final bytes = utf8.encode(e.value);
    archive.addFile(ArchiveFile(e.key, bytes.length, bytes));
  }
  return File(p.join(dir.path, name))
    ..writeAsBytesSync(ZipEncoder().encode(archive));
}

Future<Map<String, dynamic>?> _whoopRefFor(String date) async {
  final rows = await LocalDb.rymeWhoopRef();
  for (final r in rows) {
    if (r['date'] == date) {
      return jsonDecode(r['json'] as String) as Map<String, dynamic>;
    }
  }
  return null;
}

Future<Map<String, Map<String, dynamic>>> _journalByDate() async {
  final rows = await LocalDb.journalRows();
  return {
    for (final r in rows) r['date'] as String: r,
  };
}

List<String> _tagsOf(Map<String, dynamic> row) =>
    (jsonDecode(row['tags_json'] as String) as List).cast<String>();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    ResetGate.resetForTest();
    SharedPreferences.setMockInitialValues({});
    tmp = await Directory.systemTemp.createTemp('whoop_journal_zones_');
    await LocalDb.close();
    LocalDb.dbName = p.join(tmp.path, 'test.db');
    await LocalDb.instance;
  });

  tearDown(() async {
    ResetGate.resetForTest();
    await LocalDb.close();
    try {
      if (tmp.existsSync()) await tmp.delete(recursive: true);
    } catch (_) {}
  });

  group('normalizeJournalTag', () {
    test('maps standard WHOOP English questions to canonical tags', () {
      const cases = <String, String>{
        'Have any alcoholic drinks?': 'alcohol',
        'Consumed caffeine?': 'caffeine',
        'Ate food close to bedtime?': 'late meal',
        'Read (non-screened device) while in bed?': 'read_in_bed',
        'Viewed a screened device while in bed?': 'screens late',
        'Slept in a dark room?': 'dark_room',
        'Followed an intermittent fasting diet?': 'intermittent_fasting',
        'Followed a ketogenic diet?': 'keto',
        'Used marijuana?': 'cannabis',
        'Took a magnesium supplement?': 'magnesium',
        'Took ashwaganda?': 'ashwagandha',
        'Took ashwagandha?': 'ashwagandha',
        'Shared your bed?': 'shared_bed',
        'Wore a sleep mask?': 'sleep_mask',
        'Took melatonin?': 'melatonin',
        'Hydrated?': 'hydrated',
        'Experienced high stress?': 'stress',
        'Stretching?': 'stretching',
        'Sauna?': 'sauna',
        'Ice bath?': 'cold plunge',
        'Cold plunge?': 'cold plunge',
        'Took creatine?': 'creatine',
        'Masturbated?': 'masturbated',
      };
      for (final e in cases.entries) {
        expect(
          WhoopImporter.normalizeJournalTag(e.key),
          e.value,
          reason: 'mapping for "${e.key}"',
        );
        expect(
          WhoopImporter.normalizeJournalTag('  ${e.key.toUpperCase()}  '),
          e.value,
          reason: 'case/whitespace insensitive for "${e.key}"',
        );
        expect(e.value.length, lessThanOrEqualTo(kMaxTagChars));
      }
    });

    test('normalizes unknown questions deterministically into <=64 char snake_case', () {
      expect(
        WhoopImporter.normalizeJournalTag(
          'Tried a new recovery routine (evening only)?',
        ),
        'tried_a_new_recovery_routine',
      );
      expect(
        WhoopImporter.normalizeJournalTag("Took a B-12 vitamin?"),
        'took_a_b_12_vitamin',
      );
      final longQuestion =
          'Did you follow a very specific custom evening mobility protocol '
          'with foam rolling and breathing exercises before bedtime?';
      final normalized = WhoopImporter.normalizeJournalTag(longQuestion)!;
      expect(normalized.length, lessThanOrEqualTo(kMaxTagChars));
      expect(normalized.endsWith('_'), isFalse);
      expect(
        WhoopImporter.normalizeJournalTag(longQuestion),
        normalized,
        reason: 'must be deterministic',
      );
      expect(WhoopImporter.normalizeJournalTag('   '), isNull);
      expect(WhoopImporter.normalizeJournalTag('???'), isNull);
    });
  });

  group('journal_entries.csv import', () {
    test('imports journal from ZIP including control days, notes, and timezone alignment',
        () async {
      final zip = _writeZip(tmp, 'whoop_full.zip', {
        'physiological_cycles.csv': '$_cyclesHeader\n'
            '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC-08:00,74,51,68,12.1,'
            '2026-03-05 23:00:00,2026-03-06 07:00:00\n'
            '2026-03-06 23:00:00,2026-03-07 23:00:00,UTC-08:00,82,49,75,10.0,'
            '2026-03-06 23:00:00,2026-03-07 07:15:00\n',
        'journal_entries.csv': '\uFEFF'
            'cycle start time,CYCLE END TIME,Cycle Timezone,question text,'
            'ANSWERED YES,notes\n'
            '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC-08:00,'
            'Have any alcoholic drinks?,true,"Dinner with friends"\n'
            '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC-08:00,'
            'Consumed caffeine?,yes,\n'
            '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC-08:00,'
            'Took a magnesium supplement?,1,"Dinner with friends"\n'
            '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC-08:00,'
            'Sauna?,false,\n'
            // All-false control day MUST still produce a journal row with [].
            '2026-03-06 23:00:00,2026-03-07 23:00:00,UTC-08:00,'
            'Have any alcoholic drinks?,false,\n'
            '2026-03-06 23:00:00,2026-03-07 23:00:00,UTC-08:00,'
            'Consumed caffeine?,false,\n'
            '2026-03-06 23:00:00,2026-03-07 23:00:00,UTC-08:00,'
            'Ate food close to bedtime?,0,\n',
      });

      final res = await WhoopImporter.importFiles([zip.path]);
      expect(res.days, 2);
      // Cycle 2026-03-06 writes lag-1 tags (alcohol, caffeine, sauna=false) onto
      // 2026-03-05 and lag-0 tag (magnesium) onto 2026-03-06; cycle 2026-03-07
      // writes lag-1 all-false control answers onto 2026-03-06.
      expect(res.journalDays, 2);
      expect(res.unrecognisedFiles, isEmpty);
      expect(res.failedFiles, isEmpty);

      final journals = await _journalByDate();
      expect(journals.keys, unorderedEquals(['2026-03-05', '2026-03-06']));
      expect(
        _tagsOf(journals['2026-03-05']!),
        ['alcohol', 'caffeine'],
      );
      expect(journals['2026-03-05']!['note'], 'Dinner with friends');
      expect(_tagsOf(journals['2026-03-06']!), ['magnesium']);
      expect(journals['2026-03-06']!['note'], 'Dinner with friends');
    });

    test('imports direct standalone journal_entries.csv pick (English and French)',
        () async {
      final enCsv = File(p.join(tmp.path, 'journal_entries.csv'))
        ..writeAsStringSync(
          '$_journalHeader\n'
          // Missing timezone falls back cleanly.
          '2026-04-01 01:00:00,2026-04-02 01:00:00,,Cold plunge?,true,Morning dip\n'
          '2026-04-02 01:00:00,2026-04-03 01:00:00,,Cold plunge?,false,\n',
        );
      final frCsv = File(p.join(tmp.path, 'journal_fr.csv'))
        ..writeAsStringSync(
          'Heure de début du cycle,Heure de fin du cycle,Fuseau horaire du cycle,'
          'Texte de la question,A répondu oui,Notes\n'
          '2026-04-03 23:00:00,2026-04-04 23:00:00,UTC+02:00,'
          'Slept in a dark room?,Oui,Calme\n',
        );

      final res = await WhoopImporter.importFiles([enCsv.path, frCsv.path]);
      expect(res.days, 0);
      expect(res.workouts, 0);
      expect(res.journalDays, 3);
      expect(res.unrecognisedFiles, isEmpty);
      expect(res.failedFiles, isEmpty);

      final journals = await _journalByDate();
      // 'cold plunge' is lag-1, so cycle 2026-04-01 files on 2026-03-31 and
      // all-false control cycle 2026-04-02 files on 2026-04-01.
      expect(_tagsOf(journals['2026-03-31']!), ['cold plunge']);
      expect(journals['2026-03-31']!['note'], 'Morning dip');
      expect(_tagsOf(journals['2026-04-01']!), isEmpty);
      // 'dark_room' is lag-0, so cycle 2026-04-04 files on 2026-04-04.
      expect(_tagsOf(journals['2026-04-04']!), ['dark_room']);
      expect(journals['2026-04-04']!['note'], 'Calme');
    });

    test('merges safely without clobbering manual tags or notes, caps at 64, and is idempotent',
        () async {
      // Seed existing manual user edits on 2026-03-05 (lag-1 evening for 03-06)
      // and 2026-03-06 (lag-0 for 03-06), plus an empty-note row on 2026-03-07.
      await LocalDb.putJournal(
        '2026-03-05',
        jsonEncode(['manual_evening', 'alcohol']),
        'User evening note',
      );
      await LocalDb.putJournal(
        '2026-03-06',
        jsonEncode(['manual_tag']),
        'User handwritten note',
      );
      await LocalDb.putJournal(
        '2026-03-07',
        jsonEncode(['existing_only']),
        '',
      );

      final lines = <String>[
        _journalHeader,
        '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC+01:00,'
            'Have any alcoholic drinks?,true,WHOOP note should NOT clobber',
        '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC+01:00,'
            'Wore a sleep mask?,true,WHOOP sleep mask note',
        '2026-03-06 23:00:00,2026-03-07 23:00:00,UTC+01:00,'
            'Took melatonin?,false,WHOOP fills empty note',
        // Day with 75 distinct true questions to verify kMaxTagsPerDay cap.
        for (var i = 1; i <= 75; i++)
          '2026-03-07 23:00:00,2026-03-08 23:00:00,UTC+01:00,'
              'Custom habit number $i?,true,',
      ];
      final csv = File(p.join(tmp.path, 'journal_entries.csv'))
        ..writeAsStringSync('${lines.join('\n')}\n');

      // Import twice to confirm idempotence.
      await WhoopImporter.importFiles([csv.path]);
      await WhoopImporter.importFiles([csv.path]);

      final journals = await _journalByDate();
      expect(
        _tagsOf(journals['2026-03-05']!),
        ['alcohol', 'manual_evening'],
      );
      expect(journals['2026-03-05']!['note'], 'User evening note');

      expect(
        _tagsOf(journals['2026-03-06']!),
        ['manual_tag', 'sleep_mask'],
      );
      expect(journals['2026-03-06']!['note'], 'User handwritten note');

      expect(_tagsOf(journals['2026-03-07']!), ['existing_only']);
      expect(journals['2026-03-07']!['note'], 'WHOOP fills empty note');

      final capped = _tagsOf(journals['2026-03-08']!);
      expect(capped.length, kMaxTagsPerDay);
      expect(capped.toSet().length, kMaxTagsPerDay);
      expect(capped, orderedEquals([...capped]..sort()));
    });

    test('control days feed openstrap_analytics journalCorrelations', () async {
      // 6 tagged days (high readiness) + 6 all-false control days (lower readiness).
      final journalLines = <String>[_journalHeader];
      final dates = <String>[];
      final readiness = <double?>[];
      for (var d = 1; d <= 12; d++) {
        final day = '2026-05-${d.toString().padLeft(2, '0')}';
        final prev = '2026-04-30';
        final startDay = d == 1
            ? prev
            : '2026-05-${(d - 1).toString().padLeft(2, '0')}';
        final answered = d.isOdd;
        journalLines.add(
          '$startDay 23:00:00,$day 23:00:00,UTC,'
          'Slept in a dark room?,$answered,',
        );
        dates.add(day);
        readiness.add(answered ? 85.0 : 55.0);
      }
      final csv = File(p.join(tmp.path, 'journal_entries.csv'))
        ..writeAsStringSync('${journalLines.join('\n')}\n');

      await WhoopImporter.importFiles([csv.path]);
      final rows = await LocalDb.journalRows();
      expect(rows, hasLength(12));

      final jdays = [
        for (final r in rows)
          ana.JournalDay(r['date'] as String, _tagsOf(r).toSet()),
      ];
      final corr = ana.journalCorrelations(
        journal: jdays,
        dates: dates,
        outcomes: {'readiness': readiness},
      );
      expect(corr, hasLength(1));
      expect(corr.single.tag, 'dark_room');
      final eff = corr.single.effects.single;
      expect(eff.nTagged, 6);
      expect(eff.nUntagged, 6);
      expect(eff.delta, closeTo(30.0, 1e-6));
    });

    test('lag-1 evening tags (alcohol, late meal) align with the exact morning-after cycle outcome',
        () async {
      // WHOOP attaches "Have any alcoholic drinks?" and "Ate food close to
      // bedtime?" to the morning-after cycle (e.g. cycle ending 2026-05-02
      // carries alcohol=true from the evening of 2026-05-01 and the low
      // recovery on morning 2026-05-02). Filing on journalTagDayForNight
      // ensures openstrap_analytics.journalCorrelations pairs alcohol with
      // 2026-05-02's recovery rather than shifting +1 day onto 2026-05-03.
      final journalLines = <String>[_journalHeader];
      final dates = <String>[];
      final readiness = <double?>[];
      for (var d = 1; d <= 16; d++) {
        final morning = '2026-05-${d.toString().padLeft(2, '0')}';
        final prev = d == 1
            ? '2026-04-30'
            : '2026-05-${(d - 1).toString().padLeft(2, '0')}';
        final drank = d.isEven;
        journalLines.add(
          '$prev 23:00:00,$morning 23:00:00,UTC,'
          'Have any alcoholic drinks?,$drank,',
        );
        journalLines.add(
          '$prev 23:00:00,$morning 23:00:00,UTC,'
          'Ate food close to bedtime?,$drank,',
        );
        dates.add(morning);
        readiness.add(drank ? 40.0 : 85.0);
      }
      final csv = File(p.join(tmp.path, 'journal_lag1.csv'))
        ..writeAsStringSync('${journalLines.join('\n')}\n');

      await WhoopImporter.importFiles([csv.path]);
      final rows = await LocalDb.journalRows();
      // Stored on 2026-04-30 .. 2026-05-15 (the evenings before 05-01 .. 05-16).
      expect(rows, hasLength(16));
      final byDate = await _journalByDate();
      expect(_tagsOf(byDate['2026-05-01']!), ['alcohol', 'late meal']);
      expect(_tagsOf(byDate['2026-05-02']!), isEmpty);

      final jdays = [
        for (final r in rows)
          ana.JournalDay(r['date'] as String, _tagsOf(r).toSet()),
      ];
      final allDates = <String>{
        ...byDate.keys,
        ...dates,
      }.toList()
        ..sort();
      final outcomeByDate = {
        for (var i = 0; i < dates.length; i++) dates[i]: readiness[i],
      };
      final corr = ana.journalCorrelations(
        journal: jdays,
        dates: allDates,
        outcomes: {
          'readiness': [for (final d in allDates) outcomeByDate[d]],
        },
      );
      expect(corr.map((c) => c.tag), unorderedEquals(['alcohol', 'late meal']));
      for (final tc in corr) {
        final eff = tc.effects.single;
        expect(eff.nTagged, 8);
        expect(eff.nUntagged, 8);
        expect(eff.delta, closeTo(-45.0, 1e-6));
        expect(eff.meaningful, isTrue);
      }
    });

    test('mixed-lag journals keep false controls, notes, and gaps distinct', () async {
      const today = '2026-03-30';
      final lines = [_journalHeader];
      final refs = <Map<String, Object?>>[];
      for (var i = 0; i < 48; i++) {
        final morning = dayLabelBefore(today, i)!;
        final evening = dayLabelBefore(today, i + 1)!;
        final yes = i % 4 == 0;
        if (i.isEven) {
          final cycle = '$evening 23:00:00,$morning 23:00:00,UTC-05:00';
          lines.add('$cycle,Consumed caffeine?,$yes,evening');
          lines.add('$cycle,Sauna?,false,second');
          lines.add('$cycle,Felt stressed?,$yes,morning');
        }
        refs.add({
          'date': morning,
          'json': jsonEncode({'recovery': yes ? 30 : 85}),
          'channel': 'zip',
        });
      }
      lines.add('2026-01-01 23:00:00,,UTC,Consumed caffeine?,,');
      final csv = File(p.join(tmp.path, 'mixed.csv'))
        ..writeAsStringSync(lines.join('\n'));
      final result = await WhoopImporter.importFiles([csv.path]);
      expect(result.journalDays, 48);
      await WhoopImporter.importFiles([csv.path]);
      final rows = await _journalByDate();
      expect(rows['2026-03-27']!['note'], 'evening\nsecond');
      expect(rows['2026-03-28']!['note'], 'morning');
      await LocalDb.putRymeWhoopRef(refs, guard: (
        generation: ResetGate.generation,
        identity: await LocalDb.storeIdentity(),
      ));
      final state = await loadJournalImpact(() async => {}, today: today);
      final cards = (state as JournalImpactLoaded).cards;
      expect(cards.map((c) => c.behaviour), unorderedEquals(['Caffeine', 'Stress']));
      for (final card in cards) {
        expect(card.lines.single.evidence, contains('12 days with vs 12 without'));
      }
    });

    test('same-version journal repair preserves manual rows and rejects stale identity', () async {
      final db = await LocalDb.instance;
      await db.execute('ALTER TABLE journal DROP COLUMN whoop_lags');
      await LocalDb.putJournal('2026-03-05', '["walk"]', 'manual');
      for (var i = 0; i < 2; i++) {
        await LocalDb.close();
        await LocalDb.instance;
        final manual = (await LocalDb.journalRows()).single;
        expect(manual.containsKey('whoop_lags'), isTrue);
        expect(manual['whoop_lags'], isNull);
        expect(manual['note'], 'manual');
      }
      await expectLater(LocalDb.mergeWhoopJournal('2026-03-05',
        guard: (generation: ResetGate.generation, identity: 'old-store'),
        lags: {1}, merge: (_) => (tagsJson: '[]', note: ''),
      ), throwsStateError);
      expect((await LocalDb.journalRows()).single['note'], 'manual');
    });

    test('aborts journal import cleanly when ResetGate changed or active',
        () async {
      final csv = File(p.join(tmp.path, 'journal_entries.csv'))
        ..writeAsStringSync(
          '$_journalHeader\n'
          '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC,Sauna?,true,Hot\n',
        );
      final stale = ResetGate.generation - 1;
      await expectLater(
        WhoopImporter.importFiles([csv.path], resetGeneration: stale),
        throwsA(isA<StateError>()),
      );
      expect(await LocalDb.journalRows(), isEmpty);
    });
  });

  group('workout HR Zone 1-5 minutes into ryme_whoop_ref', () {
    test('extracts zone13Min/zone45Min across multi-workout and zero-workout cycles, independent of file order',
        () async {
      // Deliberately put workouts.csv BEFORE physiological_cycles.csv.
      final zip = _writeZip(tmp, 'whoop_zones.zip', {
        'workouts.csv': '$_workoutsWithZonesHeader\n'
            // Cycle 2026-03-06: 1 workout (45 min, Z1-3=60% -> 27.0, Z4-5=40% -> 18.0)
            '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC+01:00,'
            '2026-03-06 18:00:00,2026-03-06 18:45:00,45,Running,12.0,400,175,145,'
            '10,20,30,25,15,true\n'
            // Cycle 2026-03-07: 2 workouts accumulated
            //   W1: 60 min, Z1=20, Z2=30, Z3=10 (60% -> 36.0), Z4=15, Z5=5 (20% -> 12.0)
            //   W2: 30 min, Z1=50, Z2=0, Z3=10 (60% -> 18.0), Z4=20, Z5=10 (30% -> 9.0)
            //   Total: zone13Min = 54.0, zone45Min = 21.0
            '2026-03-06 23:00:00,2026-03-07 23:00:00,UTC+01:00,'
            '2026-03-07 08:00:00,2026-03-07 09:00:00,60,Cycling,14.1,550,172,140,'
            '20,30,10,15,5,true\n'
            '2026-03-06 23:00:00,2026-03-07 23:00:00,UTC+01:00,'
            '2026-03-07 17:00:00,2026-03-07 17:30:00,30,Weightlifting,8.2,210,160,128,'
            '50,0,10,20,10,false\n',
        // Cycle 2026-03-08 has NO workouts -> must still get 0.0 / 0.0 / true.
        'physiological_cycles.csv': '$_cyclesHeader\n'
            '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC+01:00,72,51,70,12.5,'
            '2026-03-05 23:00:00,2026-03-06 07:00:00\n'
            '2026-03-06 23:00:00,2026-03-07 23:00:00,UTC+01:00,68,52,65,15.2,'
            '2026-03-06 23:00:00,2026-03-07 07:00:00\n'
            '2026-03-07 23:00:00,2026-03-08 23:00:00,UTC+01:00,84,49,81,6.1,'
            '2026-03-07 23:00:00,2026-03-08 07:00:00\n',
        'sleeps.csv': '$_sleepsHeader\n'
            '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC+01:00,'
            '2026-03-05 23:00:00,2026-03-06 07:00:00,420,460,false\n'
            '2026-03-06 23:00:00,2026-03-07 23:00:00,UTC+01:00,'
            '2026-03-06 23:00:00,2026-03-07 07:00:00,410,450,false\n'
            '2026-03-07 23:00:00,2026-03-08 23:00:00,UTC+01:00,'
            '2026-03-07 23:00:00,2026-03-08 07:00:00,450,480,false\n',
      });

      final res = await WhoopImporter.importFiles([zip.path]);
      expect(res.days, 3);
      expect(res.workouts, 3);

      final ref06 = (await _whoopRefFor('2026-03-06'))!;
      expect(ref06['zone13Min'], closeTo(27.0, 1e-6));
      expect(ref06['zone45Min'], closeTo(18.0, 1e-6));
      expect(ref06['workoutsZonesImported'], isTrue);

      final ref07 = (await _whoopRefFor('2026-03-07'))!;
      expect(ref07['zone13Min'], closeTo(54.0, 1e-6));
      expect(ref07['zone45Min'], closeTo(21.0, 1e-6));
      expect(ref07['workoutsZonesImported'], isTrue);

      final ref08 = (await _whoopRefFor('2026-03-08'))!;
      expect(ref08['zone13Min'], 0.0);
      expect(ref08['zone45Min'], 0.0);
      expect(ref08['workoutsZonesImported'], isTrue);

      // day_result and metric_series must NOT contain zone13Min/zone45Min/workoutsZonesImported.
      final day06 = (await LocalDb.dayResult('2026-03-06'))!;
      final payload06 = jsonDecode(day06['payload_json'] as String) as Map;
      final scalars06 = payload06['scalars'] as Map;
      expect(scalars06.containsKey('zone13Min'), isFalse);
      expect(scalars06.containsKey('zone45Min'), isFalse);
      expect(scalars06.containsKey('workoutsZonesImported'), isFalse);
      expect(await LocalDb.metricSeries('zone13Min'), isEmpty);
      expect(await LocalDb.metricSeries('zone45Min'), isEmpty);

      // Re-importing the exact same ZIP (where workouts already exist in sessions)
      // must keep the real zone totals instead of resetting them to 0.0.
      final res2 = await WhoopImporter.importFiles([zip.path]);
      expect(res2.workouts, 0);
      final ref07After = (await _whoopRefFor('2026-03-07'))!;
      expect(ref07After['zone13Min'], closeTo(54.0, 1e-6));
      expect(ref07After['zone45Min'], closeTo(21.0, 1e-6));
      expect(ref07After['workoutsZonesImported'], isTrue);
    });

    test('invalid zone cells or durations leave the cycle unscored',
        () async {
      final zip = _writeZip(tmp, 'whoop_bad_zones.zip', {
        'physiological_cycles.csv': '$_cyclesHeader\n'
            '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC,70,50,60,11.0,'
            '2026-03-05 23:00:00,2026-03-06 07:00:00\n',
        'workouts.csv': '$_workoutsWithZonesHeader\n'
            // Valid duration, mixed valid + invalid zone cells:
            // Skipping invalid cells would invent a partial total.
            '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC,'
            '2026-03-06 09:00:00,2026-03-06 09:50:00,50,Running,10.0,300,165,140,'
            '20,-5,30,NaN,10,false\n'
            // Invalid duration (0) -> skipped entirely
            '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC,'
            '2026-03-06 12:00:00,2026-03-06 12:30:00,0,Yoga,2.0,50,110,95,'
            '50,50,0,0,0,false\n'
            // Out-of-range >100 and all-invalid zones -> skipped entirely
            '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC,'
            '2026-03-06 15:00:00,2026-03-06 15:40:00,40,Cycling,9.0,250,160,130,'
            '120,-1,NaN,,200,false\n',
      });

      await WhoopImporter.importFiles([zip.path]);
      final ref = (await _whoopRefFor('2026-03-06'))!;
      expect(ref, isNot(contains('zone13Min')));
      expect(ref, isNot(contains('zone45Min')));
      expect(ref, isNot(contains('workoutsZonesImported')));
    });

    test('empty zone file covers its own archive only', () async {
      final covered = _writeZip(tmp, 'covered.zip', {
        'workouts.csv': '$_workoutsWithZonesHeader\n',
        'cycles.csv': '$_cyclesHeader\n'
            '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC,70,50,60,11.0,,\n',
      });
      final uncovered = _writeZip(tmp, 'uncovered.zip', {
        'cycles.csv': '$_cyclesHeader\n'
            '2026-03-06 23:00:00,2026-03-07 23:00:00,UTC,70,50,60,11.0,,\n',
      });
      await WhoopImporter.importFiles([covered.path, uncovered.path]);
      expect((await _whoopRefFor('2026-03-06'))!['zone13Min'], 0);
      expect(await _whoopRefFor('2026-03-07'), isNot(contains('zone13Min')));
    });

    test('preserves prior zone fields when later batch omits workouts.csv or HR Zone columns',
        () async {
      // Batch 1: cycles + workouts WITH zones on 2026-03-06.
      final batch1 = _writeZip(tmp, 'batch1.zip', {
        'physiological_cycles.csv': '$_cyclesHeader\n'
            '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC,70,50,60,11.0,'
            '2026-03-05 23:00:00,2026-03-06 07:00:00\n',
        'workouts.csv': '$_workoutsWithZonesHeader\n'
            '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC,'
            '2026-03-06 10:00:00,2026-03-06 10:40:00,40,Running,11.0,320,170,145,'
            '10,20,20,30,20,false\n',
      });
      await WhoopImporter.importFiles([batch1.path]);

      // Batch 2: physiological_cycles.csv ONLY (updates recovery on 2026-03-06, adds 2026-03-07).
      final cyclesOnly = File(p.join(tmp.path, 'cycles_only.csv'))
        ..writeAsStringSync(
          '$_cyclesHeader\n'
          '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC,75,49,64,11.0,'
          '2026-03-05 23:00:00,2026-03-06 07:00:00\n'
          '2026-03-06 23:00:00,2026-03-07 23:00:00,UTC,80,48,70,9.5,'
          '2026-03-06 23:00:00,2026-03-07 07:00:00\n',
        );
      await WhoopImporter.importFiles([cyclesOnly.path]);

      final ref06 = (await _whoopRefFor('2026-03-06'))!;
      expect(ref06['recovery'], 75);
      expect(ref06['zone13Min'], closeTo(20.0, 1e-6));
      expect(ref06['zone45Min'], closeTo(20.0, 1e-6));
      expect(ref06['workoutsZonesImported'], isTrue);

      final ref07 = (await _whoopRefFor('2026-03-07'))!;
      expect(ref07.containsKey('workoutsZonesImported'), isFalse);
      expect(ref07.containsKey('zone13Min'), isFalse);
      expect(ref07.containsKey('zone45Min'), isFalse);

      // Batch 3: cycles + workouts WITHOUT HR Zone columns.
      final batch3 = _writeZip(tmp, 'batch3_no_zones.zip', {
        'physiological_cycles.csv': '$_cyclesHeader\n'
            '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC,77,49,65,11.2,'
            '2026-03-05 23:00:00,2026-03-06 07:00:00\n'
            '2026-03-07 23:00:00,2026-03-08 23:00:00,UTC,81,48,72,8.0,'
            '2026-03-07 23:00:00,2026-03-08 07:00:00\n',
        'workouts.csv': '$_workoutsNoZonesHeader\n'
            '2026-03-07 23:00:00,2026-03-08 23:00:00,UTC,'
            '2026-03-08 09:00:00,2026-03-08 09:30:00,30,Yoga,4.0,100,115\n',
      });
      await WhoopImporter.importFiles([batch3.path]);

      final ref06After = (await _whoopRefFor('2026-03-06'))!;
      expect(ref06After['recovery'], 77);
      expect(ref06After['zone13Min'], closeTo(20.0, 1e-6));
      expect(ref06After['zone45Min'], closeTo(20.0, 1e-6));
      expect(ref06After['workoutsZonesImported'], isTrue);

      final ref08 = (await _whoopRefFor('2026-03-08'))!;
      expect(ref08.containsKey('workoutsZonesImported'), isFalse);
      expect(ref08.containsKey('zone13Min'), isFalse);
      expect(ref08.containsKey('zone45Min'), isFalse);
    });

    test('writes zone fields to ryme_whoop_ref even when day_result holds a measured band day',
        () async {
      await LocalDb.putDayResult(
        dayId: '2026-03-06',
        algoVersion: kAlgoVersion,
        source: 'band',
        payloadJson: jsonEncode({
          'date': '2026-03-06',
          'source': 'band',
          'scalars': {'readiness': 90.0},
        }),
        windowJson: '{}',
        readiness: 90.0,
        series: const {'readiness': 90.0},
      );

      final zip = _writeZip(tmp, 'measured_overlap.zip', {
        'physiological_cycles.csv': '$_cyclesHeader\n'
            '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC,65,52,60,12.0,'
            '2026-03-05 23:00:00,2026-03-06 07:00:00\n',
        'workouts.csv': '$_workoutsWithZonesHeader\n'
            '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC,'
            '2026-03-06 18:00:00,2026-03-06 18:40:00,40,Running,10.0,310,168,140,'
            '25,25,25,15,10,true\n',
      });

      final res = await WhoopImporter.importFiles([zip.path]);
      expect(res.days, 0);
      expect(res.skippedExistingDays, 1);
      final day = (await LocalDb.dayResult('2026-03-06'))!;
      expect((day['readiness'] as num).toDouble(), 90.0);

      final ref = (await _whoopRefFor('2026-03-06'))!;
      expect(ref['zone13Min'], closeTo(30.0, 1e-6));
      expect(ref['zone45Min'], closeTo(10.0, 1e-6));
      expect(ref['workoutsZonesImported'], isTrue);
    });

    test('extracts French workout HR zone headers with no-break spaces',
        () async {
      final zip = _writeZip(tmp, 'whoop_fr_zones.zip', {
        'physiological_cycles.csv':
            'Heure de début du cycle,Heure de fin du cycle,Fuseau horaire du cycle,'
            'Score de récupération %,Premiers signes de réveil\n'
            '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC+01:00,71,2026-03-06 07:00:00\n',
        'entrainements.csv':
            'Heure de début du cycle,Heure de fin du cycle,Fuseau horaire du cycle,'
            "Heure de début de l'entraînement,Heure de fin de l'entraînement,"
            "Durée (min),Nom de l'activité,Effort activité,Dépense énergétique (cal.),"
            'FC max. (bpm),Zone FC 1\u00a0%,Zone FC 2\u00a0%,Zone FC 3\u00a0%,'
            'Zone FC 4\u00a0%,Zone FC 5\u00a0%\n'
            '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC+01:00,'
            '2026-03-06 18:00:00,2026-03-06 19:00:00,60,Running,13.0,500,175,'
            '10,20,20,30,20\n',
      });

      await WhoopImporter.importFiles([zip.path]);
      final ref = (await _whoopRefFor('2026-03-06'))!;
      expect(ref['zone13Min'], closeTo(30.0, 1e-6));
      expect(ref['zone45Min'], closeTo(30.0, 1e-6));
      expect(ref['workoutsZonesImported'], isTrue);
    });

    test('API pairs after-midnight activity to its cycle and skips unknown coverage', () {
      final batch = WhoopImporter.mapApiRecords(
        cycles: [
          for (final i in [1, 2])
            {
              'id': i, 'start': '2026-03-0${i + 4}T22:00:00Z',
              'end': '2026-03-0${i + 5}T23:00:00Z',
              'timezone_offset': '+01:00', 'score_state': 'SCORED',
              'score': {'strain': 8},
            },
        ],
        recoveries: const [], sleeps: const [],
        workouts: [
          {
            'start': '2026-03-06T22:15:00Z', 'timezone_offset': '+02:00',
            'score_state': 'SCORED', 'cycle_id': 1,
            'score': {'zone_duration': {
              'zone_one_milli': 60000, 'zone_two_milli': 0,
              'zone_three_milli': 0, 'zone_four_milli': 0, 'zone_five_milli': 0,
            }},
          },
          {
            'start': '2026-03-07T12:15:00Z', 'timezone_offset': '+02:00',
            'score_state': 'SCORED', 'score': {'zone_duration': {'zone_zero_milli': 60000}},
          },
        ],
      );
      expect(batch.days['2026-03-06']!['zone13Min'], 1);
      expect(batch.days['2026-03-07'], isNot(contains('workoutsZonesImported')));
    });

    test('API sync boundaries do not certify a partial cycle', () {
      final mapped = WhoopImporter.mapApiRecords(
        fromUtc: DateTime.utc(2026, 3, 6, 10),
        beforeUtc: DateTime.utc(2026, 3, 7, 10),
        cycles: [{
          'id': 1, 'start': '2026-03-05T22:00:00Z',
          'end': '2026-03-06T22:00:00Z', 'timezone_offset': '+01:00',
          'score_state': 'SCORED', 'score': {'strain': 10},
        }],
        recoveries: const [], sleeps: const [],
        workouts: [{
          'start': '2026-03-06T12:00:00Z', 'timezone_offset': '+01:00',
          'score_state': 'SCORED',
          'score': {'zone_durations': {
            'zone_one_milli': 60000, 'zone_two_milli': 0,
            'zone_three_milli': 0, 'zone_four_milli': 0, 'zone_five_milli': 0,
          }},
        }],
      );
      expect(mapped.workouts, hasLength(1));
      expect(mapped.days['2026-03-06'], isNot(contains('workoutsZonesImported')));
    });

    test('mapApiRecords extracts score.zone_durations when present without altering WhoopWorkoutRecord',
        () {
      final mapped = WhoopImporter.mapApiRecords(
        cycles: [
          {
            'id': 1,
            'user_id': 9,
            'start': '2026-03-05T22:00:00.000Z',
            'end': '2026-03-06T22:00:00.000Z',
            'timezone_offset': '+01:00',
            'score_state': 'SCORED',
            'score': {'strain': 11.5},
          },
          {
            'id': 2,
            'user_id': 9,
            'start': '2026-03-06T22:00:00.000Z',
            'end': '2026-03-07T22:00:00.000Z',
            'timezone_offset': '+01:00',
            'score_state': 'SCORED',
            'score': {'strain': 5.0},
          },
        ],
        recoveries: const [],
        sleeps: const [],
        workouts: [
          {
            'id': 'w1',
            'user_id': 9,
            'start': '2026-03-06T17:00:00.000Z',
            'end': '2026-03-06T17:45:00.000Z',
            'timezone_offset': '+01:00',
            'sport_name': 'Running',
            'score_state': 'SCORED',
            'score': {
              'strain': 11.0,
              'kilojoule': 1255.2,
              'max_heart_rate': 174,
              'zone_durations': {
                'zone_zero_milli': 60000,
                'zone_one_milli': 300000, // 5 min
                'zone_two_milli': 600000, // 10 min
                'zone_three_milli': 600000, // 10 min
                'zone_four_milli': 900000, // 15 min
                'zone_five_milli': 240000, // 4 min
              },
            },
          },
        ],
      );

      expect(mapped.days['2026-03-06']!['zone13Min'], closeTo(25.0, 1e-6));
      expect(mapped.days['2026-03-06']!['zone45Min'], closeTo(19.0, 1e-6));
      expect(mapped.days['2026-03-06']!['workoutsZonesImported'], isTrue);
      // Day with no workout gets 0.0 / 0.0 / true because workout zones were present.
      expect(mapped.days['2026-03-07']!['zone13Min'], 0.0);
      expect(mapped.days['2026-03-07']!['zone45Min'], 0.0);
      expect(mapped.days['2026-03-07']!['workoutsZonesImported'], isTrue);
    });
  });
}
