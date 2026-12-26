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
import '../ui2/screens/metric_detail.dart';
import '../ui2/screens/readiness_detail.dart';
import '../ui2/screens/sleep_detail.dart';
import '../ui2/screens/workout_screen.dart';
import 'compare.dart';
import 'dashboard.dart';
import 'day.dart';
import 'face.dart';

class DayExtras {
  final List<Entry> entries;
  final DayGraph graph;
  final List<int>? zones;
  final num? stress, efficiency, oxygen;
  final String? level;
  final bool failed;
  const DayExtras({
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
    final moments = dayMoments(
      timeline: {
        for (final key in ['sleep', 'sessions', 'naps']) key: timeline[key],
      },
      l: l,
    )..sort((a, b) => b.at.compareTo(a.at));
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
    return DayExtras(
      entries: [
        for (final m in moments)
          (
            icon: m.icon,
            name: m.title,
            time: m.detail,
            sleep: m.icon == LucideIcons.moon,
          ),
      ],
      graph: dayGraph(timeline),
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

DayReadings readingsOf(HomeData d, DayExtras extra, {UnitsController? units}) {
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
  return DayReadings(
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
  final String day;
  final List<String> days;
  final ValueChanged<String> goDay;
  final List<Widget> notices;
  final bool loading;
  const RhythmHome({
    super.key,
    required this.data,
    required this.day,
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
  int generation = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refresh();
    });
  }

  @override
  void didUpdateWidget(RhythmHome old) {
    super.didUpdateWidget(old);
    if (old.day != widget.day) extra = const DayExtras();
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
    if (mounted && token == generation) setState(() => extra = result);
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
    final d = readingsOf(widget.data, extra, units: unitsOf(c));
    final date = today
        ? 'Today'
        : DateFormat.MMMd().format(DateTime.parse(day));
    return Dashboard(
      date: date,
      today: today,
      data: d,
      calendar: () => _pick(days),
      previous: index > 0 ? () => widget.goDay(days[index - 1]) : null,
      next: index + 1 < days.length
          ? () => widget.goDay(days[index + 1])
          : null,
      avatar: const ProfileAvatar(),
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
          Destination.health ||
          Destination.plan ||
          Destination.stress => _Report(d, dest, day),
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
    final stress = page == Destination.stress;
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
                      health
                          ? 'Health Monitor'
                          : stress
                          ? 'Stress Monitor'
                          : 'Daily Outlook',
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
              ] else if (stress) ...[
                Metrics(
                  [
                    (
                      LucideIcons.activity,
                      'Overnight stress',
                      d.stress == null ? '—' : '${figure(d.stress)} / 100',
                    ),
                  ],
                  footer:
                      'This is a nightly estimate from the distribution of beat intervals (Baevsky stress index). It does not measure mood or live daytime stress.',
                ),
                _link(
                  'Stress trends',
                  () => go(c, const MetricDetail('stress')),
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

  Future<void> _checkHistory(AppState app, String address) async {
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
      result = historyObservation(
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
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && TickerMode.valuesOf(context).enabled) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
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
                      onPressed: linked && !_checking
                          ? () => _checkHistory(app, paired.remoteId)
                          : null,
                      icon: const Icon(LucideIcons.refreshCw),
                      label: Text(
                        _checking ? 'Checking…' : 'Sync and check history',
                      ),
                    ),
                    if (linked &&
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
