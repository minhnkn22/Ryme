// whoop_import.dart — import a WHOOP data export (BETA).
//
// WHOOP's official "My Data" export is a set of DERIVED CSVs — there is no raw
// 1 Hz — so (unlike the NOOP raw import) this maps to derived-snapshot days, the
// same shape as the cloud import. We recognise the file by its header columns:
//   • physiological_cycles.csv / sleeps.csv → per-day recovery / sleep / strain
//   • workouts.csv → sessions (+ HR Zone 1–5 minutes in ryme_whoop_ref)
//   • journal_entries.csv → per-day journal tags & notes (including control days)
//
// Robust to column add/reorder: every field is read BY HEADER NAME (with a few
// known aliases), never by fixed position. Lenient timestamp parsing. Days are
// labelled by the WAKE-onset local date (a night's recovery attributes to the day
// you wake into — our day model). Marked BETA; values are WHOOP's own numbers.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:openstrap_analytics/onehz.dart' as ana;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart' show DatabaseException;

import '../compute/derivation_engine.dart' show kAlgoVersion, DerivationEngine;
import '../compute/profile.dart';
import '../compute/substrate.dart' show localDateLabel;
import '../data/db.dart';
import '../data/series_codec.dart';
import '../data/storage_operation.dart';
import '../health/health_export.dart';
import '../sync/reset_gate.dart';
import 'import_container.dart';
import 'journal_csv_import.dart'
    show kMaxNoteChars, kMaxTagChars, kMaxTagsPerDay, parseCsv;

/// A single workout record ready for [WhoopImporter.importRecords].
typedef WhoopWorkoutRecord = ({
  int start,
  int? end,
  String sport,
  double? kcal,
  double? strain,
  int? maxHr,
});

/// Outcome of mapping raw WHOOP Developer API v2 JSON collections into
/// importer-ready day field maps and workout records.
typedef WhoopApiMappedBatch = ({
  Map<String, Map<String, dynamic>> days,
  List<WhoopWorkoutRecord> workouts,
  String? userId,
  bool multipleAccounts,
  DateTime? earliestPendingUtc,
});

class WhoopImportResult {
  final int days;
  final int workouts;

  /// Days present in the export that were NOT written because the device
  /// already holds a REAL (1 Hz-derived) day for that date. Vendor snapshots
  /// never replace measured data — see [WhoopImporter._buildAndWriteDay].
  final int skippedExistingDays;

  /// The picked files (full paths, as handed to the importer) it read nothing
  /// from: empty, or no column it knows. A picked archive counts only when none
  /// of its CSVs was read. The rest of the batch can still have been recognised.
  final List<String> unrecognisedFiles;

  /// Picked files that could not be opened at all (a database, binary junk,
  /// an archive that would not unpack), each with why. The rest of the batch
  /// was still read: one bad pick used to fail every file alongside it.
  final Map<String, Object> failedFiles;

  /// The cross-day rollup after the rows landed threw. The rows are in, and
  /// no file is to blame for it, so it is not a file's error.
  final Object? finalizeError;

  /// Distinct calendar days imported from `journal_entries.csv` (including
  /// control days where all questions were answered false).
  final int journalDays;

  WhoopImportResult(
    this.days,
    this.workouts, [
    this.skippedExistingDays = 0,
    this.unrecognisedFiles = const [],
    this.failedFiles = const {},
    this.finalizeError,
    this.journalDays = 0,
  ]);
}

/// Thrown when a vendor import wrote some rows before failing.
class WhoopPartialImportException implements Exception {
  final Object cause;
  final WhoopImportResult partial;
  const WhoopPartialImportException(this.cause, this.partial);

  @override
  String toString() => '$cause';
}

/// One CSV row, addressed BY HEADER NAME. Also exposes WHICH header matched, so
/// unit-bearing columns ("… (cal)" vs "… (kJ)") can be interpreted from their
/// declared unit instead of guessed from the magnitude of the number.
class _Row {
  final Map<String, int> col;
  final List<String> f;
  const _Row(this.col, this.f);

  String get(List<String> names) => _pick(names).$2;

  /// The header name that matched (lower-cased), or '' if none did.
  String header(List<String> names) => _pick(names).$1;

  // First listed column with a non-blank cell; a blank cell falls through to
  // the next alias. All blank -> the first column that exists, empty value.
  (String, String) _pick(List<String> names) {
    String? first;
    for (final n in names) {
      final i = col[n];
      if (i == null || i >= f.length) continue;
      final v = f[i].trim();
      if (v.isNotEmpty) return (n, v);
      first ??= n;
    }
    return (first ?? '', '');
  }
}

const String _kDeletedWorkoutsPref = 'whoop_import_deleted_workouts';

class WhoopImporter {
  /// Every imported workout's session id starts with this, followed by its
  /// start epoch — the same CSV row always lands on the same id. A row first
  /// imported before the export's zone column was honoured keeps the id of
  /// the instant it was read at then, after its window is corrected.
  static const String workoutIdPrefix = 'whoop_';

  /// Imported workout ids the user has DELETED here. The export still has
  /// them, so without this list the next import would bring each one back.
  static Future<Set<String>> deletedWorkoutIds() async {
    final prefs = await SharedPreferences.getInstance();
    return {...(prefs.getStringList(_kDeletedWorkoutsPref) ?? const [])};
  }

  // Serialized: each write replaces the whole list, so two overlapping calls
  // would each drop the other's id.
  static Future<void> _deletedWrites = Future.value();

  /// [startTs] is the row's start as stored. A row an earlier re-import moved
  /// onto its right instant kept its old id, and once the phone's zone matches
  /// the export's the import computes the id from that instant instead, so
  /// both go on the list.
  static Future<void> rememberDeletedWorkout(String id, {int? startTs}) =>
      _deletedWrites = _deletedWrites.catchError((_) {}).then((_) async {
        final prefs = await SharedPreferences.getInstance();
        final set = await deletedWorkoutIds();
        final add = {
          id,
          if (startTs != null) '$workoutIdPrefix$startTs',
        }.difference(set);
        if (add.isEmpty) return;
        await prefs.setStringList(_kDeletedWorkoutsPref, [...set, ...add]);
      });

  /// Column aliases for the energy field. The unit is read from whichever of
  /// these actually matched — never inferred from the value (see [_kcal]).
  static const List<String> _energyCols = [
    'energy burned (cal)',
    'energy burned (kcal)',
    'energy burned (kilocalories)',
    'energy burned (kj)',
    'energy burned (kilojoules)',
    'energy burned (kilojoule)',
    'energy burned',
  ];

  // French export headers for fields this importer already reads. Keep the
  // unit on the canonical energy header for _kcal.
  static const _frenchHeaders = {
    'heure de début du cycle': 'cycle start time',
    'heure de fin du cycle': 'cycle end time',
    'fuseau horaire du cycle': 'cycle timezone',
    'score de récupération %': 'recovery score %',
    'fréquence cardiaque au repos (bpm)': 'resting heart rate (bpm)',
    'variabilité de la fréquence cardiaque (ms)': 'heart rate variability (ms)',
    'température cutanée (celsius)': 'skin temp (celsius)',
    "niveau d'oxygène %": 'blood oxygen %',
    'effort du jour': 'day strain',
    'dépense énergétique (cal.)': 'energy burned (cal)',
    'fc max. (bpm)': 'max hr (bpm)',
    'premiers signes de sommeil': 'sleep onset',
    'premiers signes de réveil': 'wake onset',
    'fréquence respiratoire (tr/min)': 'respiratory rate (rpm)',
    'durée du sommeil (min)': 'asleep duration (min)',
    'temps passé au lit (min)': 'in bed duration (min)',
    'durée du sommeil léger (min)': 'light sleep duration (min)',
    'durée du sommeil profond (min)': 'deep (sws) duration (min)',
    'durée du sommeil paradoxal (min)': 'rem duration (min)',
    "temps d'éveil (min)": 'awake duration (min)',
    'efficacité du sommeil %': 'sleep efficiency %',
    'performance sommeil %': 'sleep performance %',
    'régularité du sommeil %': 'sleep consistency %',
    'besoins en sommeil (min)': 'sleep need (min)',
    'dette de sommeil (min)': 'sleep debt (min)',
    'sieste': 'nap',
    "heure de début de l'entraînement": 'workout start time',
    "heure de fin de l'entraînement": 'workout end time',
    'durée (min)': 'duration (min)',
    "nom de l'activité": 'activity name',
    'effort activité': 'activity strain',
    'zone fc 1 %': 'hr zone 1 %',
    'zone fc 2 %': 'hr zone 2 %',
    'zone fc 3 %': 'hr zone 3 %',
    'zone fc 4 %': 'hr zone 4 %',
    'zone fc 5 %': 'hr zone 5 %',
    'texte de la question': 'question text',
    'a répondu oui': 'answered yes',
  };

  static const List<List<String>> _hrZoneCols = [
    ['hr zone 1 %', 'hr zone 1 (%)'],
    ['hr zone 2 %', 'hr zone 2 (%)'],
    ['hr zone 3 %', 'hr zone 3 (%)'],
    ['hr zone 4 %', 'hr zone 4 (%)'],
    ['hr zone 5 %', 'hr zone 5 (%)'],
  ];

  static const Map<String, String> _whoopJournalTags = {
    'have any alcoholic drinks': 'alcohol',
    'consumed alcohol': 'alcohol',
    'drank alcohol': 'alcohol',
    'consumed caffeine': 'caffeine',
    'had caffeine': 'caffeine',
    'ate food close to bedtime': 'late meal',
    'ate a late meal': 'late meal',
    'late meal': 'late meal',
    'read (non-screened device) while in bed': 'read_in_bed',
    'read while in bed': 'read_in_bed',
    'viewed a screened device while in bed': 'screens late',
    'used a screened device in bed': 'screens late',
    'screen time before bed': 'screens late',
    'wore blue-light blocking glasses': 'blue_light_glasses',
    'wore blue light blocking glasses': 'blue_light_glasses',
    'slept in a dark room': 'dark_room',
    'slept in a cool room': 'cool_room',
    'slept in your own bed': 'own_bed',
    'followed an intermittent fasting diet': 'intermittent_fasting',
    'intermittent fasting': 'intermittent_fasting',
    'followed a ketogenic diet': 'keto',
    'ketogenic diet': 'keto',
    'followed a vegetarian diet': 'vegetarian',
    'followed a vegan diet': 'vegan',
    'followed a paleo diet': 'paleo',
    'followed a plant-based diet': 'plant_based',
    'used marijuana': 'cannabis',
    'consumed cannabis': 'cannabis',
    'cannabis': 'cannabis',
    'took a magnesium supplement': 'magnesium',
    'took magnesium': 'magnesium',
    'magnesium': 'magnesium',
    'took ashwaganda': 'ashwagandha',
    'took ashwagandha': 'ashwagandha',
    'ashwaganda': 'ashwagandha',
    'ashwagandha': 'ashwagandha',
    'shared your bed': 'shared_bed',
    'shared bed': 'shared_bed',
    'slept with a pet': 'pet_in_bed',
    'shared bed with a pet': 'pet_in_bed',
    'wore a sleep mask': 'sleep_mask',
    'sleep mask': 'sleep_mask',
    'wore earplugs': 'earplugs',
    'wore ear plugs': 'earplugs',
    'wore mouth tape': 'mouth_tape',
    'mouth taped': 'mouth_tape',
    'used a sound machine': 'sound_machine',
    'used white noise': 'sound_machine',
    'took melatonin': 'melatonin',
    'melatonin': 'melatonin',
    'hydrated': 'hydrated',
    'sufficiently hydrated': 'hydrated',
    'stayed hydrated': 'hydrated',
    'experienced high stress': 'stress',
    'high stress': 'stress',
    'felt stressed': 'stress',
    'stretching': 'stretching',
    'stretched': 'stretching',
    'sauna': 'sauna',
    'used a sauna': 'sauna',
    'ice bath': 'cold plunge',
    'cold plunge': 'cold plunge',
    'took an ice bath': 'cold plunge',
    'took a cold plunge': 'cold plunge',
    'took a cold shower': 'cold_shower',
    'took creatine': 'creatine',
    'creatine': 'creatine',
    'masturbated': 'masturbated',
    'had sex': 'sex',
    'sexual activity': 'sex',
    'meditated': 'meditation',
    'meditation': 'meditation',
    'practiced breathwork': 'breathwork',
    'breathwork': 'breathwork',
    'took vitamin d': 'vitamin_d',
    'took a vitamin d supplement': 'vitamin_d',
    'took zinc': 'zinc',
    'took a zinc supplement': 'zinc',
    'took fish oil': 'omega_3',
    'took omega-3': 'omega_3',
    'took omega 3': 'omega_3',
    'took electrolytes': 'electrolytes',
    'consumed electrolytes': 'electrolytes',
    'took cbd': 'cbd',
    'used cbd': 'cbd',
    'took a multivitamin': 'multivitamin',
    'took probiotics': 'probiotics',
    'took a probiotic': 'probiotics',
    'worked out late': 'late_workout',
    'exercised late': 'late_workout',
    'worked out': 'workout',
    'exercised': 'workout',
    'traveled': 'travel',
    'travelled': 'travel',
    'traveled on a plane': 'travel',
    'felt sick': 'sick',
    'sick': 'sick',
    'illness': 'sick',
    'napped': 'nap',
    'took a nap': 'nap',
    'spent time outdoors': 'sunlight',
    'got morning sunlight': 'sunlight',
    'received a massage': 'massage',
    'massage': 'massage',
    'foam rolled': 'foam_rolling',
    'foam rolling': 'foam_rolling',
    'used percussion therapy': 'percussion_therapy',
    'theragun': 'percussion_therapy',
    'snored': 'snoring',
    'had nicotine': 'nicotine',
    'used nicotine': 'nicotine',
    'consumed added sugar': 'added_sugar',
    'ate added sugar': 'added_sugar',
    'consumed dairy': 'dairy',
    'ate dairy': 'dairy',
    'consumed gluten': 'gluten',
    'ate gluten': 'gluten',
  };

  /// Maps a WHOOP journal `Question text` value to a concise canonical tag
  /// (≤ [kMaxTagChars] chars). Known standard WHOOP questions map to short
  /// canonical tags; any other non-empty question deterministically normalizes
  /// to clean `snake_case`. Returns null when no usable text remains.
  @visibleForTesting
  static String? normalizeJournalTag(String questionText) {
    final trimmed = questionText.trim();
    if (trimmed.isEmpty) return null;
    final key = trimmed
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r'[?؟]+$'), '')
        .trim();
    if (key.isEmpty) return null;
    final mapped = _whoopJournalTags[key];
    if (mapped != null) return mapped;

    // Unknown question: strip parentheticals, collapse punctuation/spaces to
    // clean snake_case, and cap at kMaxTagChars without trailing underscores.
    var slug = key
        .replaceAll(RegExp(r'\([^)]*\)'), ' ')
        .replaceAll(RegExp(r"['’]"), '')
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (slug.isEmpty) return null;
    if (slug.length > kMaxTagChars) {
      slug = slug.substring(0, kMaxTagChars).replaceAll(RegExp(r'_+$'), '');
    }
    return slug.isEmpty ? null : slug;
  }

  /// Import one or more WHOOP export CSVs. Derived snapshots only. Pass [engine]
  /// + [profile] to run the cross-day rollup / baseline refresh once at the end.
  static Future<WhoopImportResult> importFiles(
    List<String> paths, {
    DerivationEngine? engine,
    Profile? profile,
    void Function(int done)? onProgress,
    int? resetGeneration,
  }) {
    // [resetGeneration] is [ResetGate.generation] as read before the FIRST
    // file of the caller's selection, so a reset that finished while an
    // earlier file was read stops this batch too.
    final gen = resetGeneration ?? ResetGate.generation;
    final acceptedBeforeReset = !ResetGate.active;
    return withStorageOperation(() async {
      if (!acceptedBeforeReset || ResetGate.changedSince(gen)) {
        throw StateError('The import was cancelled because app data was reset.');
      }
      final guard = (
        generation: gen,
        identity: await LocalDb.storeIdentity(),
      );
      return _importFiles(
        paths,
        engine: engine,
        profile: profile,
        onProgress: onProgress,
        guard: guard,
      );
    });
  }

  /// Import pre-mapped WHOOP days and workouts (used by the WHOOP Developer
  /// API v2 client). Shares the same storage lock, measured-day guard,
  /// reference table writer, workout deduplicator and rollup seam as ZIP
  /// imports.
  static Future<WhoopImportResult> importRecords({
    required Map<String, Map<String, dynamic>> days,
    required List<WhoopWorkoutRecord> workouts,
    required String channel,
    required RymeWriteGuard guard,
    required bool Function() stillConnected,
    DerivationEngine? engine,
    Profile? profile,
    void Function(int done)? onProgress,
  }) {
    return withStorageOperation(() async {
      await _assertRecordImportGates(guard, stillConnected);
      // Same hard rule as ZIP imports: a failed raw-day lookup must abort so
      // raw-bearing days are never finalized.
      final rawDays = (await LocalDb.decodedRecTsMaxByDay()).keys.toSet();
      // Fail closed on unreadable deletion history so deleted workouts can
      // never be resurrected silently.
      final deletedWorkouts = await deletedWorkoutIds();

      var writtenDays = 0;
      var writtenWorkouts = 0;
      var skippedDays = 0;

      try {
        for (final workout in workouts) {
          await _assertRecordImportGates(guard, stillConnected);
          if (await _putWorkout(workout, deletedWorkouts)) {
            writtenWorkouts++;
          }
        }
        final sortedDates = days.keys.toList()..sort();
        for (final date in sortedDates) {
          await _assertRecordImportGates(guard, stillConnected);
          final fields = days[date]!;
          switch (await _buildAndWriteDay(
            date,
            fields,
            rawDays,
            channel: channel,
            guard: guard,
          )) {
            case _DayWrite.written:
              writtenDays++;
              onProgress?.call(writtenDays);
            case _DayWrite.keptExisting:
              skippedDays++;
            case _DayWrite.unusable:
              break;
          }
        }
      } catch (e) {
        if (writtenDays > 0 || writtenWorkouts > 0 || skippedDays > 0) {
          throw WhoopPartialImportException(
            e,
            WhoopImportResult(writtenDays, writtenWorkouts, skippedDays),
          );
        }
        rethrow;
      }

      Object? finalizeError;
      if (engine != null && profile != null) {
        await _assertRecordImportGates(guard, stillConnected);
        try {
          await engine.finalizeImport(profile);
        } catch (e) {
          finalizeError = e;
        }
      }

      return WhoopImportResult(
        writtenDays,
        writtenWorkouts,
        skippedDays,
        const [],
        const {},
        finalizeError,
      );
    });
  }

  static Future<void> _assertRecordImportGates(
    RymeWriteGuard guard,
    bool Function() stillConnected,
  ) async {
    _stopIfReset(guard.generation);
    if (await LocalDb.storeIdentity() != guard.identity) {
      throw StateError('The import was cancelled because app data changed.');
    }
    if (!stillConnected()) {
      throw StateError('WHOOP was disconnected before the sync finished.');
    }
  }

  static Future<WhoopImportResult> _importFiles(
    List<String> paths, {
    DerivationEngine? engine,
    Profile? profile,
    void Function(int done)? onProgress,
    required RymeWriteGuard guard,
  }) async {
    var days = 0, workouts = 0, skipped = 0;
    // Day labels that still have raw 1 Hz substrate on device. An imported
    // snapshot for one of these must NEVER be finalized — finalizing locks the
    // day out of DerivationEngine forever, so the real signal could never
    // replace WHOOP's numbers.
    // A failed lookup must abort the import: an empty set would finalize every
    // day, including ones with raw still on device.
    final rawDays = (await LocalDb.decodedRecTsMaxByDay()).keys.toSet();
    // WHOOP's own "My Data" export arrives as a ZIP of CSVs, and users pick the
    // ZIP — its bytes hit `utf8.decoder` and threw "Unexpected extension byte
    // (at offset 10)" (issue #199). Unwrap it first; anything we can't parse
    // throws an actionable [ImportFormatException] instead.
    // A pick that cannot be opened is named with its reason and the rest
    // still read. Only when NONE opened is it the batch's error.
    final failed = <String, Object>{};
    final resolved =
        await resolveImportCsvPaths(paths, flavor: 'WHOOP', failures: failed);
    if (paths.isNotEmpty && failed.length == paths.length) {
      await resolved.dispose();
      // One pick: its own error is the answer. Several: each keeps its own.
      if (paths.length == 1) throw failed[paths.first]!;
      return WhoopImportResult(0, 0, 0, const [], failed);
    }
    try {
      WhoopImportResult r;
      try {
        r = await _importResolvedCsvs(
          resolved.paths,
          origins: resolved.origin,
          rawDays: rawDays,
          onProgress: onProgress,
          guard: guard,
          days: days,
          workouts: workouts,
          skipped: skipped,
        );
      } on ImportFormatException {
        // Nothing readable was recognised. With other picks already failed,
        // each is named on its own line rather than all under this message.
        if (failed.isEmpty) rethrow;
        r = WhoopImportResult(0, 0, 0, resolved.paths);
      }
      // Its own error: the rows above are in, and a rollup that throws is not
      // a reason to call every file unreadable.
      Object? finalizeError;
      if (engine != null && profile != null) {
        try {
          _stopIfReset(guard.generation);
          await engine.finalizeImport(profile);
        } catch (e) {
          finalizeError = e;
        }
      }
      // A file that failed while being processed is named against the pick it
      // came from, beside the picks that could not be opened at all.
      for (final e in r.failedFiles.entries) {
        failed.putIfAbsent(resolved.origin[e.key] ?? e.key, () => e.value);
      }
      // Back to what the user picked: a file is unread only when nothing was
      // read from any CSV it resolved to (an archive can be partly supported).
      final bad = r.unrecognisedFiles.toSet();
      final partsOf = <String, List<String>>{};
      for (final rp in resolved.paths) {
        (partsOf[resolved.origin[rp] ?? rp] ??= []).add(rp);
      }
      return WhoopImportResult(
        r.days,
        r.workouts,
        r.skippedExistingDays,
        [
          for (final e in partsOf.entries)
            if (e.value.every(bad.contains)) e.key,
        ],
        failed,
        finalizeError,
        r.journalDays,
      );
    } finally {
      // Anything unpacked from an archive is ours to clean up, success or not.
      await resolved.dispose();
    }
  }

  // The read-only comparison and import must agree about local wake dates,
  // naps, French headers and columns split across the two daily CSVs.
  static Map<String, int> _columns(List<String> header) {
    final col = <String, int>{
      for (var i = 0; i < header.length; i++) header[i].trim().toLowerCase(): i
    };
    for (final entry in col.entries.toList()) {
      // French typography: a no-break space before '%' and a curly
      // apostrophe would otherwise drop the column without a word.
      final canonical = _frenchHeaders[entry.key
          .replaceAll(RegExp('[  ]'), ' ')
          .replaceAll('’', "'")];
      if (canonical != null) col.putIfAbsent(canonical, () => entry.value);
    }
    return col;
  }

  static String? _addDay(
    Map<String, Map<String, dynamic>> days,
    _Row row, {
    Map<int, String>? cycleDateByStart,
    Set<int>? wakeAnchoredStarts,
  }) {
    final extracted = _extractDayFields(row);
    if (extracted == null) return null;
    final (date, fields) = extracted;
    if (cycleDateByStart != null) {
      final zone = row.get(_zoneCols);
      final cycleStart = parseExportTs(row.get(['cycle start time']), zone: zone);
      if (cycleStart != null) {
        final hasWake = fields['sleepWake'] != null;
        if (hasWake) {
          cycleDateByStart[cycleStart] = date;
          wakeAnchoredStarts?.add(cycleStart);
        } else if (wakeAnchoredStarts == null ||
            !wakeAnchoredStarts.contains(cycleStart)) {
          cycleDateByStart.putIfAbsent(cycleStart, () => date);
        }
      }
    }
    final merged = days.putIfAbsent(date, () => {});
    for (final e in fields.entries) {
      merged.update(e.key, (old) => e.value ?? old, ifAbsent: () => e.value);
    }
    return date;
  }

  /// Read reference values without writing snapshots, workouts or preferences.
  static Future<Map<String, Map<String, dynamic>>> readReferenceDays(
    List<String> paths, {
    List<({int start, int end, double strain})>? activities,
  }) async {
    final files = await resolveImportCsvPaths(paths, flavor: 'WHOOP');
    try {
      final days = <String, Map<String, dynamic>>{};
      for (final path in files.paths) {
        final rows = await _readCsv(path);
        if (rows.isEmpty) continue;
        final col = _columns(rows.first);
        final kind = _classify(col);
        if (kind == _Kind.workout && activities != null) {
          for (final values in rows.skip(1)) {
            if (values.isEmpty) continue;
            final r = _Row(col, values);
            final zone = r.get(_zoneCols);
            final start = parseExportTs(
              r.get(['workout start time', 'start time']),
              zone: zone,
            );
            final end = parseExportTs(
              r.get(['workout end time', 'end time']),
              zone: zone,
            );
            final strain = double.tryParse(
              r.get(['activity strain', 'strain']),
            );
            if (start != null &&
                end != null &&
                end > start &&
                strain != null &&
                strain.isFinite &&
                strain >= 0 &&
                strain <= 21) {
              activities.add((start: start, end: end, strain: strain));
            }
          }
        }
        if (kind != _Kind.day) continue;
        for (final row in rows.skip(1)) {
          if (row.isEmpty) continue;
          final item = _Row(col, row);
          final fields = _extractDayFields(item);
          if (fields == null) continue;
          final (date, values) = fields;
          final current = days.putIfAbsent(date, () => {});
          for (final e in values.entries) {
            if (e.value != null &&
                current[e.key] != null &&
                current[e.key] != e.value &&
                const {
                  'recovery',
                  'strain',
                  'sleepWake',
                  'sleepOnset',
                  'performancePct',
                  'rmssd',
                }.contains(e.key)) {
              current['ambiguous'] = true;
            }
            current.update(
              e.key,
              (old) => e.value ?? old,
              ifAbsent: () => e.value,
            );
          }
          for (final key in ['cycle start time', 'cycle end time']) {
            final stamp = parseExportTs(
              item.get([key]),
              zone: item.get(_zoneCols),
            );
            if (stamp == null) continue;
            if (current[key] != null && current[key] != stamp) {
              current['ambiguous'] = true;
            }
            current[key] = stamp;
          }
        }
      }
      return days;
    } finally {
      await files.dispose();
    }
  }

  static Future<WhoopImportResult> _importResolvedCsvs(
    List<String> csvPaths, {
    required Map<String, String> origins,
    required Set<String> rawDays,
    void Function(int done)? onProgress,
    required RymeWriteGuard guard,
    required int days,
    required int workouts,
    required int skipped,
  }) async {
    var recognisedFiles = 0;
    final unrecognised = <String>[];
    final headersSeen = <String>[];
    // A WHOOP export splits one day across multiple _Kind.day files
    // (physiological_cycles.csv → recovery/RHR/RMSSD/strain, sleeps.csv →
    // sleep fields) — accumulate per date across ALL files first, so a later
    // file's row (whose columns don't include the earlier file's fields)
    // can't null out what the earlier file already contributed. Writing per
    // row instead of per date used to whole-row-replace day_result / REPLACE
    // every metric_series key including nulls, silently erasing the first
    // file's data. Merge is "new non-null value wins, else keep prior" so the
    // outcome doesn't depend on file order.
    final pendingDays = <String, Map<String, dynamic>>{};
    final cycleDateByStart = <int, String>{};
    final wakeAnchoredStarts = <int>{};
    final workoutZoneSamples = <int, _WorkoutZoneSample>{};
    final journalSamples = <_JournalRowSample>[];
    // Loose CSVs form one export. A different ZIP in the same picker can
    // cover another range entirely and cannot establish its rest days.
    final daysByExport = <String, Set<String>>{};
    final zoneExports = <String>{};
    final incompleteExports = <String>{};
    var journalDays = 0;
    Set<String> deletedWorkouts;
    try {
      deletedWorkouts = await deletedWorkoutIds();
    } catch (_) {
      deletedWorkouts = const {};
    }
    // A file that cannot be processed (a cell that will not convert, say) is
    // named and the rest still run; what it already contributed stays. A reset
    // or a storage failure is the batch's, not the file's, and still stops it.
    final fileErrors = <String, Object>{};
    try {
      for (final path in csvPaths) {
        _stopIfReset(guard.generation);
        try {
          final rows = await _readCsv(path);
          if (rows.isEmpty) {
            unrecognised.add(path);
            continue;
          }
          final header = rows.first;
          final col = _columns(header);
          final kind = _classify(col);
          if (kind == _Kind.unknown) {
            headersSeen.add(header.take(6).join(', '));
            unrecognised.add(path);
            continue;
          }
          // Count the file as recognised on its HEADER, before the empty check
          // below: an export whose files carry the right columns but no rows (a
          // week with no workouts, say) is a valid export we simply have nothing
          // to import from. Skipping it first made it indistinguishable from a
          // file we don't understand, and the caller then told the user to
          // re-download in English.
          recognisedFiles++;
          final fileHasHrZones =
              kind == _Kind.workout && _hasHrZoneCols(col);
          final origin = origins[path];
          final export = origin == null || origin == path ? '' : origin;
          if (kind == _Kind.workout && !fileHasHrZones) {
            incompleteExports.add(export);
          }
          final fileZoneSamples = <int, _WorkoutZoneSample>{};
          if (kind == _Kind.journal) {
            journalSamples.addAll(await _parseJournalRows(col, rows));
            continue;
          }
          for (var r = 1; r < rows.length; r++) {
            final f = rows[r];
            if (f.isEmpty) continue;
            final row = _Row(col, f);

            if (kind == _Kind.workout) {
              if (await _writeWorkout(row, deletedWorkouts)) workouts++;
              if (fileHasHrZones) {
                final sample = _extractWorkoutZoneSample(row);
                if (sample == null) {
                  incompleteExports.add(export);
                } else {
                  fileZoneSamples[sample.workoutStart] = sample;
                }
              }
            } else if (kind == _Kind.day) {
              final date = _addDay(
                pendingDays,
                row,
                cycleDateByStart: cycleDateByStart,
                wakeAnchoredStarts: wakeAnchoredStarts,
              );
              if (date != null) (daysByExport[export] ??= {}).add(date);
            }
          }
          if (fileHasHrZones) {
            zoneExports.add(export);
            workoutZoneSamples.addAll(fileZoneSamples);
          }
        } catch (e) {
          if (e is StateError || e is DatabaseException) rethrow;
          fileErrors[path] = e;
        }
      }

      // Accumulate workout HR Zone 1–3 and Zone 4–5 minutes per cycle date now
      // that all day files in the batch have populated [cycleDateByStart].
      final zonesByDate = <String, ({double z13, double z45})>{};
      if (zoneExports.isNotEmpty) {
        final covered = <String>{
          for (final export in zoneExports.difference(incompleteExports))
            ...?daysByExport[export],
        };
        final incomplete = <String>{};
        for (final sample in workoutZoneSamples.values) {
          final date = _resolveWorkoutZoneDate(sample, cycleDateByStart);
          final minutes = sample.minutes;
          if (minutes == null) {
            incomplete.add(date);
            continue;
          }
          final prev = zonesByDate[date];
          zonesByDate[date] = (
            z13: (prev?.z13 ?? 0.0) + minutes.z13,
            z45: (prev?.z45 ?? 0.0) + minutes.z45,
          );
        }
        zonesByDate.removeWhere((date, _) => incomplete.contains(date));
        for (final entry in pendingDays.entries) {
          if (incomplete.contains(entry.key)) continue;
          final z = zonesByDate[entry.key];
          if (z == null && !covered.contains(entry.key)) continue;
          entry.value['zone13Min'] = z?.z13 ?? 0.0;
          entry.value['zone45Min'] = z?.z45 ?? 0.0;
          entry.value['workoutsZonesImported'] = true;
        }
      }

      for (final entry in pendingDays.entries) {
        _stopIfReset(guard.generation);
        switch (await _buildAndWriteDay(
          entry.key,
          entry.value,
          rawDays,
          channel: 'zip',
          guard: guard,
        )) {
          case _DayWrite.written:
            days++;
            onProgress?.call(days);
          case _DayWrite.keptExisting:
            skipped++;
          case _DayWrite.unusable:
            break;
        }
      }

      // Standalone `workouts.csv` (or workout dates not present in
      // `physiological_cycles.csv` / `sleeps.csv`): sparsely merge HR zone
      // totals into `ryme_whoop_ref` without creating day_result rows.
      if (zonesByDate.isNotEmpty) {
        final extraDates = zonesByDate.keys
            .where((d) => !pendingDays.containsKey(d))
            .toList()
          ..sort();
        for (final date in extraDates) {
          _stopIfReset(guard.generation);
          final z = zonesByDate[date]!;
          await _writeReferenceRow(
            date,
            {
              'zone13Min': z.z13,
              'zone45Min': z.z45,
              'workoutsZonesImported': true,
            },
            channel: 'zip',
            guard: guard,
          );
        }
      }

      if (journalSamples.isNotEmpty) {
        journalDays = await _writeJournalSamples(
          journalSamples,
          cycleDateByStart: cycleDateByStart,
          guard: guard,
        );
      }

      // Unknown files are skipped. Report a format error only when no file
      // contains supported WHOOP columns.
      if (recognisedFiles == 0) {
        throw ImportFormatException(
          csvPaths.isEmpty
              ? 'No CSV files were found to import.'
              : 'None of those files look like a WHOOP export. We match the '
                    'English and French column names for recovery, sleep, '
                    'workouts and journal (e.g. "Recovery score %", '
                    '"Activity name", "Sleep onset", "Question text"). If your '
                    'export uses another language, re-download it with WHOOP '
                    'set to English.'
                    '${headersSeen.isEmpty ? '' : ' Columns found: ${headersSeen.first}.'}',
        );
      }

      return WhoopImportResult(
        days,
        workouts,
        skipped,
        unrecognised,
        fileErrors,
        null,
        journalDays,
      );
    } catch (e) {
      if (days > 0 || workouts > 0 || skipped > 0 || journalDays > 0) {
        throw WhoopPartialImportException(
          e,
          WhoopImportResult(
            days,
            workouts,
            skipped,
            unrecognised,
            fileErrors,
            null,
            journalDays,
          ),
        );
      }
      rethrow;
    }
  }

  static void _stopIfReset(int gen) {
    if (ResetGate.active || ResetGate.changedSince(gen)) {
      throw StateError('The import was cancelled because app data was reset.');
    }
  }

  static bool _hasHrZoneCols(Map<String, int> col) =>
      _hrZoneCols.every((aliases) => aliases.any(col.containsKey));

  static int? _cycleMidTs(int? cycleStart, int? cycleEnd) => cycleStart == null
      ? null
      : cycleEnd != null && cycleEnd > cycleStart
          ? (cycleStart + cycleEnd) ~/ 2
          : cycleStart + 12 * 3600;

  static String _dateForTs(int epochSec, String zone) {
    final off = zoneOffset(zone);
    return off == null ? localDateLabel(epochSec) : _wallDateLabel(epochSec, off);
  }

  static String _resolveWorkoutZoneDate(
    _WorkoutZoneSample sample,
    Map<int, String> cycleDateByStart,
  ) {
    final cycleStart = sample.cycleStart;
    if (cycleStart != null) {
      final mapped = cycleDateByStart[cycleStart];
      if (mapped != null) return mapped;
      final mid = _cycleMidTs(cycleStart, sample.cycleEnd);
      if (mid != null) return _dateForTs(mid, sample.zone);
    }
    return _dateForTs(sample.workoutStart, sample.zone);
  }

  static _WorkoutZoneSample? _extractWorkoutZoneSample(_Row row) {
    final zone = row.get(_zoneCols);
    final start =
        parseExportTs(row.get(['workout start time', 'start time']), zone: zone);
    if (start == null) return null;
    final durationMin =
        double.tryParse(row.get(['duration (min)', 'duration (minutes)']));
    final percentages = [
      for (final names in _hrZoneCols) double.tryParse(row.get(names)),
    ];
    final zones = percentages.any((v) => v != null && v > 100)
        ? null : _splitZones(percentages);
    // WHOOP rounds individual percentages. A missing split or duration
    // means unknown coverage, even if a second workout has all five zones.
    final valid = zones != null && zones.z13 + zones.z45 <= 102.5 &&
        durationMin != null && durationMin.isFinite && durationMin > 0;
    final cycleStart = parseExportTs(row.get(['cycle start time']), zone: zone);
    final cycleEnd = parseExportTs(row.get(['cycle end time']), zone: zone);
    return (
      cycleStart: cycleStart,
      cycleEnd: cycleEnd,
      workoutStart: start,
      zone: zone,
      minutes: valid ? (
        z13: durationMin * (zones.z13 / 100),
        z45: durationMin * (zones.z45 / 100),
      ) : null,
    );
  }

  static _ZoneSplit? _splitZones(List<double?> values) {
    if (values.any((v) => v == null || !v.isFinite || v < 0)) return null;
    return (
      z13: values[0]! + values[1]! + values[2]!,
      z45: values[3]! + values[4]!,
    );
  }

  static Future<List<_JournalRowSample>> _parseJournalRows(
    Map<String, int> col, List<List<String>> rows,
  ) => Isolate.run(() => [
    for (final values in rows.skip(1))
      ?_extractJournalSample(_Row(col, values)),
  ]);

  static _JournalRowSample? _extractJournalSample(_Row row) {
    final zone = row.get(_zoneCols);
    final cycleStart = parseExportTs(row.get(['cycle start time']), zone: zone);
    if (cycleStart == null) return null;
    final cycleEnd = parseExportTs(row.get(['cycle end time']), zone: zone);
    final answer = row.get(['answered yes']).toLowerCase();
    final answered = const {'true', 'yes', '1', 'vrai', 'oui'}.contains(answer);
    if (!answered && !const {'false', 'no', '0', 'faux', 'non'}.contains(answer)) {
      return null;
    }
    final tag = normalizeJournalTag(row.get(['question text']));
    final note = row.get(['notes', 'note']);
    if (tag == null && note.isEmpty) return null;
    return (
      cycleStart: cycleStart,
      cycleEnd: cycleEnd,
      zone: zone,
      tag: tag,
      answered: answered,
      note: note,
    );
  }

  static Future<int> _writeJournalSamples(
    List<_JournalRowSample> samples, {
    required Map<int, String> cycleDateByStart,
    required RymeWriteGuard guard,
  }) async {
    final byDate = await Isolate.run(() => _groupJournal(samples, cycleDateByStart));
    for (final date in byDate.keys.toList()..sort()) {
      final incoming = byDate[date]!;
      await LocalDb.mergeWhoopJournal(
        date,
        guard: guard,
        lags: incoming.lags,
        merge: (existing) {
          final tags = _decodeJournalTags(existing?['tags_json']).toSet();
          for (final tag in incoming.tags.toList()..sort()) {
            if (tags.length >= kMaxTagsPerDay) break;
            tags.add(tag);
          }
          final note = existing?['note'] as String? ?? '';
          final imported = incoming.notes.join('\n');
          return (
            tagsJson: jsonEncode(tags.toList()..sort()),
            note: note.trim().isNotEmpty
                ? note
                : imported.length > kMaxNoteChars
                    ? imported.substring(0, kMaxNoteChars)
                    : imported,
          );
        },
      );
    }
    return byDate.length;
  }

  static Map<String, _JournalBucket> _groupJournal(
    List<_JournalRowSample> samples, Map<int, String> cycleDateByStart,
  ) {
    final byDate = <String, _JournalBucket>{};
    for (final s in samples) {
      final mapped = cycleDateByStart[s.cycleStart];
      final nightDay = mapped ??
          _dateForTs(_cycleMidTs(s.cycleStart, s.cycleEnd)!, s.zone);
      // WHOOP journals are asked the morning AFTER the night/behaviour and
      // attached to that morning's cycle. Lag-1 evening behaviours (alcohol,
      // caffeine, late meal, sauna, cold plunge, screens late) must be filed on
      // `journalTagDayForNight(nightDay, tag)` (the evening before) so
      // `openstrap_analytics.journalCorrelations` pairs them back with
      // `nightDay`'s Recovery/HRV/RHR/Efficiency rather than the night after.
      final targetDay = s.tag != null
          ? (ana.journalTagDayForNight(nightDay, s.tag!) ?? nightDay)
          : nightDay;
      final bucket = byDate.putIfAbsent(
        targetDay,
        () => (tags: <String>{}, notes: <String>{}, lags: <int>{}),
      );
      if (s.tag != null) {
        bucket.lags.add(ana.journalTagLagDays[s.tag] ?? 0);
        if (s.answered) bucket.tags.add(s.tag!);
      }
      if (s.note.isNotEmpty) bucket.notes.add(s.note);
    }
    return byDate;
  }

  static List<String> _decodeJournalTags(Object? raw) {
    if (raw is! String || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (item is String && item.trim().isNotEmpty) item.trim(),
      ];
    } catch (_) {
      return const [];
    }
  }

  // ── per-row writers ──────────────────────────────────────────────────────────

  // Zero is valid for some sleep scores, never for oxygen saturation.
  static num? _pct(num? v, num lo) => v != null && v >= lo && v <= 100 ? v : null;

  /// Pure extraction: (date, raw field map) from one CSV row, or null when
  /// the row has no parseable anchor timestamp. No DB access — callers
  /// accumulate these across every file in the import before writing, so a
  /// later file's row (missing the earlier file's columns) can't null out
  /// what the earlier file already contributed for the same date.
  static (String, Map<String, dynamic>)? _extractDayFields(_Row row) {
    String get(List<String> names) => row.get(names);
    // sleeps.csv lists naps as their own rows, filed under the same date as
    // the night that ended that morning. A nap is not the day's sleep.
    if (const {'true', 'vrai', 'oui', 'yes'}.contains(
      get(['nap']).toLowerCase(),
    )) {
      return null;
    }
    final zone = get(_zoneCols);
    final wakeTs = parseExportTs(get(['wake onset']), zone: zone);
    // No wake onset (a cycle with no scored sleep): the cycle starts at the
    // PREVIOUS evening's sleep onset, so its start date is the day before the
    // one it describes and would overwrite that day. Anchor on the middle of
    // the cycle instead (start + 12 h when the export has no end yet).
    final cycleStart =
        parseExportTs(get(['cycle start time', 'sleep onset']), zone: zone);
    final cycleEnd = parseExportTs(get(['cycle end time']), zone: zone);
    final cycleMid = _cycleMidTs(cycleStart, cycleEnd);
    final anchor = wakeTs ?? cycleMid;
    if (anchor == null) return null;
    // File the day under the date the user lived it in the export's own zone,
    // not under whatever zone the phone is in at import time: a night slept in
    // Paris and imported in Los Angeles still belongs to the Paris morning.
    final date = _dateForTs(anchor, zone);

    num? n(List<String> names) {
      final v = double.tryParse(get(names));
      return v != null && v.isFinite ? v : null;
    }
    num? minutes(String name, {required bool allowZero}) {
      final value = n(['$name (min)', '$name (minutes)']);
      return value != null && (allowZero ? value >= 0 : value > 0)
          ? value : null;
    }
    final celsius = n(['skin temp (celsius)', 'skin temperature (celsius)']);
    final fahrenheit = n(['skin temp (fahrenheit)', 'skin temperature (fahrenheit)']);
    final strain = n(['day strain', 'strain']);
    return (date, {
      'recovery': _pct(n(['recovery score %', 'recovery score']), 0),
      'rhr': n(['resting heart rate (bpm)', 'resting heart rate']),
      'rmssd': n(['heart rate variability (ms)', 'heart rate variability (rmssd) (ms)']),
      'strain': strain != null && strain >= 0 && strain <= 21 ? strain : null,
      // The cycle's 'Energy burned' is WHOOP's whole-day expenditure, resting
      // metabolism included. That is `calories_total` (TDEE) here, not
      // `calories` (active energy over the wake span): filed as active, Health
      // export wrote the full ~2,500 kcal as ACTIVE_ENERGY_BURNED every day.
      // WHOOP's export has no active/basal split, so active stays absent.
      'caloriesTotal': _kcal(get(_energyCols), row.header(_energyCols)),
      'resp': n(['respiratory rate (rpm)', 'respiratory rate']),
      'spo2': _pct(n(['blood oxygen %', 'blood oxygen']), 70),
      'skinC': celsius ?? (fahrenheit == null ? null : (fahrenheit - 32) / 1.8),
      'asleepMin': n(['asleep duration (min)', 'asleep duration (minutes)']),
      'inBedMin': n(['in bed duration (min)', 'in bed duration (minutes)']),
      'lightMin': n(['light sleep duration (min)', 'light sleep duration (minutes)']),
      'deepMin': n(['deep (sws) duration (min)', 'deep sleep duration (min)', 'deep (sws) duration (minutes)']),
      'remMin': n(['rem duration (min)', 'rem duration (minutes)']),
      'awakeMin': n(['awake duration (min)', 'awake duration (minutes)']),
      // These are independent measurements. Keep vendor scores separate
      // from sleep accounting and from our own derived metric series.
      'effPct': _pct(n(['sleep efficiency %']), 0),
      'performancePct': _pct(n(['sleep performance %']), 0),
      'consistencyPct': _pct(n(['sleep consistency %']), 0),
      'needMin': minutes('sleep need', allowZero: false),
      'debtMin': minutes('sleep debt', allowZero: true),
      'sleepOnset': parseExportTs(get(['sleep onset']), zone: zone),
      'sleepWake': parseExportTs(get(['wake onset']), zone: zone),
    });
  }

  static const _sleepKeys = [
    'asleepMin', 'inBedMin', 'lightMin', 'deepMin', 'remMin', 'awakeMin',
    'effPct',
  ];

  static const _canonicalDayKeys = {
    'recovery', 'rhr', 'rmssd', 'strain', 'caloriesTotal', 'resp', 'spo2',
    'skinC', 'asleepMin', 'inBedMin', 'lightMin', 'deepMin', 'remMin',
    'awakeMin', 'effPct', 'performancePct', 'consistencyPct', 'needMin',
    'debtMin', 'sleepOnset', 'sleepWake',
  };

  static const _referenceKeys = {
    ..._canonicalDayKeys,
    'steps',
    'baselineNeedMin',
    'strainNeedMin',
    'debtNeedMin',
    'napCreditMin',
    'sleepNeeded',
    'zone13Min',
    'zone45Min',
    'workoutsZonesImported',
  };

  /// Pure, isolate-safe extraction of importer-unit reference fields from a
  /// decoded `day_result` payload map. Returns null unless [payload] is a
  /// `whoop_export` snapshot. Shared by [mergeWithPriorWhoopImport] and the
  /// one-shot `ryme_whoop_ref` backfill.
  static Map<String, dynamic>? extractReferenceFromPayload(
    Map<String, dynamic>? payload,
  ) {
    if (payload == null || payload['source'] != 'whoop_export') return null;
    Map m(Object? v) => v is Map ? v : const {};
    final s = m(payload['scalars']);
    final acct = m(m(m(payload['sleep'])['accounting'])['value']);
    final win = m(m(m(payload['sleep'])['window'])['value']);
    num? finite(Object? v) => v is num && v.isFinite ? v : null;
    num? div(Object? v, int by) {
      final n = finite(v);
      return n == null ? null : n / by;
    }
    int? sec(Object? ms) {
      final n = finite(ms);
      return n == null ? null : n.toInt() ~/ 1000;
    }
    final raw = <String, Object?>{
      'recovery': finite(s['readiness']),
      'rhr': finite(s['rhr']),
      'rmssd': finite(s['rmssd']),
      'strain': finite(s['strain']),
      'caloriesTotal': finite(s['calories_total']),
      'resp': finite(s['resp_rate']),
      'spo2': finite(s['spo2']),
      'skinC': finite(s['whoop_skin_c']),
      'performancePct': finite(s['whoop_performance_pct']),
      'consistencyPct': finite(s['whoop_consistency_pct']),
      'needMin': finite(s['whoop_need_min']),
      'debtMin': finite(s['whoop_debt_min']),
      'asleepMin': finite(s['tst_min']),
      'inBedMin': div(acct['in_bed_sec'], 60),
      'lightMin': finite(s['light_min']),
      'deepMin': finite(s['deep_min']),
      'remMin': finite(s['rem_min']),
      'awakeMin': div(acct['wake_sec'], 60),
      'effPct': finite(s['efficiency']),
      'sleepOnset': sec(win['onset_ms']),
      'sleepWake': sec(win['offset_ms']),
    };
    return {
      for (final e in raw.entries)
        if (e.value != null) e.key: e.value,
    };
  }

  /// [f] with its nulls filled from a prior WHOOP import's day_result row.
  /// Sleep fields carry over only as a group, and only when [f] has no sleep
  /// of its own, so two files' stage numbers never mix into one night.
  @visibleForTesting
  static Map<String, dynamic> mergeWithPriorWhoopImport(
      Map<String, dynamic> f, Map<String, dynamic>? existing) {
    final p = SeriesCodec.decodePayloadJson(existing?['payload_json']);
    final extracted = extractReferenceFromPayload(p);
    if (extracted == null) return f;
    final onset = extracted['sleepOnset'] as int?;
    final wake = extracted['sleepWake'] as int?;
    // a row with only a matching onset/wake (cycles csv) still gets the group
    final sameWindow = (f['sleepOnset'] == null || f['sleepOnset'] == onset) &&
        (f['sleepWake'] == null || f['sleepWake'] == wake);
    // A second file can include just the sleep scores. Preserve prior scores
    // alongside a new night only if both timestamps identify the same night.
    final noNewSleep = !_sleepKeys.any((k) => f[k] != null);
    final exactWindow = onset != null && wake != null &&
        f['sleepOnset'] == onset && f['sleepWake'] == wake;
    final prior = <String, Object?>{
      'recovery': extracted['recovery'],
      'rhr': extracted['rhr'],
      'rmssd': extracted['rmssd'],
      'strain': extracted['strain'],
      'caloriesTotal': extracted['caloriesTotal'],
      'resp': extracted['resp'],
      'spo2': extracted['spo2'],
      'skinC': extracted['skinC'],
      if (exactWindow || (sameWindow && noNewSleep)) ...{
        'performancePct': extracted['performancePct'],
        'consistencyPct': extracted['consistencyPct'],
        'needMin': extracted['needMin'],
        'debtMin': extracted['debtMin'],
      },
      if (sameWindow && noNewSleep) ...{
        'asleepMin': extracted['asleepMin'],
        'inBedMin': extracted['inBedMin'],
        'lightMin': extracted['lightMin'],
        'deepMin': extracted['deepMin'],
        'remMin': extracted['remMin'],
        'awakeMin': extracted['awakeMin'],
        'effPct': extracted['effPct'],
        'sleepOnset': onset,
        'sleepWake': wake,
      },
    };
    return {
      ...f,
      for (final e in prior.entries)
        if (f[e.key] == null && e.value is num) e.key: e.value,
    };
  }

  static Map<String, dynamic> _cleanReferenceFields(Map<String, dynamic> f) {
    final out = <String, dynamic>{};
    for (final e in f.entries) {
      if (!_referenceKeys.contains(e.key)) continue;
      final v = e.value;
      if (v == null) continue;
      if (e.key == 'workoutsZonesImported') {
        if (v is bool) out[e.key] = v;
      } else if (e.key == 'zone13Min' || e.key == 'zone45Min') {
        if (v is num && v.isFinite && v >= 0) out[e.key] = v.toDouble();
      } else if (v is num) {
        if (!v.isFinite) continue;
        out[e.key] = v;
      } else if (e.key == 'sleepNeeded' && v is Map) {
        final nested = <String, num>{};
        for (final ne in v.entries) {
          final nv = ne.value;
          if (ne.key is String && nv is num && nv.isFinite) {
            nested[ne.key as String] = nv;
          }
        }
        if (nested.isNotEmpty) out['sleepNeeded'] = nested;
      }
    }
    return out;
  }

  static bool _hasCanonicalDayFields(Map<String, dynamic> f) =>
      _canonicalDayKeys.any((k) => f[k] != null);

  static Future<void> _writeReferenceRow(
    String date,
    Map<String, dynamic> refFields, {
    required String channel,
    required RymeWriteGuard guard,
  }) async {
    if (refFields.isEmpty) return;
    await LocalDb.putRymeWhoopRef(
      [
        {
          'date': date,
          'json': jsonEncode(refFields),
          'channel': channel,
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        },
      ],
      guard: guard,
    );
  }

  static Future<_DayWrite> _buildAndWriteDay(
    String date,
    Map<String, dynamic> fields,
    Set<String> rawDays, {
    required String channel,
    required RymeWriteGuard guard,
  }) async {
    final refFields = _cleanReferenceFields(fields);
    if (channel == 'api' && !_hasCanonicalDayFields(fields)) {
      await _writeReferenceRow(date, refFields, channel: channel, guard: guard);
      return _DayWrite.unusable;
    }

    // NEVER clobber a real derived day: a returning user with months of band
    // data importing their WHOOP export used to have every overlapping day's
    // payload and scalars replaced by the vendor's numbers — and
    // `finalized: true` then locked the day so DerivationEngine could never
    // rebuild it from raw. The guard now lives in LocalDb so all import paths
    // share it atomically inside the transaction. Even when the measured day is
    // kept, the WHOOP reference row still lands in `ryme_whoop_ref`.
    final existing = await LocalDb.dayResult(date);
    if (LocalDb.isMeasuredDayRow(existing)) {
      await _writeReferenceRow(date, refFields, channel: channel, guard: guard);
      return _DayWrite.keptExisting;
    }
    // Importing sleeps.csv on its own after physiological_cycles.csv (or the
    // reverse) brings none of the other file's columns, and the write below
    // REPLACEs the day, so the earlier import's numbers went null. Fill the
    // gaps from that earlier import; a new non-null value still wins.
    final f = mergeWithPriorWhoopImport(fields, existing);

    final recovery = f['recovery'] as num?;
    final rhr = f['rhr'] as num?;
    final rmssd = f['rmssd'] as num?;
    final strain = f['strain'] as num?;
    final caloriesTotal = f['caloriesTotal'] as num?;
    final resp = f['resp'] as num?;
    final spo2 = f['spo2'] as num?;
    final asleepMin = f['asleepMin'] as num?;
    final inBedMin = f['inBedMin'] as num?;
    final lightMin = f['lightMin'] as num?;
    final deepMin = f['deepMin'] as num?;
    final remMin = f['remMin'] as num?;
    final awakeMin = f['awakeMin'] as num?;
    // Only legacy CSVs use the duration ratio. The API independently
    // reports efficiency and may include unobserved time in its denominator.
    final effPct = f['effPct'] as num? ??
        (channel == 'zip' && asleepMin != null && inBedMin != null && inBedMin > 0
            ? asleepMin / inBedMin * 100
            : null);
    final sleepOnset = f['sleepOnset'] as int?;
    final sleepWake = f['sleepWake'] as int?;

    final hasSleep = asleepMin != null && asleepMin > 0;
    Map<String, dynamic>? acct, win;
    if (hasSleep) {
      final tstSec = (asleepMin * 60).round();
      final spt = inBedMin == null ? null : (inBedMin * 60).round();
      acct = {
        'tst_sec': tstSec,
        'in_bed_sec': spt,
        'efficiency_pct': effPct,
        'light_sec': lightMin == null ? null : (lightMin * 60).round(),
        'deep_sec': deepMin == null ? null : (deepMin * 60).round(),
        'rem_sec': remMin == null ? null : (remMin * 60).round(),
        'nrem_sec': (lightMin != null && deepMin != null)
            ? ((lightMin + deepMin) * 60).round()
            : null,
        'wake_sec': awakeMin == null ? null : (awakeMin * 60).round(),
        'deep_low_confidence': true,
        'imported': true,
      };
      win = {
        'onset_ms': sleepOnset == null ? null : sleepOnset * 1000,
        'offset_ms': sleepWake == null ? null : sleepWake * 1000,
        'spt_sec': spt,
      };
    }

    Map<String, dynamic> env(Object? v, {String tier = 'HIGH'}) => {
          'value': v ?? '—',
          'confidence': v == null ? 0 : 0.7,
          'tier': tier,
          'inputs_used': const ['whoop_export'],
        };

    final bundle = <String, dynamic>{
      'date': date,
      'imported': true,
      'source': 'whoop_export',
      if (channel == 'api') 'import_channel': 'api',
      'day_confidence': 0.7,
      'flags': const ['IMPORTED_WHOOP_BETA'],
      'clinical': {
        if (rmssd != null) 'hrv_time': env({'rmssd': rmssd}),
        if (rhr != null) 'resting_hr': env({'low30Mean': rhr}),
        if (strain != null) 'strain': env(strain, tier: 'ESTIMATE'),
      },
      if (acct != null)
        'sleep': {
          'window': {'value': win, 'confidence': 0.7, 'tier': 'HIGH', 'inputs_used': const ['whoop_export']},
          'accounting': {'value': acct, 'confidence': 0.7, 'tier': 'ESTIMATE', 'inputs_used': const ['whoop_export']},
        },
      'scalars': {
        'rhr': rhr,
        'rmssd': rmssd,
        'readiness': recovery,
        'strain': strain,
        'resp_rate': resp,
        'calories_total': caloriesTotal,
        'spo2': spo2,
        'whoop_skin_c': ?f['skinC'],
        'whoop_performance_pct': ?f['performancePct'],
        'whoop_consistency_pct': ?f['consistencyPct'],
        'whoop_need_min': ?f['needMin'],
        'whoop_debt_min': ?f['debtMin'],
        // no skin_temp_z: WHOOP exports absolute °C and every reader of that
        // key treats it as SDs off your own baseline (33 °C showed as +33 SD).
        // no steps: API cycle step_count is stored in ryme_whoop_ref only.
        'tst_min': asleepMin,
        'rem_min': remMin,
        'deep_min': deepMin,
        'light_min': lightMin,
        'efficiency': effPct,
      },
    };

    double? d(num? v) => v?.toDouble();
    var measuredConflict = false;
    await LocalDb.putDayResult(
      dayId: date,
      algoVersion: kAlgoVersion,
      payloadJson: jsonEncode(bundle),
      windowJson: jsonEncode(win ?? const {}),
      // Finalizing locks a day out of DerivationEngine permanently. Only safe
      // when there is no raw substrate left to re-derive from; a day that still
      // has 1 Hz raw stays open so the real signal supersedes WHOOP's numbers.
      // `whoopGuard` also rechecks today/future and indexed raw inside txn.
      finalized: !rawDays.contains(date),
      // export-provenance — WHOSE maths these scalars are. Every number in this
      // bundle is WHOOP's own derived score read out of their export/API, not
      // one this app computed from 1 Hz records, and unlabelled in an export
      // the two are byte-identical. Same tag the payload already carries, so
      // the side table and the bundle cannot drift apart.
      source: 'whoop_export',
      rhr: d(rhr),
      rmssd: d(rmssd),
      readiness: d(recovery),
      whoopGuard: guard,
      onMeasuredConflict: () => measuredConflict = true,
      series: {
        'rhr': d(rhr),
        'rmssd': d(rmssd),
        'readiness': d(recovery),
        'strain': d(strain),
        'resp_rate': d(resp),
        'calories_total': d(caloriesTotal),
        // Earlier imports filed this total under `calories` (active energy);
        // the series row is only replaced for keys written, so clear it.
        'calories': null,
        'spo2': d(spo2),
        'tst_min': d(asleepMin),
        'rem_min': d(remMin),
        'deep_min': d(deepMin),
        'light_min': d(lightMin),
        'efficiency': d(effPct),
      },
    );
    await _writeReferenceRow(date, refFields, channel: channel, guard: guard);
    return measuredConflict ? _DayWrite.keptExisting : _DayWrite.written;
  }

  static Future<bool> _writeWorkout(_Row row, Set<String> deleted) async {
    String get(List<String> names) => row.get(names);
    final zone = get(_zoneCols);
    final start =
        parseExportTs(get(['workout start time', 'start time']), zone: zone);
    final end = parseExportTs(get(['workout end time', 'end time']), zone: zone);
    if (start == null) return false;
    num? n(List<String> names) => double.tryParse(get(names));
    final legacyStart =
        parseExportTs(get(['workout start time', 'start time']));
    final legacyEnd = parseExportTs(get(['workout end time', 'end time']));
    return _putWorkout(
      (
        start: start,
        end: end,
        sport: get(['activity name', 'activity']),
        kcal: _kcal(get(_energyCols), row.header(_energyCols))?.toDouble(),
        strain: n(['activity strain', 'strain'])?.toDouble(),
        maxHr: n(['max hr (bpm)', 'max heart rate (bpm)'])?.toInt(),
      ),
      deleted,
      legacyStart: legacyStart,
      legacyEnd: legacyEnd,
    );
  }

  static Future<bool> _putWorkout(
    WhoopWorkoutRecord workout,
    Set<String> deleted, {
    int? legacyStart,
    int? legacyEnd,
  }) async {
    final start = workout.start;
    final end = workout.end;
    final id = '$workoutIdPrefix$start';
    // A re-import (a newer export or API sync picking up recent days) carries
    // every old workout again. putSession is INSERT-OR-REPLACE over the whole
    // row, so rewriting one already here would revert the user's type
    // correction, wipe their RPE and clear its private flag — and the export
    // below would then write a workout they had made private into the health
    // store. What WHOOP says about a past workout does not change; keep the
    // row. A deleted one stays deleted.
    if (deleted.contains(id) || await LocalDb.session(id) != null) {
      return false;
    }
    // Imports before the export's own zone was honoured read these times in
    // the phone's zone, so a workout recorded elsewhere is already here under
    // that wrong instant's id. Inserting at the corrected id would show it
    // twice (and write it to Health twice); move the old row onto the right
    // instant instead, under its old id so its edits, tombstone and child rows
    // stay attached. Only when its window is still exactly what that import
    // wrote — a row the user retimed, or one healed by an earlier re-import,
    // is left alone.
    if (legacyStart != null && legacyStart != start) {
      final legacyId = '$workoutIdPrefix$legacyStart';
      if (deleted.contains(legacyId)) return false;
      final legacy = await LocalDb.session(legacyId);
      if (legacy != null) {
        final oldStart = (legacy['start_ts'] as num?)?.toInt();
        final oldEnd = (legacy['end_ts'] as num?)?.toInt();
        if (oldStart == legacyStart &&
            oldEnd == legacyEnd &&
            legacy['source'] == 'whoop' &&
            await LocalDb.setSessionWindow(legacyId, start, end) > 0) {
          unawaited(() async {
            if (oldEnd != null) {
              await HealthExporter.deleteWorkoutWindow(legacyStart, oldEnd);
            }
            await HealthExporter.exportWorkoutId(legacyId);
          }());
        }
        return false;
      }
    }
    // A row moved onto this instant by an earlier re-import keeps its old id,
    // so the id check above misses it once the phone's zone matches the
    // export's.
    if (await LocalDb.hasSessionStartingAt('whoop', start)) return false;
    final kcal = workout.kcal != null && workout.kcal!.isFinite
        ? workout.kcal
        : null;
    final strain = workout.strain != null &&
            workout.strain!.isFinite &&
            workout.strain! >= 0 &&
            workout.strain! <= 21
        ? workout.strain
        : null;
    await LocalDb.putSession({
      'id': id,
      'start_ts': start,
      'end_ts': end,
      'type': activityTypeKey(workout.sport),
      'status': 'done',
      'source': 'whoop',
      'calories': kcal,
      'strain': strain,
      'max_hr': workout.maxHr,
      'duration_min': (end != null) ? ((end - start) / 60).round() : null,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
    // exportAll only scans dates already present in day_result, so an
    // imported workout on a date this import brought no day_result row for
    // would otherwise never reach Health export — trigger it directly off
    // the completed session row instead (edge#277).
    unawaited(HealthExporter.exportWorkoutId(id));
    return true;
  }

  // ── WHOOP Developer API v2 mapping (pure, off storage lock) ──────────────────

  static int? _parseIsoSec(Object? raw) {
    final ms = _parseIsoMs(raw);
    return ms == null ? null : ms ~/ 1000;
  }

  static int? _parseIsoMs(Object? raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    return DateTime.tryParse(trimmed)?.toUtc().millisecondsSinceEpoch;
  }

  static DateTime? _parseIsoUtc(Object? raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    return DateTime.tryParse(trimmed)?.toUtc();
  }

  static int? _asInt(Object? raw) {
    if (raw is int) return raw;
    if (raw is num && raw.isFinite) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  static double? _finiteNum(Object? raw) {
    if (raw is num && raw.isFinite) return raw.toDouble();
    return null;
  }

  static double? _finiteNonNeg(Object? raw) {
    final v = _finiteNum(raw);
    return v != null && v >= 0 ? v : null;
  }

  static double? _finitePos(Object? raw) {
    final v = _finiteNum(raw);
    return v != null && v > 0 ? v : null;
  }

  static double? _milliToMinNonNeg(Object? raw) {
    final v = _finiteNonNeg(raw);
    return v == null ? null : v / 60000.0;
  }

  static double? _milliToMinFinite(Object? raw) {
    final v = _finiteNum(raw);
    return v == null ? null : v / 60000.0;
  }

  static int _recordUpdatedMs(Map<String, dynamic> r) =>
      _parseIsoMs(r['updated_at']) ?? _parseIsoMs(r['created_at']) ?? 0;

  static String? _recordUserId(Map<String, dynamic> r) {
    final raw = r['user_id'];
    if (raw is int) return '$raw';
    if (raw is num && raw.isFinite) return '${raw.toInt()}';
    if (raw is String && raw.trim().isNotEmpty) return raw.trim();
    return null;
  }

  static String _recoveryDedupKey(Map<String, dynamic> r) {
    final sleepId = r['sleep_id']?.toString().trim();
    if (sleepId != null && sleepId.isNotEmpty) return 's:$sleepId';
    final cid = _asInt(r['cycle_id']);
    if (cid != null) return 'c:$cid';
    return 'u:${_recordUpdatedMs(r)}';
  }

  static void _putLatest<K>(
    Map<K, Map<String, dynamic>> map,
    K key,
    Map<String, dynamic> incoming,
  ) {
    final prev = map[key];
    if (prev == null || _recordUpdatedMs(incoming) >= _recordUpdatedMs(prev)) {
      map[key] = incoming;
    }
  }

  /// Pure mapper from raw WHOOP Developer API v2 JSON pages into importer-unit
  /// day field maps and [WhoopWorkoutRecord]s. Shares [_wallDateLabel],
  /// [zoneOffset], and [_pct] directly with CSV imports.
  static WhoopApiMappedBatch mapApiRecords({
    required List<Map<String, dynamic>> cycles,
    required List<Map<String, dynamic>> recoveries,
    required List<Map<String, dynamic>> sleeps,
    required List<Map<String, dynamic>> workouts,
    DateTime? fromUtc,
    DateTime? beforeUtc,
  }) {
    String? userId;
    var multipleAccounts = false;
    DateTime? earliestPendingUtc;

    void inspectMeta(Map<String, dynamic> r, {bool skipNap = false}) {
      final uid = _recordUserId(r);
      if (uid != null) {
        if (userId == null) {
          userId = uid;
        } else if (userId != uid) {
          multipleAccounts = true;
        }
      }
      if (skipNap && r['nap'] == true) return;
      if (r['score_state'] == 'PENDING_SCORE') {
        final ts = _parseIsoUtc(r['start']) ??
            _parseIsoUtc(r['created_at']) ??
            _parseIsoUtc(r['updated_at']);
        if (ts != null &&
            (earliestPendingUtc == null || ts.isBefore(earliestPendingUtc!))) {
          earliestPendingUtc = ts;
        }
      }
    }

    final cyclesById = <int, Map<String, dynamic>>{};
    for (final c in cycles) {
      inspectMeta(c);
      final id = _asInt(c['id']);
      if (id == null) continue;
      _putLatest(cyclesById, id, c);
    }

    final sleepsById = <String, Map<String, dynamic>>{};
    for (final s in sleeps) {
      inspectMeta(s, skipNap: true);
      if (s['nap'] == true) continue;
      final id = s['id']?.toString().trim();
      if (id == null || id.isEmpty) continue;
      _putLatest(sleepsById, id, s);
    }

    final recoveriesByCycle = <int, Map<String, dynamic>>{};
    final recoveriesBySleep = <String, Map<String, dynamic>>{};
    for (final r in recoveries) {
      inspectMeta(r);
      final cid = _asInt(r['cycle_id']);
      if (cid != null) _putLatest(recoveriesByCycle, cid, r);
      final sid = r['sleep_id']?.toString().trim();
      if (sid != null && sid.isNotEmpty) _putLatest(recoveriesBySleep, sid, r);
    }

    final sleepsByCycle = <int, List<Map<String, dynamic>>>{};
    for (final s in sleepsById.values) {
      final cid = _asInt(s['cycle_id']);
      if (cid != null) {
        (sleepsByCycle[cid] ??= []).add(s);
      }
    }

    Map<String, dynamic>? pickMainSleep(
      List<Map<String, dynamic>>? candidates,
      Map<String, dynamic>? rec,
    ) {
      if (candidates == null || candidates.isEmpty) return null;
      final recSleepId = rec?['sleep_id']?.toString().trim();
      if (recSleepId != null && recSleepId.isNotEmpty) {
        for (final s in candidates) {
          if (s['id']?.toString().trim() == recSleepId) return s;
        }
      }
      var best = candidates.first;
      for (final s in candidates.skip(1)) {
        final sScored = s['score_state'] == 'SCORED';
        final bestScored = best['score_state'] == 'SCORED';
        if (sScored != bestScored) {
          if (sScored) best = s;
        } else if (_recordUpdatedMs(s) > _recordUpdatedMs(best)) {
          best = s;
        }
      }
      return best;
    }

    // Either foreign key can join a record, but an explicit conflict on
    // the other key must never attach a recovery to a different night.
    bool matchesSleep(Map<String, dynamic> recovery, Map<String, dynamic> sleep) {
      final sid = recovery['sleep_id']?.toString().trim();
      final cid = _asInt(recovery['cycle_id']);
      final sleepCycle = _asInt(sleep['cycle_id']);
      return (sid == null || sid.isEmpty || sid == sleep['id']?.toString().trim()) &&
          (cid == null || sleepCycle == null || cid == sleepCycle);
    }

    final units = <({
      Map<String, dynamic>? cycle,
      Map<String, dynamic>? sleep,
      Map<String, dynamic>? recovery,
    })>[];
    final usedSleepIds = <String>{};
    final usedRecoveryKeys = <String>{};

    for (final entry in cyclesById.entries) {
      final cid = entry.key;
      final cycle = entry.value;
      var rec = recoveriesByCycle[cid];
      final sleep = pickMainSleep(sleepsByCycle[cid], rec);
      if (sleep != null) {
        final sid = sleep['id']!.toString().trim();
        usedSleepIds.add(sid);
        if (rec == null || !matchesSleep(rec, sleep)) {
          rec = recoveriesBySleep[sid];
          if (rec != null && !matchesSleep(rec, sleep)) rec = null;
        }
      }
      if (rec != null) usedRecoveryKeys.add(_recoveryDedupKey(rec));
      units.add((cycle: cycle, sleep: sleep, recovery: rec));
    }

    for (final entry in sleepsById.entries) {
      if (usedSleepIds.contains(entry.key)) continue;
      final sleep = entry.value;
      final cid = _asInt(sleep['cycle_id']);
      var rec = recoveriesBySleep[entry.key];
      if (rec != null && !matchesSleep(rec, sleep)) rec = null;
      if (rec == null && cid != null) {
        final candidate = recoveriesByCycle[cid];
        if (candidate != null &&
            matchesSleep(candidate, sleep) &&
            !usedRecoveryKeys.contains(_recoveryDedupKey(candidate))) {
          rec = candidate;
        }
      }
      if (rec != null) usedRecoveryKeys.add(_recoveryDedupKey(rec));
      units.add((cycle: null, sleep: sleep, recovery: rec));
    }

    final days = <String, Map<String, dynamic>>{};
    final cycleDates = <int, String>{};
    final cycleWindows = <({int start, int end, String date})>[];
    final incomplete = <String>{};
    final dayMeta = <String, ({int rank, int updatedMs})>{};

    for (final unit in units) {
      final cycle = unit.cycle;
      final sleep = unit.sleep;
      final rec = unit.recovery;

      // Wake date from sleep end + offset, else cycle midpoint + offset.
      // Missing or invalid offsets MUST NOT silently fall back to phone zone.
      String? date;
      if (sleep != null) {
        final sleepEnd = _parseIsoSec(sleep['end']);
        final sleepTz = sleep['timezone_offset'];
        Duration? off;
        if (sleepTz is String) {
          off = zoneOffset(sleepTz);
        } else if (sleepTz == null && cycle != null) {
          final cycleTz = cycle['timezone_offset'];
          if (cycleTz is String) off = zoneOffset(cycleTz);
        }
        if (sleepEnd != null && off != null) {
          date = _wallDateLabel(sleepEnd, off);
        }
      } else if (cycle != null) {
        final start = _parseIsoSec(cycle['start']);
        final end = _parseIsoSec(cycle['end']);
        final cycleTz = cycle['timezone_offset'];
        final off = cycleTz is String ? zoneOffset(cycleTz) : null;
        if (start != null && off != null) {
          final mid = (end != null && end > start)
              ? (start + end) ~/ 2
              : start + 12 * 3600;
          date = _wallDateLabel(mid, off);
        }
      }
      if (date == null) continue;

      final id = _asInt(cycle?['id'] ?? sleep?['cycle_id']);
      if (id != null) cycleDates[id] = date;
      final start = _parseIsoSec(cycle?['start']);
      final end = _parseIsoSec(cycle?['end']);
      if (start != null && end != null && end > start) {
        cycleWindows.add((start: start, end: end, date: date));
        if ((fromUtc != null && start * 1000 < fromUtc.millisecondsSinceEpoch) ||
            (beforeUtc != null && end * 1000 > beforeUtc.millisecondsSinceEpoch)) {
          incomplete.add(date);
        }
      } else if (fromUtc != null || beforeUtc != null) {
        incomplete.add(date);
      }
      final fields = <String, dynamic>{};

      if (cycle != null) {
        final scoreObj = cycle['score'];
        final score = scoreObj is Map ? Map<String, dynamic>.from(scoreObj) : null;
        final topSteps = _finiteNonNeg(cycle['step_count']);
        final scoreSteps = cycle['score_state'] == 'SCORED'
            ? _finiteNonNeg(score?['step_count'])
            : null;
        final steps = topSteps ?? scoreSteps;
        if (steps != null) fields['steps'] = steps.round();

        if (cycle['score_state'] == 'SCORED' && score != null) {
          final strain = _finiteNonNeg(score['strain']);
          if (strain != null && strain <= 21) fields['strain'] = strain;
          final kj = _finiteNonNeg(score['kilojoule']);
          if (kj != null) fields['caloriesTotal'] = kj / 4.184;
        }
      }

      if (rec != null && rec['score_state'] == 'SCORED' && rec['score'] is Map) {
        final score = Map<String, dynamic>.from(rec['score'] as Map);
        final calibrating = score['user_calibrating'] == true;
        if (!calibrating) {
          final rv = _pct(_finiteNum(score['recovery_score']), 0);
          if (rv != null) fields['recovery'] = rv;
        }
        final rhr = _finitePos(score['resting_heart_rate']);
        if (rhr != null) fields['rhr'] = rhr;
        final rmssd = _finiteNonNeg(score['hrv_rmssd_milli']);
        if (rmssd != null) fields['rmssd'] = rmssd;
        final spo2 = _pct(_finiteNum(score['spo2_percentage']), 70);
        if (spo2 != null) fields['spo2'] = spo2;
        final skinC = _finiteNum(score['skin_temp_celsius']);
        if (skinC != null) fields['skinC'] = skinC;
      }

      if (sleep != null &&
          sleep['score_state'] == 'SCORED' &&
          sleep['score'] is Map) {
        final score = Map<String, dynamic>.from(sleep['score'] as Map);
        final onset = _parseIsoSec(sleep['start']);
        final wake = _parseIsoSec(sleep['end']);
        if (onset != null) fields['sleepOnset'] = onset;
        if (wake != null) fields['sleepWake'] = wake;

        final resp = _finitePos(score['respiratory_rate']);
        if (resp != null) fields['resp'] = resp;
        final eff = _pct(_finiteNum(score['sleep_efficiency_percentage']), 0);
        if (eff != null) fields['effPct'] = eff;
        final perf = _pct(_finiteNum(score['sleep_performance_percentage']), 0);
        if (perf != null) fields['performancePct'] = perf;
        final cons = _pct(_finiteNum(score['sleep_consistency_percentage']), 0);
        if (cons != null) fields['consistencyPct'] = cons;

        if (score['stage_summary'] is Map) {
          final ss = Map<String, dynamic>.from(score['stage_summary'] as Map);
          final inBed = _milliToMinNonNeg(ss['total_in_bed_time_milli']);
          final awake = _milliToMinNonNeg(ss['total_awake_time_milli']);
          final light = _milliToMinNonNeg(ss['total_light_sleep_time_milli']);
          final deep = _milliToMinNonNeg(ss['total_slow_wave_sleep_time_milli']);
          final rem = _milliToMinNonNeg(ss['total_rem_sleep_time_milli']);
          if (inBed != null) fields['inBedMin'] = inBed;
          if (awake != null) fields['awakeMin'] = awake;
          if (light != null) fields['lightMin'] = light;
          if (deep != null) fields['deepMin'] = deep;
          if (rem != null) fields['remMin'] = rem;
          // Sum all three observed sleeping stages only when all three exist;
          // total_no_data_time_milli is excluded and missing stages are never
          // fabricated.
          if (light != null && deep != null && rem != null) {
            fields['asleepMin'] = light + deep + rem;
          }
        }

        if (score['sleep_needed'] is Map) {
          final sn = Map<String, dynamic>.from(score['sleep_needed'] as Map);
          final baseMin = _milliToMinNonNeg(sn['baseline_milli']);
          final debtMin = _milliToMinFinite(sn['need_from_sleep_debt_milli']);
          final strainMin =
              _milliToMinFinite(sn['need_from_recent_strain_milli']);
          final napSignedMin =
              _milliToMinFinite(sn['need_from_recent_nap_milli']);
          if (baseMin != null &&
              debtMin != null &&
              strainMin != null &&
              napSignedMin != null) {
            final totalNeed = baseMin + debtMin + strainMin + napSignedMin;
            if (totalNeed > 0) fields['needMin'] = totalNeed;
          }
          if (debtMin != null && debtMin >= 0) fields['debtMin'] = debtMin;
          if (baseMin != null) fields['baselineNeedMin'] = baseMin;
          if (strainMin != null) fields['strainNeedMin'] = strainMin;
          if (debtMin != null) fields['debtNeedMin'] = debtMin;
          if (napSignedMin != null) fields['napCreditMin'] = napSignedMin;
          final nested = <String, num>{
            'baseline_min': ?baseMin,
            'need_from_sleep_debt_min': ?debtMin,
            'need_from_recent_strain_min': ?strainMin,
            'need_from_recent_nap_min': ?napSignedMin,
          };
          if (nested.isNotEmpty) fields['sleepNeeded'] = nested;
        }
      }

      if (fields.isEmpty) continue;

      final rank = (sleep != null && sleep['score_state'] == 'SCORED' ? 2 : 0) +
          (rec != null && rec['score_state'] == 'SCORED' ? 2 : 0) +
          (cycle != null && cycle['score_state'] == 'SCORED' ? 1 : 0);
      var updatedMs = 0;
      for (final r in [cycle, sleep, rec]) {
        if (r != null) {
          final ms = _recordUpdatedMs(r);
          if (ms > updatedMs) updatedMs = ms;
        }
      }
      // Do not splice conflicting nights onto the same date: keep the winner.
      final prev = dayMeta[date];
      if (prev == null ||
          rank > prev.rank ||
          (rank == prev.rank && updatedMs >= prev.updatedMs)) {
        days[date] = fields;
        dayMeta[date] = (rank: rank, updatedMs: updatedMs);
      }
    }

    final workoutsById = <String, Map<String, dynamic>>{};
    for (final w in workouts) {
      inspectMeta(w);
      final id = w['id']?.toString().trim();
      final key = (id != null && id.isNotEmpty)
          ? id
          : 'start:${w['start'] ?? ''}';
      _putLatest(workoutsById, key, w);
    }

    final mappedWorkouts = <WhoopWorkoutRecord>[];
    final apiZonesByDate = <String, ({double z13, double z45})>{};
    // Sync requests are bounded. A partial first/last cycle could overwrite
    // a complete ZIP total with zero or only the tail of a workout day.
    var unknownDate = false;
    for (final w in workoutsById.values) {
      final start = _parseIsoSec(w['start']);
      final tz = w['timezone_offset'];
      final off = tz is String ? zoneOffset(tz) : null;
      // An after-midnight workout can still belong to yesterday's cycle.
      // Use the same wake label as recovery, even across offset changes.
      String? date = cycleDates[_asInt(w['cycle_id'])];
      if (date == null && start != null) {
        for (final window in cycleWindows) {
          if (window.start <= start && start < window.end) {
            date = window.date;
            break;
          }
        }
        if (off != null) date ??= _wallDateLabel(start, off);
      }
      final scoreObj = w['score'];
      final scored = w['score_state'] == 'SCORED';
      final rawZones = scored && scoreObj is Map
          ? scoreObj['zone_durations'] ?? scoreObj['zone_duration']
          : null;
      final zones = rawZones is Map
          ? _splitZones([
              for (final n in const ['one', 'two', 'three', 'four', 'five'])
                _milliToMinNonNeg(rawZones['zone_${n}_milli']),
            ])
          : null;
      if (date == null) {
        unknownDate = true;
      } else if (zones == null || start == null) {
        incomplete.add(date);
      } else {
        final prev = apiZonesByDate[date];
        apiZonesByDate[date] = (
          z13: (prev?.z13 ?? 0) + zones.z13,
          z45: (prev?.z45 ?? 0) + zones.z45,
        );
      }
      if (!scored || start == null) continue;
      final rawEnd = _parseIsoSec(w['end']);
      final end = rawEnd != null && rawEnd >= start ? rawEnd : null;
      final sport = (w['sport_name'] as String?)?.trim() ?? '';
      double? kcal;
      double? strain;
      int? maxHr;
      if (w['score'] is Map) {
        final score = Map<String, dynamic>.from(w['score'] as Map);
        final kj = _finiteNonNeg(score['kilojoule']);
        if (kj != null) kcal = kj / 4.184;
        final st = _finiteNonNeg(score['strain']);
        if (st != null && st <= 21) strain = st;
        final mh = _finitePos(score['max_heart_rate']);
        if (mh != null) maxHr = mh.round();
      }
      mappedWorkouts.add((
        start: start,
        end: end,
        sport: sport,
        kcal: kcal,
        strain: strain,
        maxHr: maxHr,
      ));
    }
    mappedWorkouts.sort((a, b) => a.start.compareTo(b.start));

    final closedDates = {for (final window in cycleWindows) window.date};
    apiZonesByDate.removeWhere((d, _) => incomplete.contains(d) ||
        ((fromUtc != null || beforeUtc != null) && !closedDates.contains(d)));
    if (apiZonesByDate.isNotEmpty && !unknownDate) {
      for (final entry in days.entries) {
        if (incomplete.contains(entry.key)) continue;
        if (!closedDates.contains(entry.key) && !apiZonesByDate.containsKey(entry.key)) {
          continue;
        }
        final z = apiZonesByDate[entry.key];
        entry.value['zone13Min'] = z?.z13 ?? 0.0;
        entry.value['zone45Min'] = z?.z45 ?? 0.0;
        entry.value['workoutsZonesImported'] = true;
      }
      for (final entry in apiZonesByDate.entries) {
        days.putIfAbsent(
          entry.key,
          () => {
            'zone13Min': entry.value.z13,
            'zone45Min': entry.value.z45,
            'workoutsZonesImported': true,
          },
        );
      }
    }

    return (
      days: days,
      workouts: mappedWorkouts,
      userId: userId,
      multipleAccounts: multipleAccounts,
      earliestPendingUtc: earliestPendingUtc,
    );
  }

  // ── parsing helpers ──────────────────────────────────────────────────────────

  static _Kind _classify(Map<String, int> col) {
    bool has(String k) => col.containsKey(k);
    if (has('activity name') || has('workout start time')) return _Kind.workout;
    if (has('question text') && has('answered yes')) return _Kind.journal;
    if (has('recovery score %') ||
        has('asleep duration (min)') ||
        has('day strain') ||
        has('sleep onset')) {
      return _Kind.day;
    }
    return _Kind.unknown;
  }

  /// The export writes wall-clock times with no offset ("2024-03-09 23:10:00")
  /// and puts the offset they were recorded in in a separate column.
  static const List<String> _zoneCols = ['cycle timezone', 'timezone'];

  /// "UTC+01:00" / "UTC-0800" / "GMT+5:30" / "+01:00" / "UTC" → its offset
  /// from UTC; null for anything else (blank, an IANA name we can't resolve
  /// without a tz database), which falls back to the phone's own zone.
  @visibleForTesting
  static Duration? zoneOffset(String tz) {
    final t = tz.trim().toUpperCase();
    if (t == 'UTC' || t == 'GMT' || t == 'Z') return Duration.zero;
    final m = RegExp(r'^(?:UTC|GMT)?\s*([+-])(\d{1,2})(?::?(\d{2}))?$').firstMatch(t);
    if (m == null) return null;
    final h = int.parse(m.group(2)!);
    final min = int.parse(m.group(3) ?? '0');
    if (h > 14 || min > 59) return null;
    final d = Duration(hours: h, minutes: min);
    return m.group(1) == '-' ? -d : d;
  }

  static String _wallDateLabel(int epochSec, Duration off) {
    final w = DateTime.fromMillisecondsSinceEpoch(epochSec * 1000, isUtc: true)
        .add(off);
    String two(int x) => x.toString().padLeft(2, '0');
    return '${w.year.toString().padLeft(4, '0')}-${two(w.month)}-${two(w.day)}';
  }

  /// Lenient timestamp → unix seconds. Handles ISO ("2024-01-15T06:30:12Z" /
  /// "+00:00"), the export's "2024-01-15 06:30:12", and "+0000" offsets.
  ///
  /// An offset-less time is read in [zone] (the row's "Cycle timezone") when
  /// that parses. Reading it in the phone's current zone instead put every
  /// night or workout recorded elsewhere at the wrong instant — a Paris night
  /// imported in Los Angeles landed in Apple Health nine hours late.
  @visibleForTesting
  static int? parseExportTs(String s, {String zone = ''}) {
    if (s.isEmpty) return null;
    var t = s.trim();
    // Normalise "+0000" → "+00:00" so DateTime.parse accepts it.
    final m = RegExp(r'([+-]\d{2})(\d{2})$').firstMatch(t);
    if (m != null) t = '${t.substring(0, m.start)}${m.group(1)}:${m.group(2)}';
    final off = zoneOffset(zone);
    final hasOwnOffset = RegExp(r'(Z|[+-]\d{2}:\d{2})$').hasMatch(t);
    if (off != null && !hasOwnOffset) {
      final asUtc = DateTime.tryParse('${t}Z');
      if (asUtc != null) return asUtc.subtract(off).millisecondsSinceEpoch ~/ 1000;
    }
    final dt = DateTime.tryParse(t);
    if (dt != null) return dt.millisecondsSinceEpoch ~/ 1000;
    // Fallback: pull a yyyy-mm-dd and treat as midnight in the row's zone
    // (local midnight when it has none).
    final d = RegExp(r'(\d{4})-(\d{2})-(\d{2})').firstMatch(t);
    if (d != null) {
      final y = int.parse(d.group(1)!);
      final mo = int.parse(d.group(2)!);
      final da = int.parse(d.group(3)!);
      final mid = off != null
          ? DateTime.utc(y, mo, da).subtract(off)
          : DateTime(y, mo, da);
      return mid.millisecondsSinceEpoch ~/ 1000;
    }
    return null;
  }

  /// "Energy burned" is exported in kcal by some WHOOP locales and in
  /// kilojoules by others. The unit comes from the COLUMN HEADER that matched,
  /// never from the magnitude of the value: the old `v > 4000 ? v / 4.184 : v`
  /// heuristic silently rewrote a real 4,500 kcal day (an ultra, a long ride)
  /// as 1,076 kcal, and that number then flowed into `metric_series` and into
  /// Apple Health / Health Connect as active energy.
  ///
  /// If the header carries no unit at all, the value is genuinely ambiguous and
  /// we drop it rather than guess — a missing calorie figure is honest, a
  /// wrong one is not.
  static num? _kcal(String s, String header) {
    final v = double.tryParse(s);
    if (v == null) return null;
    final h = header.toLowerCase();
    if (h.contains('kj') || h.contains('kilojoule')) return v / 4.184;
    if (h.contains('cal')) return v; // cal / kcal / kilocalories
    return null;
  }

  /// WHOOP activity names spelt as this app's stored `sessions.type` keys
  /// (`Activity.typeKey`: lower case, spaces as underscores). Storing WHOOP's
  /// raw name kept the space in 'mountain biking' and WHOOP's own words for
  /// things the catalogue names differently, so the health export fell
  /// through to OTHER for every weightlifting session (#184 again, through
  /// the importer) and the workout list found no catalogue entry for them.
  static const Map<String, String> _whoopActivityAliases = {
    'weightlifting': 'weight_training',
    'strength_trainer': 'weight_training',
    'functional_fitness': 'functional',
    'spin': 'indoor_bike',
    'hiking/rucking': 'hiking',
    'rock_climbing': 'climbing',
  };

  @visibleForTesting
  static String activityTypeKey(String s) {
    final t = s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '_');
    if (t.isEmpty) return 'other';
    return _whoopActivityAliases[t] ?? t;
  }

  /// Read a CSV via the repo's one RFC 4180 parser ([parseCsv],
  /// journal_csv_import). The line-based reader that lived here split records
  /// on newlines BEFORE quote-parsing, so a quoted WHOOP field containing an
  /// embedded newline (free-text activity names/notes) was torn into two
  /// malformed records — quote state cannot survive a LineSplitter. Lenient
  /// decode preserved: a WHOOP export saved under a non-UTF-8 locale should
  /// lose a character, not the whole import. Blank lines are dropped, as the
  /// old reader did.
  static Future<List<List<String>>> _readCsv(String path) =>
      Isolate.run(() => _parseCsvFile(path));

  static Future<List<List<String>>> _parseCsvFile(String path) async {
    final bytes = await File(path).readAsBytes();
    final text = const Utf8Decoder(allowMalformed: true).convert(bytes);
    return [
      for (final r in parseCsv(text))
        if (r.length != 1 || r.single.isNotEmpty) r,
    ];
  }
}

enum _Kind { day, workout, journal, unknown }

typedef _WorkoutZoneSample = ({
  int? cycleStart,
  int? cycleEnd,
  int workoutStart,
  String zone,
  _ZoneSplit? minutes,
});

typedef _ZoneSplit = ({double z13, double z45});

typedef _JournalBucket = ({Set<String> tags, Set<String> notes, Set<int> lags});

typedef _JournalRowSample = ({
  int cycleStart,
  int? cycleEnd,
  String zone,
  String? tag,
  bool answered,
  String note,
});

/// Outcome of one day row: written, deliberately kept (a real derived day
/// already exists for that date), or unusable (no parseable anchor timestamp).
enum _DayWrite { written, keptExisting, unusable }
