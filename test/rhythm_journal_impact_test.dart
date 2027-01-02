import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart'
    show kAlgoVersion;
import 'package:openstrap_edge/data/day_label.dart' show dayLabelBefore;
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/rhythm/journal_impact.dart';
import 'package:openstrap_edge/rhythm/sleep_journal_copy.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _jargon = RegExp(
  r'\b(Readiness|readiness|RMSSD|SDNN|TRIMP|baselines?|Baselines?|'
  r'z-scores?|percentiles?|Baevsky|Lipponen|Tarvainen|Keytel|Mifflin|'
  r'derived?|MET)\b',
);

void main() {
  test('pins delta=4, delta_pct=8 Recovery tag to +8% figure and +4 pts evidence without inventing q', () {
    final cards = impactCards(const {
      'insights': [
        {
          'tag': 'magnesium',
          'outcome': 'readiness',
          'outcome_label': 'Recovery',
          'delta': 4.0,
          'delta_pct': 8.0,
          'unit': '',
          'helped': true,
          'n_with': 6,
          'n_without': 18,
        },
      ],
      'numeric_insights': [],
    });

    expect(cards, hasLength(1));
    final card = cards.single;
    expect(card.behaviour, 'Magnesium');
    expect(card.dose, isFalse);
    expect(card.lines, hasLength(1));
    final line = card.lines.single;
    expect(line.outcome, 'Recovery');
    expect(line.figure, '+8%');
    expect(line.helped, isTrue);
    expect(line.evidence, '+4 pts · 6 days with vs 18 without');
    expect(line.confidence, isNull);

    // Without delta_pct, absolute delta uses points (never %!).
    final absOnly = impactCards(const {
      'insights': [
        {
          'tag': 'magnesium',
          'outcome': 'readiness',
          'outcome_label': 'Recovery',
          'delta': 4.0,
          'delta_pct': null,
          'unit': '',
          'helped': true,
          'n_with': 6,
          'n_without': 18,
        },
      ],
      'numeric_insights': [],
    });
    expect(absOnly.single.lines.single.figure, '+4 pts');
    expect(absOnly.single.lines.single.evidence, '6 days with vs 18 without');
  });

  test('improved lower RHR keeps negative direction sign while helped is true', () {
    final cards = impactCards(const {
      'insights': [
        {
          'tag': 'breathwork',
          'outcome': 'rhr',
          'outcome_label': 'Resting HR',
          'delta': -3.0,
          'delta_pct': -5.4,
          'unit': 'bpm',
          'helped': true,
          'n_with': 7,
          'n_without': 21,
        },
      ],
      'numeric_insights': [
        {
          'field': 'custom_stretching',
          'field_label': 'Evening stretch',
          'field_unit': '',
          'outcome': 'rhr',
          'outcome_label': 'Resting HR',
          'unit': 'bpm',
          'binary': true,
          'rho': null,
          'slope_per_unit': null,
          'rho_low': null,
          'rho_high': null,
          'delta': -2.5,
          'cohens_d': -0.71,
          'n_with': 9,
          'n_without': 15,
          'n': 24,
          'q': 0.03,
          'helped': true,
        },
        {
          'field': 'water_ml',
          'field_label': 'Water',
          'field_unit': 'ml',
          'outcome': 'rhr',
          'outcome_label': 'Resting HR',
          'unit': 'bpm',
          'binary': false,
          'rho': -0.46,
          'slope_per_unit': null,
          'rho_low': -0.72,
          'rho_high': -0.10,
          'delta': null,
          'cohens_d': null,
          'n_with': null,
          'n_without': null,
          'n': 20,
          'q': 0.04,
          'helped': true,
        },
      ],
    });

    expect(cards, hasLength(3));

    final tagLine = cards[0].lines.single;
    expect(tagLine.outcome, 'Resting HR');
    expect(tagLine.figure, '-5%');
    expect(tagLine.helped, isTrue);
    expect(tagLine.evidence, '-3 bpm · 7 days with vs 21 without');

    final habitLine = cards[1].lines.single;
    expect(cards[1].dose, isFalse);
    expect(habitLine.figure, '-2.5 bpm');
    expect(habitLine.helped, isTrue);
    expect(habitLine.evidence, '9 days with vs 15 without');
    expect(habitLine.confidence, 'Adjusted q = 0.03');

    final doseLine = cards[2].lines.single;
    expect(cards[2].dose, isTrue);
    expect(doseLine.figure, lowerWithMoreLabel);
    expect(doseLine.helped, isTrue);
    expect(doseLine.evidence, '20 days · rank correlation -0.46 (-0.72 to -0.10)');
    expect(doseLine.confidence, 'Adjusted q = 0.04');
  });

  test('supports numeric-only responses, binary habits with null rho, and dose rows with or without slope', () {
    final cards = impactCards(const {
      'insights': [],
      'numeric_insights': [
        {
          'field': 'custom_cold_plunge',
          'field_label': 'Cold plunge',
          'field_unit': '',
          'outcome': 'efficiency',
          'outcome_label': 'Sleep efficiency',
          'unit': '%',
          'binary': true,
          'rho': null,
          'slope_per_unit': null,
          'delta': 4.0,
          'cohens_d': 0.8,
          'n_with': 5,
          'n_without': 14,
          'n': 19,
          'q': 0.002,
          'helped': true,
        },
        {
          'field': 'alcohol_units',
          'field_label': 'Alcohol',
          'field_unit': 'units',
          'outcome': 'readiness',
          'outcome_label': 'Recovery',
          'unit': '',
          'binary': false,
          'rho': -0.58,
          'slope_per_unit': -6.0,
          'rho_low': -0.81,
          'rho_high': -0.22,
          'delta': null,
          'cohens_d': null,
          'n_with': null,
          'n_without': null,
          'n': 18,
          'q': 0.01,
          'helped': false,
        },
        {
          'field': 'alcohol_units',
          'field_label': 'Alcohol',
          'field_unit': 'units',
          'outcome': 'rmssd',
          'outcome_label': 'HRV',
          'unit': 'ms',
          'binary': false,
          'rho': -0.49,
          'slope_per_unit': null,
          'rho_low': null,
          'rho_high': null,
          'delta': null,
          'cohens_d': null,
          'n_with': null,
          'n_without': null,
          'n': 18,
          'q': null,
          'helped': false,
        },
        {
          'field': 'caffeine_last_min',
          'field_label': 'Last caffeine, clock time',
          'field_unit': 'min past midnight',
          'outcome': 'readiness',
          'outcome_label': 'Recovery',
          'unit': '',
          'binary': false,
          'rho': -0.44,
          'slope_per_unit': -0.05,
          'rho_low': -0.71,
          'rho_high': -0.09,
          'n': 16,
          'q': 0.04,
          'helped': false,
        },
      ],
    });

    expect(cards, hasLength(3));

    // Binary habit with null rho and efficiency percentage points.
    expect(cards[0].behaviour, 'Cold plunge');
    expect(cards[0].dose, isFalse);
    expect(cards[0].lines.single.figure, '+4 percentage pts');
    expect(cards[0].lines.single.evidence, '5 days with vs 14 without');
    expect(cards[0].lines.single.confidence, 'Adjusted q < 0.01');

    // Grouped dose card preserves ordering across outcomes and handles null slope.
    expect(cards[1].behaviour, 'Alcohol');
    expect(cards[1].dose, isTrue);
    expect(cards[1].lines, hasLength(2));
    expect(cards[1].lines[0].outcome, 'Recovery');
    expect(cards[1].lines[0].figure, '-6 pts / unit');
    expect(cards[1].lines[0].helped, isFalse);
    expect(cards[1].lines[0].confidence, 'Adjusted q = 0.01');
    expect(cards[1].lines[1].outcome, 'HRV');
    expect(cards[1].lines[1].figure, lowerWithMoreLabel);
    expect(cards[1].lines[1].evidence, '18 days · rank correlation -0.49');
    expect(cards[1].lines[1].confidence, isNull);

    // Caffeine last-cup scales per hour later and carries its caveat.
    expect(cards[2].behaviour, 'Last caffeine, clock time');
    expect(cards[2].dose, isTrue);
    expect(cards[2].lines.single.figure, '-3 pts / hour later');
    expect(cards[2].lines.single.evidence, contains(caffeineTimingCaveat));
  });

  test('groups by (source, id), ignores unknown keys, and drops malformed rows without losing siblings', () {
    final cards = impactCards(<String, dynamic>{
      'unknown_top_level': {'foo': 'bar'},
      'insights': [
        'not-a-map',
        const {'tag': '', 'outcome': 'readiness', 'delta_pct': 5, 'helped': true},
        const {'tag': 'late_meal', 'outcome': 'readiness', 'delta_pct': double.nan, 'helped': true},
        const {'tag': 'late_meal', 'outcome': 'readiness', 'delta_pct': -7.0, 'helped': 'no'},
        const {
          'tag': 'alcohol',
          'outcome': 'readiness',
          'outcome_label': 'Readiness', // must normalize away banned jargon
          'delta': -5.0,
          'delta_pct': -9.0,
          'unit': '',
          'helped': false,
          'n_with': 4,
          'n_without': 16,
          'extra_unknown_key': 999,
        },
      ],
      'numeric_insights': [
        42,
        const {
          'field': 'alcohol',
          'outcome': 'rhr',
          'binary': false,
          'rho': double.infinity,
          'helped': false,
        },
        const {
          'field': 'alcohol',
          'field_label': 'Alcohol',
          'field_unit': 'units',
          'outcome': 'rhr',
          'outcome_label': 'Resting HR',
          'unit': 'bpm',
          'binary': false,
          'rho': 0.52,
          'slope_per_unit': 2.0,
          'n': 15,
          'q': double.nan,
          'helped': false,
          'extra_key': true,
        },
      ],
    });

    // Same id 'alcohol' across tag and dose sources remains two distinct cards.
    expect(cards, hasLength(2));
    expect(cards[0].behaviour, 'Alcohol');
    expect(cards[0].dose, isFalse);
    expect(cards[0].lines.single.outcome, 'Recovery');
    expect(cards[0].lines.single.figure, '-9%');

    expect(cards[1].behaviour, 'Alcohol');
    expect(cards[1].dose, isTrue);
    expect(cards[1].lines.single.figure, '+2 bpm / unit');
    expect(cards[1].lines.single.confidence, isNull);

    // Audit every produced string against the jargon guard.
    for (final card in cards) {
      expect(_jargon.hasMatch(card.behaviour), isFalse);
      for (final line in card.lines) {
        expect(_jargon.hasMatch(line.outcome), isFalse);
        expect(_jargon.hasMatch(line.figure), isFalse);
        if (line.evidence != null) {
          expect(_jargon.hasMatch(line.evidence!), isFalse);
        }
        if (line.confidence != null) {
          expect(_jargon.hasMatch(line.confidence!), isFalse);
        }
      }
    }
  });

  test('distinguishes empty results from failed reads', () async {
    expect(impactCards(const {}), isEmpty);
    expect(
      impactCards(const {'insights': [], 'numeric_insights': []}),
      isEmpty,
    );

    final emptyState = await loadJournalImpact(
      () async => const {'insights': [], 'numeric_insights': []},
      whoopFallback: false,
    );
    expect(emptyState, isA<JournalImpactLoaded>());
    expect((emptyState as JournalImpactLoaded).isEmpty, isTrue);

    final failedState = await loadJournalImpact(
      () async => throw StateError('sqlite busy'),
    );
    expect(failedState, isA<JournalImpactFailed>());
  });

  group('WHOOP-only journal insights fallback', () {
    const anchorDay = '2026-04-15';
    late Directory tmpDir;

    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });

    setUp(() async {
      ResetGate.resetForTest();
      tmpDir = Directory.systemTemp.createTempSync('rhythm_journal_impact_');
      await LocalDb.close();
      LocalDb.dbName = p.join(tmpDir.path, 'journal_impact_test.db');
      await LocalDb.instance;
    });

    tearDown(() async {
      ResetGate.resetForTest();
      await LocalDb.close();
      try {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<void> seedWhoopAlcoholPattern({int totalDays = 24}) async {
      final guard = (
        generation: ResetGate.generation,
        identity: await LocalDb.storeIdentity(),
      );
      final refRows = <Map<String, Object?>>[];
      // Even-indexed journal days carry lag-1 'alcohol' -> next morning (d+1)
      // shows markedly lower Recovery, lower HRV, higher RHR, lower efficiency.
      for (var i = 1; i <= totalDays; i++) {
        final evening = dayLabelBefore(anchorDay, totalDays - i + 1)!;
        final morning = dayLabelBefore(anchorDay, totalDays - i)!;
        final drank = i.isEven;
        await LocalDb.putJournal(
          evening,
          jsonEncode(drank ? const ['alcohol'] : const <String>[]),
          '',
        );
        refRows.add({
          'date': morning,
          'json': jsonEncode({
            'recovery': drank ? 38.0 + (i % 4) : 82.0 + (i % 4),
            'rmssd': drank ? 42.0 + (i % 3) : 78.0 + (i % 3),
            'rhr': drank ? 64.0 + (i % 2) : 52.0 + (i % 2),
            'effPct': drank ? 80.0 + (i % 2) : 94.0 + (i % 2),
          }),
          'channel': 'zip',
          'updated_at': 1700000000000,
        });
      }
      await LocalDb.putRymeWhoopRef(refRows, guard: guard);
    }

    test('computes BH-corrected lag-1 WHOOP insights when native insights are empty', () async {
      await seedWhoopAlcoholPattern();

      final state = await loadJournalImpact(
        () async => const {'insights': [], 'numeric_insights': []},
        today: anchorDay,
      );
      expect(state, isA<JournalImpactLoaded>());
      final cards = (state as JournalImpactLoaded).cards;
      expect(cards, isNotEmpty);

      final alcohol = cards.singleWhere((c) => c.behaviour == 'Alcohol');
      expect(alcohol.dose, isFalse);
      final recovery = alcohol.lines.singleWhere((l) => l.outcome == 'Recovery');
      expect(recovery.helped, isFalse);
      expect(recovery.figure.startsWith('-'), isTrue);
      expect(recovery.evidence, contains(fromWhoopHistory));
      expect(recovery.confidence, isNotNull);

      final rhr = alcohol.lines.singleWhere((l) => l.outcome == 'Resting HR');
      expect(rhr.helped, isFalse);
      expect(rhr.figure.startsWith('+'), isTrue);
      expect(rhr.evidence, contains(fromWhoopHistory));

      // Every generated string and the new copy constant must stay jargon-free.
      expect(allSleepJournalCopyStrings, contains(fromWhoopHistory));
      expect(_jargon.hasMatch(fromWhoopHistory), isFalse);
      for (final card in cards) {
        expect(_jargon.hasMatch(card.behaviour), isFalse);
        for (final line in card.lines) {
          expect(_jargon.hasMatch(line.outcome), isFalse);
          expect(_jargon.hasMatch(line.figure), isFalse);
          if (line.evidence != null) {
            expect(_jargon.hasMatch(line.evidence!), isFalse);
          }
          if (line.confidence != null) {
            expect(_jargon.hasMatch(line.confidence!), isFalse);
          }
        }
      }
    });

    test('includes the first evening and excludes past and future outcomes', () async {
      final refs = <Map<String, Object?>>[];
      for (final i in [...List.generate(25, (i) => 365 - i), -1]) {
        final evening = dayLabelBefore(anchorDay, i + 1)!;
        final morning = dayLabelBefore(anchorDay, i)!;
        await LocalDb.putJournal(evening, jsonEncode(i.isEven ? ['alcohol'] : []), '');
        refs.add({'date': morning, 'channel': 'zip',
          'json': jsonEncode({'recovery': i.isEven ? 39 : 84})});
      }
      await LocalDb.putRymeWhoopRef(refs, guard: (
        generation: ResetGate.generation, identity: await LocalDb.storeIdentity(),
      ));
      final state = await loadJournalImpact(() async => {}, today: anchorDay);
      final result = state as JournalImpactLoaded;
      expect(result.imported, isTrue);
      expect(result.cards.single.lines.single.evidence, contains('12 days with vs 12 without'));
    });

    test('native insights ALWAYS win when present, even with WHOOP history on disk', () async {
      await seedWhoopAlcoholPattern();

      final state = await loadJournalImpact(
        () async => const {
          'insights': [
            {
              'tag': 'magnesium',
              'outcome': 'readiness',
              'outcome_label': 'Recovery',
              'delta': 5.0,
              'delta_pct': 9.0,
              'unit': '',
              'helped': true,
              'n_with': 6,
              'n_without': 18,
            },
          ],
          'numeric_insights': [],
        },
        today: anchorDay,
      );
      expect(state, isA<JournalImpactLoaded>());
      final cards = (state as JournalImpactLoaded).cards;
      expect(cards, hasLength(1));
      expect(cards.single.behaviour, 'Magnesium');
      expect(cards.single.lines.single.evidence, isNot(contains(fromWhoopHistory)));
    });

    test('never mixes native metric_series values into WHOOP-only fallback correlations', () async {
      // Populate 24 journal days + 24 NATIVE metric_series days with a huge
      // alcohol effect, and ZERO ryme_whoop_ref rows -> fallback must stay empty!
      for (var i = 1; i <= 24; i++) {
        final evening = dayLabelBefore(anchorDay, 24 - i + 1)!;
        final morning = dayLabelBefore(anchorDay, 24 - i)!;
        final drank = i.isEven;
        await LocalDb.putJournal(
          evening,
          jsonEncode(drank ? const ['alcohol'] : const <String>[]),
          '',
        );
        await LocalDb.putDayResult(
          dayId: morning,
          algoVersion: kAlgoVersion,
          payloadJson: jsonEncode({'date': morning, 'scalars': {'readiness': drank ? 30.0 : 85.0}}),
          windowJson: '{}',
          finalized: true,
          rhr: drank ? 65.0 : 50.0,
          readiness: drank ? 30.0 : 85.0,
          source: 'band',
          deviceFamily: 'gen4',
          coverageDevices: '',
          series: {
            'readiness': drank ? 30.0 : 85.0,
            'rmssd': drank ? 35.0 : 80.0,
            'rhr': drank ? 65.0 : 50.0,
            'efficiency': drank ? 78.0 : 95.0,
          },
        );
      }

      final emptyWhenNoWhoopRef = await loadJournalImpact(
        () async => const {'insights': [], 'numeric_insights': []},
        today: anchorDay,
      );
      expect(emptyWhenNoWhoopRef, isA<JournalImpactLoaded>());
      expect((emptyWhenNoWhoopRef as JournalImpactLoaded).isEmpty, isTrue);

      // Even if 10 WHOOP ref rows carry flat outcomes (no effect) while 14 other
      // days carry huge native metric_series swings, native rows must NOT leak
      // into the WHOOP correlation.
      final guard = (
        generation: ResetGate.generation,
        identity: await LocalDb.storeIdentity(),
      );
      await LocalDb.putRymeWhoopRef(
        [
          for (var i = 1; i <= 10; i++)
            {
              'date': dayLabelBefore(anchorDay, 24 - i)!,
              'json': jsonEncode({
                'recovery': 70.0,
                'rmssd': 60.0,
                'rhr': 56.0,
                'effPct': 90.0,
              }),
              'channel': 'zip',
              'updated_at': 1700000000000,
            },
        ],
        guard: guard,
      );
      final stillEmpty = await loadJournalImpact(
        () async => const {'insights': [], 'numeric_insights': []},
        today: anchorDay,
      );
      expect(stillEmpty, isA<JournalImpactLoaded>());
      expect((stillEmpty as JournalImpactLoaded).isEmpty, isTrue);
    });

    test('returns empty state when fewer than 4 journal days exist', () async {
      final guard = (
        generation: ResetGate.generation,
        identity: await LocalDb.storeIdentity(),
      );
      for (var i = 1; i <= 3; i++) {
        final evening = dayLabelBefore(anchorDay, 4 - i)!;
        await LocalDb.putJournal(
          evening,
          jsonEncode(i.isEven ? const ['alcohol'] : const <String>[]),
          '',
        );
      }
      await LocalDb.putRymeWhoopRef(
        [
          for (var i = 0; i < 20; i++)
            {
              'date': dayLabelBefore(anchorDay, i)!,
              'json': jsonEncode({
                'recovery': i.isEven ? 40.0 : 85.0,
                'rmssd': i.isEven ? 40.0 : 80.0,
                'rhr': i.isEven ? 64.0 : 52.0,
                'effPct': i.isEven ? 80.0 : 94.0,
              }),
              'channel': 'zip',
              'updated_at': 1700000000000,
            },
        ],
        guard: guard,
      );

      final state = await loadJournalImpact(
        () async => const {'insights': [], 'numeric_insights': []},
        today: anchorDay,
      );
      expect(state, isA<JournalImpactLoaded>());
      expect((state as JournalImpactLoaded).isEmpty, isTrue);
    });

    test('read failure still returns JournalImpactFailed even with WHOOP fallback enabled', () async {
      await seedWhoopAlcoholPattern();
      final failed = await loadJournalImpact(
        () async => throw StateError('db locked'),
        today: anchorDay,
      );
      expect(failed, isA<JournalImpactFailed>());
    });
  });
}
