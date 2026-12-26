import 'dart:async';
import '../ui2/pairing/whoop_firmware_warning.dart';
// iPhone-facing adapter. HomeLoad owns the day, sync and headline lifecycle.
// Keep the optional timeline off that critical path.
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../data/day_label.dart';
import '../data/journal_fields.dart' show formatMinuteOfDay;
import '../data/local_repository.dart';
import '../data/local_repository_impl.dart' show LocalRepositoryImpl;
import '../l10n/app_localizations.dart';
import '../state/app_state.dart';
import '../state/units_controller.dart';
import '../ui2/screens/health_screen.dart' show skinTempText;
import '../ui2/trend.dart' show UsualRange;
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
import '../ui2/activity/catalogue.dart' show activityLibrary, activityByName;
import 'live_stress.dart';
import 'rr_history.dart';
import '../ui2/screens/readiness_detail.dart';
import '../ui2/screens/sleep_detail.dart';
import '../ui2/screens/workout_screen.dart';
import 'hubs.dart';
import '../ui2/profile/data.dart' show DataScreen;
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

int? strengthDuration(List? sessions, int start, int end) {
  if (sessions == null) return null;
  final strength = activityLibrary
      .firstWhere((g) => g.name == 'Strength')
      .items;
  final spans = <(int, int)>[];
  for (final item in sessions.whereType<Map>()) {
    if (!strength.contains(activityByName(item['type'] as String?))) continue;
    final a = item['start_ts'], b = item['end_ts'];
    if (a is! int || b is! int || b <= a) return null;
    if (b > start && a < end) {
      spans.add((a.clamp(start, end), b.clamp(start, end)));
    }
  }
  if (spans.isEmpty) return null;
  spans.sort((a, b) => a.$1.compareTo(b.$1));
  int total = 0, cursor = start;
  for (final (a, b) in spans) {
    if (b <= cursor) continue;
    total += b - (a > cursor ? a : cursor);
    cursor = b;
  }
  return (total / 60).round();
}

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
  final StressPoint? recent;
  final List<Entry> entries;
  final DayGraph graph;
  final List<int>? zones;
  final num? stress, efficiency, oxygen;
  final String? level;
  final bool failed;
  const DayExtras({
    this.week = const [],
    this.nights = const {},
    this.strengthMin,
    this.recent,
    this.entries = const [],
    this.graph = const DayGraph(),
    this.zones,
    this.stress,
    this.oxygen,
    this.efficiency,
    this.level,
    this.failed = false,
  });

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
    final last = graph.hr.lastIndexWhere((v) => v != null);
    final start = graph.dayStart;
    final latest = start != null && last >= 0 && repo is LocalRepositoryImpl
        ? await optional(
            () => readStressHistory(day, latest: start + last * 60 + 59),
          )
        : null;
    final windows = await optional(
      () => repo.sleepWindows(days: 7, before: dayLabelBefore(day, -1)),
    );
    return DayExtras(
      nights: nightTimings(windows ?? const [], day),
      recent: latest?.lastOrNull,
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

Comparison? _comparison(num? value, Object? block, [int decimals = 0]) {
  final range = UsualRange.fromBaseline(block);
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

DayReadings readingsOf(
  HomeData d,
  DayExtras extra, {
  UnitsController? units,
  Map<String, double> shifts = const {},
  Projection? projection,
  ModelSettings settings = const ModelSettings(),
  bool today = false,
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
  return DayReadings(
    shifts: settled && vendor == null && !settings.enabled ? shifts : const {},
    openScores: model?.values ?? const {},
    fittedScores: model?.corrected ?? const {},
    openTarget: projection?.target,
    openConsistency: projection?.consistency,
    openCoverage: projection?.cycle?.coverage,
    week: extra.week,
    nights: settled ? extra.nights : const {},
    strengthMin: extra.strengthMin,
    recentStress: extra.recent,
    performance: vendor?['whoop_performance_pct'],
    consistency: vendor?['whoop_consistency_pct'],
    sleepDebt: vendor?['whoop_debt_min'],
    exportedRecovery: readiness != null && vendor?['readiness'] == readiness,
    exportedStrain:
        d.strain.value != null && vendor?['strain'] == d.strain.value,
    oxygen: settled && oxygen != null && oxygen > 0 && oxygen <= 100
        ? oxygen
        : null,
    temperature: skinC != null
        ? '${figure(units?.tempValue(skinC) ?? skinC, 1)} ${units?.tempUnit ?? '°C'}'
        : delta == null
        ? null
        : '${delta.value} ${delta.unit}',
    absoluteTemp: skinC != null,
    comparisons: [
      _comparison(d.hrv.value, ranges?['hrv']),
      _comparison(d.rhr.value, ranges?['resting_hr']),
      _comparison(d.resp.value, ranges?['resp'], 1),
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
      go(context, summary ?? DayTimelineScreen(day: day));
    } finally {
      openingSession = false;
    }
  }

  int generation = 0;
  @override
  void initState() {
    super.initState();
    PersonalDials.revision.addListener(_refreshScores);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refresh();
    });
  }

  void _refreshScores() {
    if (!mounted) return;
    setState(() {
      settings = ModelSettings.load();
      projection = null;
    });
    _refresh();
  }

  @override
  void dispose() {
    PersonalDials.revision.removeListener(_refreshScores);
    super.dispose();
  }

  @override
  void didUpdateWidget(RhythmHome old) {
    super.didUpdateWidget(old);
    if (old.day != widget.day) {
      extra = const DayExtras();
      projection = null;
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
    setState(() => extra = result);
    if (!settings.enabled || repo is! LocalRepositoryImpl) return;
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
    if (mounted && token == generation) setState(() => projection = next);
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
      open: (dest) {
        if (!mounted) return;
        go(c, switch (dest) {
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
          Destination.health || Destination.plan => _Report(d, dest, day),
        });
      },
    );
  }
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
                  (LucideIcons.target, 'Day strain', figure(d.strain, 1)),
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
                'Rhythm is an independent app based on OpenStrap. No affiliation with WHOOP or OpenStrap.',
                style: body,
              ),
              TextButton(
                onPressed: () => showLicensePage(
                  context: context,
                  applicationName: 'Rhythm',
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
      _ => null,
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
