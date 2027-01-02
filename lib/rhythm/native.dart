import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import '../ui2/pairing/whoop_firmware_warning.dart';
// iPhone-facing adapter. HomeLoad owns the day, sync and headline lifecycle.
// Keep the optional timeline off that critical path.
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:openstrap_analytics/onehz.dart' as ana;
import 'package:provider/provider.dart';

import '../compute/profile.dart' show Profile;
import '../data/day_label.dart';
import '../data/db.dart' show LocalDb;
import '../data/journal_fields.dart' show formatMinuteOfDay;
import '../data/local_repository.dart';
import '../data/local_repository_impl.dart' show LocalRepositoryImpl;
import '../l10n/app_localizations.dart';
import '../state/app_state.dart';
import '../state/units_controller.dart';
import '../state/vitals_only.dart';
import '../theme/theme_switcher.dart' show themedRoute;
import '../ui2/revision.dart';
import '../ui2/activity/strength_progress.dart' show StrengthProgressScreen;
import '../ui2/activity/zones.dart' show ZonesDetail;
import '../ui2/screens/circadian_detail.dart' show CircadianDetail;
import '../ui2/screens/health_screen.dart' show HealthScreen, skinTempText;
import '../ui2/screens/metric_detail.dart' show MetricDetail;
import '../ui2/trend.dart' show UsualRange, usualRangeFor;
import '../ui2/activity/day_strain.dart';
import '../ui2/activity/picker.dart';
import '../ui2/live_hr.dart';
import '../ui2/profile/alarm.dart';
import '../ui2/profile/devices.dart';
import '../ui2/profile/profile.dart';
import '../ui2/screens/coach.dart';
import '../ui2/screens/day_steps.dart';
import '../ui2/screens/day_timeline.dart';
import '../ui2/screens/home_screen.dart';
import '../ui2/screens/journal_compose.dart';
import '../ui2/screens/log_workout.dart';
import 'live_stress.dart';
import 'strength_duration.dart';
import '../ui2/screens/readiness_detail.dart';
import '../ui2/screens/sleep_detail.dart';
import '../ui2/screens/workout_screen.dart';
import 'hubs.dart';
import '../ui2/profile/data.dart' show DataScreen, DataSection;
import '../ui2/screens/wellness_screen.dart' show WellnessScreen;
import '../ui2/screens/calm_breathing.dart' show CalmBreathing;
import '../ui2/app_shell.dart' show ShellDomain;
import 'compare.dart';
import 'calibration.dart';
import 'model_reader.dart';
import 'model_settings.dart';
import 'band_model.dart';
import 'dashboard.dart';
import 'day.dart';
import 'face.dart';
import 'healthspan.dart' show Healthspan, Pillar;
import 'healthspan_reader.dart';
import 'healthspan_view.dart' show HealthspanDetailScreen;
import 'journal_impact.dart';
import 'journal_impact_view.dart';
import 'muscular_load.dart' show blendedStrain, readDayMuscularPoints;
import 'open_models.dart' show scheduleOverlap;
import 'parity_copy.dart';
import 'seed.dart';
import 'seed_copy.dart';
import 'seed_view.dart' show SeedRecoveryBadge, showSeedExplainer;
import 'sleep_coach.dart';
import 'sleep_coach_view.dart';
import 'sleep_journal_copy.dart' show journalImpactTitle;
import 'strength_view.dart' show StrainCompositionPanel;
import 'stress_cache.dart';
import 'stress_day.dart';
import 'whoop_connect.dart' show WhoopConnectScreen;
import 'whoop_ref.dart' show backfillWhoopRefFromImports;

export 'strength_duration.dart' show strengthDuration;

Future<List<TrendDay>> _week(LocalRepository repo, String day) async {
  final from = localDayStartSec(dayLabelBefore(day, 6)!)!,
      to = localDayEndSec(day)!;
  Future<Map<String, num>> values(String metric) async {
    try {
      final points = pointsOf(await repo.getChart(metric, from: from, to: to));
      return {
        for (final p in points)
          if (p.t >= from && p.t < to && p.v.isFinite)
            dayLabelOf(DateTime.fromMillisecondsSinceEpoch(p.t * 1000)): p.v,
      };
    } catch (_) {
      return {};
    }
  }

  final list = await Future.wait([
    values('sleep'),
    values('recovery'),
    values('strain'),
  ]);
  return [for (int n = 6; n >= 0; n--) dayLabelBefore(day, n)!]
      .map(
        (d) => (
          day: d,
          sleep: list[0][d],
          recovery: list[1][d],
          strain: list[2][d],
        ),
      )
      .toList();
}

Map<String, NightTiming> nightTimings(
  List<Map<String, dynamic>> rows,
  String day,
) {
  final from = dayLabelBefore(day, 6);
  if (from == null) return const {};
  final accepted = <String, NightTiming>{};
  for (final row in rows) {
    final date = row['date'], onset = row['onset_ts'], wake = row['wake_ts'];
    if (date is! String ||
        date.compareTo(from) < 0 ||
        date.compareTo(day) > 0 ||
        onset is! int ||
        wake is! int ||
        wake <= onset ||
        wake - onset > 86400) {
      continue;
    }
    final start = localDayStartSec(date), end = localDayEndSec(date);
    if (start == null || end == null || wake < start || wake >= end) continue;
    accepted[date] = (onset: onset, wake: wake);
  }
  return accepted;
}

class DayExtras {
  final List<TrendDay> week;
  final Map<String, NightTiming> nights;
  final int? strengthMin;
  final List<Entry> entries;
  final DayGraph graph;
  final List<int>? zones;
  final num? stress, efficiency, oxygen;
  final String? level;
  final bool failed;

  /// The cached 5-minute stress curve of the day.
  final StressDay? stressDay;

  /// Scored lifting of the day; null without a usable strength session.
  final double? muscularPoints;

  /// Days of the shown week with a saved journal entry. Null when unread.
  final Set<String>? journalDays;

  /// Stored blood oxygen of the days before this one, oldest first.
  final List<double> oxygenPrior;

  /// Published Recovery estimates: the day's own, and the shown week's.
  final SeedRecovery? seed;
  final Map<String, double> weekSeeds;

  /// False when there is too little recent WHOOP history to estimate from.
  final bool whoopHistory;

  /// True when at least 14 recent WHOOP nights with Recovery signals exist.
  final bool whoopBaselineReady;
  const DayExtras({
    this.stressDay,
    this.muscularPoints,
    this.journalDays,
    this.oxygenPrior = const [],
    this.seed,
    this.weekSeeds = const {},
    this.whoopHistory = true,
    this.whoopBaselineReady = false,
    this.week = const [],
    this.nights = const {},
    this.strengthMin,
    this.entries = const [],
    this.graph = const DayGraph(),
    this.zones,
    this.stress,
    this.oxygen,
    this.efficiency,
    this.level,
    this.failed = false,
  });

  DayExtras _with({
    StressDay? stressDay,
    SeedRecovery? seed,
    Map<String, double>? weekSeeds,
    bool? whoopHistory,
    bool? whoopBaselineReady,
  }) => DayExtras(
    week: week,
    nights: nights,
    strengthMin: strengthMin,
    entries: entries,
    graph: graph,
    zones: zones,
    stress: stress,
    oxygen: oxygen,
    efficiency: efficiency,
    level: level,
    failed: failed,
    muscularPoints: muscularPoints,
    journalDays: journalDays,
    oxygenPrior: oxygenPrior,
    stressDay: stressDay ?? this.stressDay,
    seed: seed,
    weekSeeds: weekSeeds ?? this.weekSeeds,
    whoopHistory: whoopHistory ?? this.whoopHistory,
    whoopBaselineReady: whoopBaselineReady ?? this.whoopBaselineReady,
  );

  static Future<DayExtras> read(
    LocalRepository repo,
    String day,
    AppLocalizations? l,
  ) => repo.sharingDayReads(() async {
    // Some repository queries can serve the latest complete bundle while
    // today's is pending. Check the served date before using any of them.
    final timeline = await repo.getDayTimeline(day);
    if (timeline['date'] != day) return const DayExtras();
    final sessions =
        (timeline['sessions'] as List?)?.whereType<Map>() ?? const <Map>[];
    // Build each session's moment together with its original row. Overlapping
    // sessions can share a timestamp or a sport, so neither is an identity.
    final moments = <(Moment, Map?)>[
      for (final m in dayMoments(
        timeline: {
          for (final key in ['sleep', 'naps']) key: timeline[key],
        },
        l: l,
      ))
        (m, null),
      for (final session in sessions)
        for (final m in dayMoments(
          timeline: {
            'sessions': [session],
          },
          l: l,
        ))
          (m, session),
    ]..sort((a, b) => b.$1.at.compareTo(a.$1.at));
    // Optional detail reads must not take down a successful timeline.
    Future<T?> optional<T>(Future<T> Function() read) async {
      try {
        return await read();
      } catch (_) {
        return null;
      }
    }

    final stress =
        (await optional(() => repo.getDayStress(day)))?['stress'] as Map?;
    final night = await optional(() => repo.getDaySleepV2(day));
    final graph = dayGraph(timeline);
    final start = graph.dayStart;
    final local = repo is LocalRepositoryImpl;
    final cached = local ? await optional(() => readStressDay(day)) : null;
    final windows = await optional(
      () => repo.sleepWindows(days: 7, before: dayLabelBefore(day, -1)),
    );
    return DayExtras(
      stressDay: cached,
      muscularPoints: local
          ? await optional<double?>(() => readDayMuscularPoints(day))
          : null,
      journalDays: await optional(() => _journalDays(repo, day)),
      oxygenPrior: await optional(() => _oxygenBefore(repo, day)) ?? const [],
      nights: nightTimings(windows ?? const [], day),
      strengthMin: start == null
          ? null
          : strengthDuration(
              timeline['sessions'] as List?,
              start,
              start + graph.hr.length * 60,
            ),
      week: await _week(repo, day),
      entries: [
        for (final (m, session) in moments)
          (
            session: session,
            icon: m.icon,
            name: m.title,
            time: m.detail,
            sleep: m.icon == LucideIcons.moon,
          ),
      ],
      graph: graph,
      zones: await optional<List<int>?>(() => repo.getDayZoneMinutes(day)),
      oxygen: (await measuredSpo2On(repo, day)).value,
      stress: stress?['score'] as num?,
      level: stress?['level'] as String?,
      efficiency: night?['efficiency'] as num?,
    );
  });
}

/// Saved entries of the seven days ending on [day]. A day with only amounts
/// (two coffees) counts, a cleared entry does not.
Future<Set<String>> _journalDays(LocalRepository repo, String day) async {
  final days = [for (int n = 6; n >= 0; n--) dayLabelBefore(day, n)!];
  // The range counts back from today, not from the day on show.
  final back = calendarDaysBetween(DateTime.parse(days.first), DateTime.now());
  final rows = await repo.getJournal(range: '${back + 2}d');
  final out = <String>{
    for (final r in rows)
      if (r['date'] case final String d
          when days.contains(d) &&
              ((r['tags'] as List?)?.isNotEmpty == true ||
                  (r['note'] as String?)?.trim().isNotEmpty == true))
        d,
  };
  for (final d in days) {
    if (!out.contains(d) && (await repo.getJournalMetrics(d)).isNotEmpty) {
      out.add(d);
    }
  }
  return out;
}

Future<List<double>> _oxygenBefore(LocalRepository repo, String day) async {
  final from = localDayStartSec(dayLabelBefore(day, 61)!)!,
      to = localDayStartSec(day)!;
  return [
    for (final p in pointsOf(await repo.getChart('spo2', from: from, to: to)))
      if (p.t < to && p.v.isFinite && p.v > 0 && p.v <= 100) p.v.toDouble(),
  ];
}

Comparison? _comparison(num? value, UsualRange? range, [int decimals = 0]) {
  if (value == null ||
      !value.isFinite ||
      range == null ||
      !range.lo.isFinite ||
      !range.hi.isFinite) {
    return null;
  }
  return (
    range: '${figure(range.lo, decimals)}–${figure(range.hi, decimals)}',
    direction: value < range.lo
        ? -1
        : value > range.hi
        ? 1
        : 0,
  );
}

/// The night's skin temperature against its own baseline. Both are in the
/// sensor's raw unit, so the edges are never shown; [shift] is the signed
/// change on screen and gives the direction.
Comparison? _temperature(Object? block, num? shift) {
  final range = UsualRange.fromBaseline(block);
  final value = block is Map ? block['value'] : null;
  if (range == null || value is! num || !value.isFinite) return null;
  final inside = value >= range.lo && value <= range.hi;
  return (
    range: '',
    direction: inside
        ? 0
        : shift != null && shift != 0
        ? shift.sign.toInt()
        : value < range.lo
        ? -1
        : 1,
  );
}

DayReadings readingsOf(
  HomeData d,
  DayExtras extra, {
  UnitsController? units,
  Map<String, double> shifts = const {},
  Projection? projection,
  ModelSettings settings = const ModelSettings(),
  bool today = false,
  SeedRecovery? seed,
  bool whoopBaselineReady = false,
  double? muscularPoints,
  bool vitalsOnly = false,
}) {
  final settled =
      d.heldOverNight == null &&
      !d.sleepProvisional &&
      d.recoveryState != 'night_in_progress' &&
      d.recoveryState != 'provisional';
  final readiness = d.recoveryState == 'night_in_progress'
      ? null
      : d.readiness.value;
  final left = d.readiness.needMoreNights;
  final vendor = settled ? d.whoopExport : null;
  final effPct = vendor?['efficiency'];
  final skinC = vendor?['whoop_skin_c']?.toDouble();
  final delta =
      settled && !d.skinTempProvisional && d.skinTemp?['provisional'] != true
      ? skinTempText(d.skinTemp, units: units)
      : null;
  final oxygen = vendor?['spo2'] ?? d.spo2.value ?? extra.oxygen;
  final ranges = settled && !d.baselinesFailed ? d.baselines : null;
  final model =
      settled && vendor == null && projection != null && !d.hrvProvisional
      ? settings.project(projection, today: today)
      : null;
  Comparison? personal(num? value, String key, bool early, [int places = 0]) =>
      early
      ? null
      : _comparison(value, UsualRange.fromBaseline(ranges?[key]), places);
  final shownOxygen = settled && oxygen != null && oxygen > 0 && oxygen <= 100
      ? oxygen
      : null;
  return DayReadings(
    vitalsOnly: vitalsOnly,
    nativeDay: d.whoopExport == null,
    seed: !vitalsOnly && seed != null && homeEligibleForSeed(seed.day, d)
        ? (
            score: seed.score,
            note: kSeedDialNote,
            explanation: kSeedEstimateDisclosure,
          )
        : null,
    whoopBaselineReady: !vitalsOnly &&
        whoopBaselineReady &&
        d.recoveryState != 'night_in_progress',
    seedTag: kSeedEstimateLabel,
    weekSeeds: vitalsOnly ? const {} : extra.weekSeeds,
    muscularPoints: vitalsOnly ? null : muscularPoints,
    blended: vitalsOnly ? null : blendedStrain(d.strain.value, muscularPoints),
    stressDay: extra.stressDay,
    journalDays: extra.journalDays,
    shifts: settled && vendor == null && !settings.enabled ? shifts : const {},
    openScores: model?.values ?? const {},
    fittedScores: model?.corrected ?? const {},
    openTarget: projection?.target,
    openConsistency: projection?.consistency,
    openCoverage: projection?.cycle?.coverage,
    week: extra.week,
    nights: settled ? extra.nights : const {},
    strengthMin: extra.strengthMin,
    // An empty effective curve can mean every measured slot was excluded.
    // Never bypass the workout/motion masks by rescoring the raw beats.
    recentStress: extra.stressDay?.points.lastOrNull,
    performance: vendor?['whoop_performance_pct'],
    consistency: vendor?['whoop_consistency_pct'],
    sleepDebt: vendor?['whoop_debt_min'],
    exportedRecovery: readiness != null && vendor?['readiness'] == readiness,
    exportedStrain:
        d.strain.value != null && vendor?['strain'] == d.strain.value,
    oxygen: shownOxygen,
    temperature: skinC != null
        ? '${figure(units?.tempValue(skinC) ?? skinC, 1)} ${units?.tempUnit ?? '°C'}'
        : delta == null
        ? null
        : '${delta.value} ${delta.unit}',
    absoluteTemp: skinC != null,
    comparisons: [
      personal(d.hrv.value, 'hrv', d.hrvProvisional),
      personal(d.rhr.value, 'resting_hr', d.rhrProvisional),
      personal(d.resp.value, 'resp', d.respProvisional, 1),
      _comparison(
        shownOxygen,
        shownOxygen == null
            ? null
            : usualRangeFor('spo2', [
                ...extra.oxygenPrior,
                shownOxygen.toDouble(),
              ], null),
      ),
      skinC == null && delta != null
          ? _temperature(ranges?['skin_temp'], d.skinTemp?['value'] as num?)
          : null,
    ],
    minutes: d.sleepMin.value,
    need: vendor == null ? d.sleepNeedMin.value : vendor['whoop_need_min'],
    stages: d.sleepStages,
    recovery: readiness,
    provisional: d.recoveryState == 'provisional',
    sleepPending: d.sleepProvisional,
    recoveryReason: d.recoveryState == 'night_in_progress'
        ? 'Sleep is still in progress. Recovery will update after you wake.'
        : left != null
        ? 'Wear your band for $left more ${left == 1 ? 'night' : 'nights'} to establish your baseline.'
        : null,
    strain: d.strain.value,
    target: d.strainTarget?['value'] as num?,
    resting: d.rhr.value,
    hrv: d.hrv.value,
    respiration: d.resp.value,
    steps: d.steps.value,
    energy: d.calories.value,
    bedtime: d.bedtime.value == null
        ? null
        : formatMinuteOfDay(d.bedtime.value!.round()),
    entries: extra.entries,
    pulse: extra.graph.hr,
    midnight: extra.graph.dayStart,
    stress: settled ? extra.stress : null,
    stressLevel: settled ? extra.level : null,
    efficiency: settled && d.sleepMin.value != null
        ? (effPct == null ? extra.efficiency : effPct / 100)
        : null,
    zones: extra.zones,
    extraFailed: extra.failed,
  );
}

class RhythmHome extends StatefulWidget {
  final HomeData data;
  final Widget? streak;
  final String day;
  final List<String> days;
  final ValueChanged<String> goDay;
  final List<Widget> notices;
  final bool loading;
  const RhythmHome({
    super.key,
    required this.data,
    required this.day,
    this.streak,
    required this.days,
    required this.goDay,
    required this.notices,
    required this.loading,
  });
  @override
  State<RhythmHome> createState() => _RhythmHomeState();
}

class _RhythmHomeState extends State<RhythmHome> {
  DayExtras extra = const DayExtras();
  Projection? projection;
  ModelSettings settings = ModelSettings.load();

  /// The day whose open-model read has finished. Until then lifting stays off
  /// the dial, so it never shows a blend that the model then replaces.
  String? _modelled;
  Timer? _alarmTick;
  DateTime? _alarmAt;
  bool openingSession = false;

  Future<void> openSession(Map row) async {
    if (openingSession) return;
    openingSession = true;
    final day = widget.day;
    final route = ModalRoute.of(context);
    try {
      final summary = await savedWorkoutSummary(context.read<AppState>(), row);
      if (!mounted ||
          day != widget.day ||
          route?.isCurrent != true ||
          !TickerMode.valuesOf(context).enabled) {
        return;
      }
      _visit(summary ?? DayTimelineScreen(day: day));
    } finally {
      openingSession = false;
    }
  }

  int generation = 0;
  @override
  void initState() {
    super.initState();
    PersonalDials.revision.addListener(_refreshScores);
    stressCacheRevision.addListener(_readStress);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refresh();
    });
  }

  void _refreshScores() {
    if (!mounted) return;
    setState(() {
      if (!SeedStore.enabled) extra = extra._with(weekSeeds: const {});
      settings = ModelSettings.load();
      projection = null;
      _modelled = null;
    });
    _refresh();
  }

  /// Opens [screen] and reads the day again on the way back: a journal entry or
  /// an edited workout is written without a derive to announce it.
  Future<void> _visit(Widget screen) async {
    await Navigator.of(context).push<void>(
      themedRoute((_) => screen, name: screen.runtimeType.toString()),
    );
    if (mounted) await _refresh();
  }

  Future<void> _readStress() async {
    if (!mounted || repoOf(context) is! LocalRepositoryImpl) return;
    final token = generation, day = widget.day;
    StressDay? next;
    try {
      next = await readStressDay(day);
    } catch (_) {
      return;
    }
    // A refresh that started meanwhile reads the same cache itself.
    if (next == null || !mounted || token != generation) return;
    setState(() => extra = extra._with(stressDay: next, seed: extra.seed));
  }

  /// An alarm that has gone off is not tonight's any more.
  void _watchAlarm(DateTime? at) {
    if (at == _alarmAt) return;
    _alarmAt = at;
    _alarmTick?.cancel();
    final left = at?.difference(DateTime.now());
    _alarmTick = left == null || left.isNegative
        ? null
        : Timer(left + const Duration(seconds: 1), () {
            if (mounted) setState(() {});
          });
  }

  @override
  void dispose() {
    PersonalDials.revision.removeListener(_refreshScores);
    stressCacheRevision.removeListener(_readStress);
    _alarmTick?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(RhythmHome old) {
    super.didUpdateWidget(old);
    if (old.day != widget.day) {
      extra = const DayExtras();
      projection = null;
      _modelled = null;
    }
    if (old.data != widget.data ||
        old.day != widget.day ||
        old.loading != widget.loading) {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    final token = ++generation;
    final repo = repoOf(context);
    if (repo == null || widget.loading) return;
    DayExtras result;
    try {
      result = await DayExtras.read(
        repo,
        widget.day,
        AppLocalizations.of(context),
      );
    } catch (_) {
      result = const DayExtras(failed: true);
    }
    if (!mounted || token != generation) return;
    // Keep the estimates of the same day on screen until they are re-read.
    setState(
      () => extra = result._with(
        seed: extra.seed,
        weekSeeds: extra.weekSeeds,
        whoopHistory: extra.whoopHistory,
        whoopBaselineReady: extra.whoopBaselineReady,
      ),
    );
    if (repo is! LocalRepositoryImpl) return;
    await Future.wait([_readSeed(token), _readModel(token)]);
    if (!mounted || token != generation) return;
    try {
      // Announces itself through stressCacheRevision when something changed.
      await catchUpStressCache();
    } catch (_) {
      // The saved curve stays; the next refresh tries again.
    }
  }

  Future<void> _readSeed(int token) async {
    final day = widget.day, home = widget.data;
    SeedRecovery? seed;
    Map<String, double> week = const {};
    bool history = true;
    bool baselineReady = false;
    try {
      if (SeedStore.enabled) {
        await backfillWhoopRefFromImports();
        if (!mounted || token != generation) return;
        seed = await readSeedRecovery(
          day,
          home: home,
          vitalsOnly: VitalsOnlyMode.instance.on,
        );
        final published = await SeedStore.published(
          dayLabelBefore(day, 6)!,
          dayLabelBefore(day, -1)!,
        );
        week = {for (final e in published.entries) e.key: e.value.score};
        if (seed != null) {
          baselineReady = true;
        } else {
          final refs = await LocalDb.rymeWhoopRef(
            from: dayLabelBefore(day, kSeedWhoopMaxAgeDays),
            before: day,
          );
          history = refs.length >= kSeedLevelMinNights;
          baselineReady = _hasWhoopBaselineSignals(refs);
        }
      }
    } catch (_) {
      seed = null;
      baselineReady = false;
    }
    if (!mounted || token != generation) return;
    setState(
      () => extra = extra._with(
        seed: seed,
        weekSeeds: week,
        whoopHistory: history,
        whoopBaselineReady: baselineReady,
      ),
    );
  }

  static bool _hasWhoopBaselineSignals(List<Map<String, dynamic>> refs) {
    var usable = 0;
    for (final r in refs) {
      final raw = r['json'];
      if (raw is! String || raw.isEmpty) continue;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! Map) continue;
        bool pos(Object? v) => v is num && v.isFinite && v > 0;
        if (pos(decoded['rmssd']) ||
            pos(decoded['rhr']) ||
            pos(decoded['resp'])) {
          usable++;
          if (usable >= ana.readinessCompositeMinBaseline) return true;
        }
      } catch (_) {}
    }
    return false;
  }

  Future<void> _readModel(int token) async {
    if (!settings.enabled) return;
    final day = widget.day;
    Projection? next;
    try {
      final data = await readBandHistory(
        day,
        day,
        cancelled: () => !mounted || token != generation,
      );
      next = data.forDay(day);
    } catch (_) {
      next = null;
    }
    if (mounted && token == generation) {
      setState(() {
        projection = next;
        _modelled = day;
      });
    }
  }

  Future<void> _pick(List<String> days) async {
    final chosen = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(widget.day),
      firstDate: DateTime.parse(days.first),
      lastDate: DateTime.parse(days.last),
      selectableDayPredicate: (d) => days.contains(dayLabelOf(d)),
    );
    if (mounted && chosen != null) widget.goDay(dayLabelOf(chosen));
  }

  @override
  Widget build(BuildContext c) {
    final day = widget.day;
    final now = todayLabel();
    final today = day == now;
    final days = {
      ...widget.days.where((d) => d.compareTo(now) <= 0),
      now,
      day,
    }.toList()..sort();
    final index = days.indexOf(day);
    final d = readingsOf(
      widget.data,
      extra,
      units: unitsOf(c),
      shifts: PersonalDials.forDay(day, today: today),
      projection: projection?.day == day ? projection : null,
      settings: settings,
      today: today,
      // Checked here too, so switching the estimate off takes effect at once.
      seed: SeedStore.enabled ? extra.seed : null,
      whoopBaselineReady: SeedStore.enabled && extra.whoopBaselineReady,
      muscularPoints: settings.enabled && _modelled != day
          ? null
          : extra.muscularPoints,
      vitalsOnly: VitalsOnlyMode.instance.on,
    );
    final date = today
        ? 'Today'
        : DateFormat.MMMd().format(DateTime.parse(day));
    return Dashboard(
      date: date,
      workout: openSession,
      today: today,
      data: d,
      calendar: () => _pick(days),
      previous: index > 0 ? () => widget.goDay(days[index - 1]) : null,
      next: index + 1 < days.length
          ? () => widget.goDay(days[index + 1])
          : null,
      avatar: Row(
        mainAxisSize: MainAxisSize.min,
        children: [const ProfileAvatar(), ?widget.streak],
      ),
      device: batteryLine(c) ?? const Icon(LucideIcons.watch, color: white),
      status: syncedThroughLine(c, day, AppLocalizations.of(c)),
      notices: widget.notices,
      alarm: today ? _tonight(c) : null,
      journalDay: (date) {
        if (mounted) _visit(JournalCompose(date: date));
      },
      insights: () => _visit(const _ImpactPage()),
      // The same screen as More → Connect WHOOP; the day is read again on the
      // way back, so a seed from the new history shows at once. Offered on
      // today's Home while the baseline is still calibrating — including a
      // missed-sleep morning where `needMoreNights` is null but fewer than 14
      // days exist — and hidden once a night is in progress, Recovery exists,
      // or an established baseline has no wait left to skip.
      connect:
          today &&
              !widget.loading &&
              !widget.data.pendingRings.contains(HomeRingKind.recovery) &&
              !widget.data.failedRings.contains(HomeRingKind.recovery) &&
              widget.data.recoveryState != 'night_in_progress' &&
              widget.data.readiness.isEmpty &&
              widget.data.readiness.note?.contains('unstable_baseline:') !=
                  true &&
              !extra.whoopBaselineReady &&
              (widget.data.readiness.needMoreNights != null ||
                  widget.days.length <= ana.readinessCompositeMinBaseline)
          ? () {
              if (!mounted) return;
              _visit(
                WhoopConnectScreen(
                  onImportZip: () async => go(
                    context,
                    const DataScreen(section: DataSection.import),
                  ),
                ),
              );
            }
          : null,
      badge: _badge,
      details: (_, score, data) => _details(score, data, today: today),
      open: (dest) {
        if (!mounted) return;
        _visit(switch (dest) {
          Destination.device => const BandCheck(),
          Destination.profile => const ProfileHome(),
          Destination.coach => const CoachScreen(),
          Destination.sleep => SleepDetail(day: day),
          Destination.recovery => ReadinessDetail(day: day),
          Destination.strain => DayStrainDetail(day: day),
          Destination.steps => DayStepsDetail(day: day),
          Destination.timeline => DayTimelineScreen(day: day),
          Destination.journal => JournalCompose(date: day),
          Destination.alarm => const AlarmScreen(),
          Destination.log => const LogWorkout(),
          Destination.start => ActivityPicker(
            host: activityHost(c.read<AppState>()),
          ),
          Destination.stress => StressMonitor(day, days, d.stress),
          Destination.healthspan => const HealthspanPage(),
          Destination.health || Destination.plan => _Report(d, dest, day),
        });
      },
    );
  }

  TonightAlarm? _tonight(BuildContext c) {
    final armed = alarmArmOfContext(c);
    if (armed == null) return null;
    final (at, state) = armed;
    _watchAlarm(at);
    final now = DateTime.now();
    // The night ahead, or the one still going: up to noon tomorrow. An alarm
    // further out or already gone off is not this night's.
    if (at == null ||
        !at.isAfter(now) ||
        !at.isBefore(DateTime(now.year, now.month, now.day + 1, 12))) {
      return (time: null, status: ParityCopy.alarmOff, on: false);
    }
    final l = AppLocalizations.of(c);
    final on = state == AlarmArmState.confirmed;
    return (
      time: formatMinuteOfDay(at.hour * 60 + at.minute),
      status: on
          ? ParityCopy.alarmOn
          : (state == AlarmArmState.pending
                    ? l?.alarmStateWaiting ?? 'Waiting'
                    : l?.alarmStateNotConfirmed ?? 'Not confirmed')
                .toUpperCase(),
      on: on,
    );
  }

  Widget? _badge(BuildContext c, Destination score, DayReadings data) {
    if (score != Destination.recovery || data.vitalsOnly) return null;
    final seed = extra.seed;
    if (data.seeded && seed != null) return SeedRecoveryBadge(seed: seed);
    if (data.recovery != null) return null;
    final reason = !SeedStore.enabled
        ? kSeedAbsentDisabled
        : !data.nativeDay
        ? kSeedAbsentImportedDay
        : data.provisional ||
              data.sleepPending ||
              widget.data.recoveryState == 'night_in_progress'
        ? kSeedAbsentProvisional
        : !extra.whoopHistory
        ? kSeedAbsentInsufficientHistory
        : kSeedAbsentNotEligible;
    return TextButton(
      onPressed: () => showSeedExplainer(c, absentReason: reason),
      child: Text(kSeedLearnMoreAction, style: body.copyWith(color: ice)),
    );
  }

  Widget? _details(
    Destination score,
    DayReadings data, {
    required bool today,
  }) => switch (score) {
    Destination.sleep => _SleepDetails(
      day: widget.day,
      home: widget.data,
      data: data,
      today: today,
      planner: () => _visit(_Report(data, Destination.plan, widget.day)),
    ),
    Destination.recovery => const _Impact(compact: true),
    Destination.strain when data.muscularPoints != null =>
      StrainCompositionPanel(
        // An imported or exported score is not our cardio figure to split.
        cardioStrain: data.nativeDay && !data.exportedStrain
            ? data.strain
            : null,
        muscularPoints: data.muscularPoints,
        blends: data.strainBlends,
      ),
    _ => null,
  };
}

/// The five Sleep sections, read when the breakdown opens.
class _SleepDetails extends StatefulWidget {
  final String day;
  final HomeData home;
  final DayReadings data;
  final bool today;
  final VoidCallback planner;
  const _SleepDetails({
    required this.day,
    required this.home,
    required this.data,
    required this.today,
    required this.planner,
  });
  @override
  State<_SleepDetails> createState() => _SleepDetailsState();
}

class _SleepDetailsState extends State<_SleepDetails> {
  Map<String, dynamic>? night, insights, reference;
  SleepStress? stress;
  bool ready = false;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_SleepDetails old) {
    super.didUpdateWidget(old);
    if (old.day != widget.day) ready = false;
    if (old.day != widget.day || !identical(old.home, widget.home)) _load();
  }

  Future<void> _load() async {
    final token = ++generation, day = widget.day;
    final repo = repoOf(context);
    final span = widget.data.nights[day];
    Future<T?> optional<T>(Future<T?> Function() read) async {
      try {
        return await read();
      } catch (_) {
        return null;
      }
    }

    final local = repo is LocalRepositoryImpl;
    final nextNight = await optional(() async => repo?.getDaySleepV2(day));
    final nextInsights = await optional(() async => repo?.getInsights());
    final nextReference = local && !widget.data.nativeDay
        ? await optional(() => _whoopReference(day))
        : null;
    final nextStress = local && span != null
        ? await optional(
            () async => sleepStressOf(
              [
                ?await readStressDay(dayLabelBefore(day, 1)!),
                ?await readStressDay(day),
              ],
              span.onset,
              span.wake,
            ),
          )
        : null;
    if (!mounted || token != generation) return;
    setState(() {
      night = nextNight;
      insights = nextInsights;
      reference = nextReference;
      stress = nextStress;
      ready = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!ready) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: CircularProgressIndicator(color: subtle)),
      );
    }
    final day = widget.day, home = widget.home, nights = widget.data.nights;
    return SleepCoachView(
      coach: sleepCoachOf(
        home: home,
        day: day,
        night: night,
        insights: insights,
        reference: reference,
        overlap: scheduleOverlap([
          for (int n = 3; n >= 0; n--)
            if (nights[dayLabelBefore(day, n)] case final t?)
              (start: t.onset, end: t.wake)
            else
              null,
        ]),
        sleepStressPct: stress?.highPct,
      ),
      stages: sleepStagesSummaryOf(home: home, day: day, night: night),
      stress: stress,
      week: widget.data.week,
      nights: nights,
      window: nights[day],
      awakeSpans: awakeSpansOf(night?['hypnogram'], nights[day]),
      onOpenPlanner: widget.today ? widget.planner : null,
      isToday: widget.today,
      planStale:
          widget.today &&
          (home.insightsStale != null ||
              insights == null ||
              insights!['stale'] != null ||
              insights!['built_for_day'] != day),
      imported: !widget.data.nativeDay,
    );
  }
}

Future<Map<String, dynamic>?> _whoopReference(String day) async {
  final rows = await LocalDb.rymeWhoopRef(
    from: day,
    before: dayLabelBefore(day, -1),
  );
  final raw = rows.firstOrNull?['json'];
  final value = raw is String ? jsonDecode(raw) : null;
  return value is Map ? value.cast<String, dynamic>() : null;
}

/// Awake stretches of `[{t, stage}]` points inside [night]. Each point holds
/// until the next one.
List<({int start, int end})> awakeSpansOf(Object? points, NightTiming? night) {
  if (points is! List || night == null) return const [];
  final out = <({int start, int end})>[];
  for (int i = 0; i + 1 < points.length; i++) {
    final a = points[i], b = points[i + 1];
    if (a is! Map || b is! Map) continue;
    final from = a['t'], to = b['t'];
    if (from is! num ||
        to is! num ||
        !const {'awake', 'wake'}.contains(a['stage'])) {
      continue;
    }
    final start = math.max(from.toInt(), night.onset),
        end = math.min(to.toInt(), night.wake);
    if (end <= start) continue;
    if (out.isNotEmpty && out.last.end == start) {
      out.last = (start: out.last.start, end: end);
    } else {
      out.add((start: start, end: end));
    }
  }
  return out;
}

/// Saved behaviour findings, as the card of a breakdown or as a full page.
class _Impact extends StatefulWidget {
  final bool compact;
  const _Impact({this.compact = false});
  @override
  State<_Impact> createState() => _ImpactState();
}

class _ImpactState extends State<_Impact> with RevisionReload {
  JournalImpactState? state;
  @override
  void initState() {
    super.initState();
    reload();
  }

  @override
  Future<void> reload() async {
    final token = beginRead(#impact);
    final repo = repoOf(context);
    final next = await loadJournalImpact(
      () async => repo == null ? const {} : await repo.getJournalInsights(),
      whoopFallback: repo is LocalRepositoryImpl,
    );
    if (stillNewest(#impact, token)) setState(() => state = next);
  }

  void _retry() {
    setState(() => state = null);
    reload();
  }

  @override
  Widget build(BuildContext context) => widget.compact
      ? BehaviorInsightsCard(
          state: state,
          onOpen: () => go(context, const _ImpactPage()),
          onRetry: _retry,
        )
      : JournalImpactView(state: state, onRetry: _retry);
}

class _ImpactPage extends StatelessWidget {
  const _ImpactPage();
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: sheet,
    body: Container(
      decoration: sky,
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
          children: const [
            Row(
              children: [
                BackButton(color: white),
                Expanded(child: Text(journalImpactTitle, style: title)),
              ],
            ),
            SizedBox(height: 14),
            _Impact(),
          ],
        ),
      ),
    ),
  );
}

/// The dark Health tab: today's readings for [HealthLanding].
class HealthHome extends StatefulWidget {
  const HealthHome({super.key});
  @override
  State<HealthHome> createState() => _HealthHomeState();
}

class _HealthHomeState extends State<HealthHome>
    with RevisionReload, WidgetsBindingObserver {
  HomeData? home;
  DayExtras extra = const DayExtras();
  List<String> days = const [];
  String day = todayLabel();
  Healthspan? healthspan;
  bool failed = false, healthspanFailed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    VitalsOnlyMode.instance.addListener(reload);
    stressCacheRevision.addListener(_readStress);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) reload();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    VitalsOnlyMode.instance.removeListener(reload);
    stressCacheRevision.removeListener(_readStress);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && day != todayLabel()) reload();
  }

  @override
  Future<void> reload() async {
    await Future.wait([_readDay(), _readHealthspan()]);
  }

  Future<void> _readDay() async {
    final token = beginRead(#day);
    final repo = repoOf(context);
    if (repo == null) return;
    final l = AppLocalizations.of(context);
    HomeData? next;
    try {
      next = await HomeData.load(repo, l);
    } catch (_) {
      next = null;
    }
    if (!stillNewest(#day, token)) return;
    if (next == null) {
      // A failed re-read leaves the last good reading of the same day.
      if (home == null || day != todayLabel()) {
        setState(() {
          home = null;
          failed = true;
        });
      }
      return;
    }
    final today = todayLabel();
    DayExtras more;
    List<String> known;
    try {
      more = await DayExtras.read(repo, today, l);
    } catch (_) {
      more = const DayExtras(failed: true);
    }
    try {
      known = await repo.availableDays();
    } catch (_) {
      known = const [];
    }
    if (!stillNewest(#day, token)) return;
    setState(() {
      home = next;
      extra = more;
      day = today;
      days = {...known.where((d) => d.compareTo(today) <= 0), today}.toList()
        ..sort();
      failed = false;
    });
    if (repo is! LocalRepositoryImpl) return;
    try {
      await catchUpStressCache();
    } catch (_) {
      // The saved curve stays; the next read tries again.
    }
  }

  Future<void> _readHealthspan() async {
    final token = beginRead(#healthspan);
    final repo = repoOf(context);
    if (repo is! LocalRepositoryImpl) return;
    final next = await _loadHealthspan(
      context,
      repo,
      cancelled: () => !stillNewest(#healthspan, token),
    );
    if (!stillNewest(#healthspan, token)) return;
    setState(() {
      healthspanFailed = next == null;
      healthspan = next?.$1;
    });
  }

  Future<void> _readStress() async {
    if (!mounted || home == null) return;
    final token = beginRead(#stress), shown = day;
    try {
      final next = await readStressDay(shown);
      if (next != null && stillNewest(#stress, token) && shown == day) {
        setState(() => extra = extra._with(stressDay: next));
      }
    } catch (_) {
      // Keep the curve that is on screen.
    }
  }

  Future<void> _open(Destination dest) async {
    final data = _data;
    final Widget? screen = switch (dest) {
      Destination.device => const BandCheck(),
      Destination.healthspan => const HealthspanPage(),
      Destination.stress when data != null => StressMonitor(
        day,
        days,
        data.stress,
      ),
      Destination.health when data != null => _Report(data, dest, day),
      _ => null,
    };
    if (screen == null) return;
    await Navigator.of(context).push<void>(
      themedRoute((_) => screen, name: screen.runtimeType.toString()),
    );
    // Lean mass and the profile can change on those screens.
    if (mounted) await _readHealthspan();
  }

  DayReadings? get _data {
    final home = this.home;
    return home == null
        ? null
        : readingsOf(
            home,
            extra,
            units: unitsOf(context),
            today: true,
            vitalsOnly: VitalsOnlyMode.instance.on,
          );
  }

  @override
  Widget build(BuildContext context) {
    final linked = context.select<AppState, bool?>((app) {
      final id = app.paired?.remoteId;
      return id == null
          ? null
          : app.isConnected &&
                app.device.address?.toLowerCase() == id.toLowerCase();
    });
    return DecoratedBox(
      decoration: sky,
      child: RefreshIndicator(
        color: white,
        backgroundColor: tile,
        onRefresh: reload,
        child: HealthLanding(
          data: _data,
          failed: failed,
          linked: linked,
          healthspan: healthspan,
          healthspanFailed: healthspanFailed,
          vitalsOnly: VitalsOnlyMode.instance.on,
          stress: extra.stressDay,
          open: _open,
          onRetry: reload,
          onDetails: () => go(context, const _HealthDetails()),
        ),
      ),
    );
  }
}

/// Null when the read failed. The profile comes along for the height gate.
Future<(Healthspan, Profile)?> _loadHealthspan(
  BuildContext context,
  LocalRepository repo, {
  String? through,
  bool Function()? cancelled,
}) async {
  final revision = context.read<AppState>().insightsRevision.value;
  try {
    final profile = Profile.fromMap(await repo.getProfile());
    return (
      await readHealthspan(
        profile: profile,
        through: through,
        cancelled: cancelled,
        deriveRevision: revision,
      ),
      profile,
    );
  } catch (_) {
    return null;
  }
}

class HealthspanPage extends StatefulWidget {
  const HealthspanPage({super.key});
  @override
  State<HealthspanPage> createState() => _HealthspanPageState();
}

class _HealthspanPageState extends State<HealthspanPage> with RevisionReload {
  /// Healthspan reads completed days only, so its newest window ends yesterday.
  static String get _newest => dayLabelBefore(todayLabel(), 1)!;
  String through = _newest;
  Healthspan? data;
  Profile? profile;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    VitalsOnlyMode.instance.addListener(_redraw);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) reload();
    });
  }

  @override
  void dispose() {
    VitalsOnlyMode.instance.removeListener(_redraw);
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  @override
  Future<void> reload() async {
    final token = beginRead(#healthspan);
    final repo = repoOf(context);
    if (repo == null) return;
    final next = await _loadHealthspan(
      context,
      repo,
      through: through,
      cancelled: () => !stillNewest(#healthspan, token),
    );
    if (!stillNewest(#healthspan, token)) return;
    setState(() {
      failed = next == null;
      data = next?.$1;
      profile = next?.$2 ?? profile;
    });
  }

  void _move(String day) {
    setState(() {
      through = day;
      data = null;
      failed = false;
    });
    reload();
  }

  Future<bool> _saveLeanMass({
    required double? kg,
    required String measuredDay,
  }) async {
    final saved = await saveLeanMass(kg: kg, measuredDay: measuredDay);
    if (saved && mounted) await reload();
    return saved;
  }

  @override
  Widget build(BuildContext context) {
    final next = dayLabelBefore(through, -7)!;
    return HealthspanDetailScreen(
      data: data,
      failed: failed,
      vitalsOnly: VitalsOnlyMode.instance.on,
      through: through,
      onPreviousWindow: () => _move(dayLabelBefore(through, 7)!),
      onNextWindow: next.compareTo(_newest) <= 0 ? () => _move(next) : null,
      onRefresh: reload,
      onViewTrend: (pillar) => go(context, switch (pillar) {
        Pillar.sleepHours => const MetricDetail('sleep'),
        Pillar.sleepConsistency => const CircadianDetail(),
        Pillar.zones13 || Pillar.zones45 => const ZonesDetail(),
        Pillar.strength => const StrengthProgressScreen(),
        Pillar.steps => const MetricDetail('steps'),
        Pillar.restingHr => const MetricDetail('resting_hr'),
        Pillar.vo2max || Pillar.leanMass => const _HealthDetails(),
      }),
      leanMass: readSavedLeanMass(),
      hasProfileHeight: profile == null || profile!.heightCm != null,
      onSaveLeanMass: _saveLeanMass,
    );
  }
}

/// The full upstream Health screen, Fitness Age included.
class _HealthDetails extends StatelessWidget {
  const _HealthDetails();
  @override
  Widget build(BuildContext context) => const Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          Align(alignment: Alignment.centerLeft, child: BackButton()),
          Expanded(child: HealthScreen()),
        ],
      ),
    ),
  );
}

class _Report extends StatelessWidget {
  final DayReadings d;
  final Destination page;
  final String day;
  const _Report(this.d, this.page, this.day);
  @override
  Widget build(BuildContext c) {
    final today = day == todayLabel();
    final health = page == Destination.health;

    return Scaffold(
      backgroundColor: sheet,
      body: Container(
        decoration: sky,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              Row(
                children: [
                  const BackButton(color: white),
                  Expanded(
                    child: Text(
                      health ? 'Health Monitor' : 'Daily Outlook',
                      style: title,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              if (health) ...[
                if (today) ...[const LiveHrCard(), const SizedBox(height: 14)],
                Panel(Text(d.monitorSummary, style: body)),
                const SizedBox(height: 14),
                HealthMetrics(d, day),
                const SizedBox(height: 18),
                if (d.pulse.any((v) => v != null))
                  Panel(
                    PulsePlot(d.pulse, d.midnight),
                    tap: () => go(c, DayTimelineScreen(day: day)),
                  ),
                _link(
                  'Explore recovery',
                  () => go(c, ReadinessDetail(day: day)),
                ),
              ] else ...[
                Panel(Text(d.summary, style: body)),
                const SizedBox(height: 16),
                Metrics([
                  (
                    LucideIcons.target,
                    d.strainBlended ? ParityCopy.cardioStrain : 'Day strain',
                    figure(d.strain, 1),
                  ),
                  (LucideIcons.crosshair, 'Target', figure(d.target, 1)),
                  (LucideIcons.bed, 'Sleep need', hours(d.need)),
                  (LucideIcons.moon, 'Suggested bedtime', d.bedtime ?? '—'),
                ]),
                _link(
                  'Open strain details',
                  () => go(c, DayStrainDetail(day: day)),
                ),
                _link('Set alarm', () => go(c, const AlarmScreen())),
                _link(
                  'Advanced dashboard',
                  () => go(
                    c,
                    const Scaffold(
                      body: SafeArea(
                        child: Column(
                          children: [
                            Align(
                              alignment: Alignment.centerLeft,
                              child: BackButton(),
                            ),
                            Expanded(child: HomeScreen()),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _link(String label, VoidCallback tap) => ListTile(
    title: Text(label, style: body),
    onTap: tap,
    trailing: const Icon(LucideIcons.chevronRight, color: subtle),
  );
}

// A Bluetooth connection can be healthy while only one data channel works.
// Test what actually arrives, without probing the band or changing its state.
int? recentBandHr(int? bpm, int? stamp, int now) {
  if (bpm == null ||
      bpm <= 0 ||
      stamp == null ||
      stamp > now ||
      now - stamp > AppState.liveHrMaxAge.inMilliseconds) {
    return null;
  }
  return bpm;
}

// A successful Bluetooth request can carry zero records. Only an advancing
// stored timestamp establishes progress. It does not establish completeness.
String historyObservation(
  DateTime? before,
  DateTime? after,
  DateTime now, {
  bool untrustedClock = false,
}) {
  if (untrustedClock || (after != null && after.isAfter(now))) {
    return 'Record time is unreliable. Check the band clock in device diagnostics.';
  }
  if (after == null) return 'No dated record available yet.';
  if (before != null && !after.isAfter(before)) {
    return 'No newer record observed. The band may already be caught up. Try again after wearing it away from the phone.';
  }
  final stamp = DateFormat('MMM d, HH:mm:ss').format(after);
  return 'Stored history advanced to $stamp. Check the timeline for gaps.';
}

class BandCheck extends StatefulWidget {
  const BandCheck({super.key});
  @override
  State<BandCheck> createState() => _BandCheckState();
}

class _BandCheckState extends State<BandCheck> {
  Timer? _clock;
  bool _checking = false;
  String? _observation;
  String? _checkedBand;
  late final AppState _owner;
  bool _streaming = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (current == _streaming) return;
    _streaming = current;
    if (current) {
      _owner.retainLiveHrView();
    } else {
      _owner.releaseLiveHrView();
    }
  }

  Future<void> _checkHistory(AppState app, String address) async {
    if (_checking || app.paired?.remoteId != address) return;
    final before = app.lastRecordAt;
    setState(() {
      _checking = true;
      _checkedBand = address;
      _observation = null;
    });
    String result;
    try {
      // Same manual sync path and timeout as pull-to-refresh on Home.
      await app.syncNow().timeout(const Duration(seconds: 90));
      if (!mounted) return;
      result =
          !app.isConnected ||
              app.device.address?.toLowerCase() != address.toLowerCase()
          ? 'Still offline. Keep the band nearby, check Bluetooth, then try again.'
          : historyObservation(
              before,
              app.lastRecordAt,
              DateTime.now(),
              untrustedClock: app.bandRecordTimeUnknown,
            );
    } on TimeoutException {
      result =
          'Sync is taking longer than expected. Check Last record again shortly.';
    } catch (_) {
      result = 'Couldn’t finish the check. Reconnect and try again.';
    }
    if (mounted) {
      setState(() {
        _checking = false;
        if (app.paired?.remoteId == address) _observation = result;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _owner = context.read<AppState>();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && TickerMode.valuesOf(context).enabled) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    if (_streaming) _owner.releaseLiveHrView();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final band = app.device;
    final paired = app.paired;
    final linked =
        app.isConnected &&
        paired != null &&
        band.address?.toLowerCase() == paired.remoteId.toLowerCase();
    final hr = linked
        ? recentBandHr(
            band.liveHr,
            band.liveHrAt,
            DateTime.now().millisecondsSinceEpoch,
          )
        : null;
    final time = app.lastRecordAt;
    final age = time == null || app.bandRecordTimeUnknown
        ? null
        : DateTime.now().difference(time);
    final version = linked ? band.firmware : null;
    return Scaffold(
      backgroundColor: sheet,
      body: Container(
        decoration: sky,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              const Row(
                children: [
                  BackButton(color: white),
                  Text('Band check', style: title),
                ],
              ),
              const SizedBox(height: 16),
              Metrics([
                (
                  LucideIcons.bluetooth,
                  'Band',
                  linked
                      ? 'Connected'
                      : paired == null
                      ? 'Not paired'
                      : 'Offline',
                ),
                (LucideIcons.watch, 'Firmware', version ?? '—'),
                (
                  LucideIcons.heartPulse,
                  'Live heart rate',
                  hr == null ? 'Waiting' : '$hr bpm',
                ),
                (
                  LucideIcons.history,
                  'Last record',
                  paired == null || time == null
                      ? '—'
                      : DateFormat('MMM d, HH:mm').format(time),
                ),
                if (paired != null && age != null && !age.isNegative)
                  (
                    LucideIcons.clock,
                    'Record age',
                    age.inMinutes < 1
                        ? 'Just now'
                        : age.inHours < 1
                        ? '${age.inMinutes} min'
                        : '${age.inHours} h ${age.inMinutes % 60} min',
                  ),
                if (paired != null && app.bandRecordTimeUnknown)
                  (LucideIcons.clock, 'Record age', 'Check clock'),
              ]),
              const SizedBox(height: 14),
              Panel(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (version == '50.44.1.0') ...[
                      const Text(
                        '50.44.1.0  •  HISTORY UNVERIFIED',
                        style: micro,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'One owner reported stalled history around the end of a trial. The cause is uncertain. Check live pulse and stored history separately.',
                        style: body,
                      ),
                    ] else
                      const Text(
                        'Check for a changing live pulse and advancing stored records. A connection alone cannot confirm ongoing access.',
                        style: body,
                      ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed:
                          paired != null &&
                              (linked || !app.isConnected) &&
                              !_checking
                          ? () => _checkHistory(app, paired.remoteId)
                          : null,
                      icon: const Icon(LucideIcons.refreshCw),
                      label: Text(
                        _checking
                            ? 'Checking…'
                            : !linked && paired != null
                            ? 'Reconnect and check history'
                            : 'Sync and check history',
                      ),
                    ),
                    if (paired != null &&
                        _checkedBand == paired.remoteId &&
                        _observation != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(_observation!, style: body),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => go(context, const MyDevices()),
                icon: const Icon(LucideIcons.watch),
                label: const Text('Manage devices'),
              ),
              OutlinedButton.icon(
                onPressed: () => go(context, const CompareScreen()),
                icon: const Icon(Icons.compare_arrows),
                label: const Text('Compare with WHOOP'),
              ),
              const SizedBox(height: 16),
              WhoopFirmwareWarning(bandFirmware: version),
              const SizedBox(height: 18),
              const Text(
                'Ryme is an independent app based on OpenStrap. No affiliation with WHOOP or OpenStrap.',
                style: body,
              ),
              TextButton(
                onPressed: () => showLicensePage(
                  context: context,
                  applicationName: 'Ryme',
                ),
                child: const Text('Licenses'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget rhythmHub(BuildContext c, int index, ValueChanged<ShellDomain> select) {
  if (index == 2) return const _PrivateBoard();
  return MorePage((page) {
    if (page == ToolPage.activity) {
      select(ShellDomain.activity);
      return;
    }
    if (page == ToolPage.sleep) {
      select(ShellDomain.sleep);
      return;
    }
    final screen = switch (page) {
      ToolPage.journal => JournalCompose(date: todayLabel()),
      ToolPage.insights => const WellnessScreen(
        initialTab: WellnessScreen.habitsTab,
      ),
      ToolPage.breath => const CalmBreathing(),
      ToolPage.alarm => const AlarmScreen(),
      ToolPage.profile => const ProfileHome(),
      ToolPage.device => const BandCheck(),
      ToolPage.compare => const CompareScreen(),
      ToolPage.data => const DataScreen(),
      ToolPage.healthspan => const HealthspanPage(),
      ToolPage.healthDetails => const _HealthDetails(),
      ToolPage.whoop => WhoopConnectScreen(
        onImportZip: () async => go(
          c,
          const DataScreen(section: DataSection.import),
        ),
      ),
      ToolPage.activity || ToolPage.sleep => null,
    };
    if (screen != null) go(c, screen);
  });
}

class _PrivateBoard extends StatefulWidget {
  const _PrivateBoard();
  @override
  State<_PrivateBoard> createState() => _PrivateBoardState();
}

class _PrivateBoardState extends State<_PrivateBoard> {
  List<TrendDay>? history;
  int generation = 0;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final id = ++generation;
    final repo = context.read<AppState>().repo;
    final data = repo == null ? <TrendDay>[] : await _week(repo, todayLabel());
    if (mounted && id == generation) setState(() => history = data);
  }

  @override
  Widget build(BuildContext c) => history == null
      ? const Center(child: CircularProgressIndicator())
      : CirclePage(history!, refresh: _load);
}
