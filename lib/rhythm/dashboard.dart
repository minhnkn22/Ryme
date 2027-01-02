import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'day.dart';
import 'face.dart';
import 'parity_copy.dart';

/// Builds an optional piece of a score screen for the day on show. Supplied by
/// the app, so this file stays free of the store.
typedef ScoreSlot =
    Widget? Function(BuildContext context, Destination score, DayReadings data);

class Dashboard extends StatefulWidget {
  final ValueChanged<Map>? workout;
  final DayReadings data;
  final String date;
  final bool today;
  final VoidCallback? previous, next;
  final VoidCallback calendar;
  final ValueChanged<Destination> open;
  final Widget avatar, device;
  final List<Widget> notices;
  final Widget? status;

  /// Null hides the alarm half of Tonight's Sleep (no band to ask).
  final TonightAlarm? alarm;

  /// Opens the journal of one `YYYY-MM-DD` day of the strip.
  final ValueChanged<String>? journalDay;
  final VoidCallback? insights;

  /// Opens WHOOP account connection and history import. Offered on today's
  /// Home while Recovery is still calibrating; null never offers it.
  final VoidCallback? connect;

  /// [badge] sits under a dial, [details] under a breakdown's contributors.
  final ScoreSlot? badge, details;
  const Dashboard({
    super.key,
    required this.data,
    required this.date,
    required this.open,
    required this.today,
    required this.calendar,
    required this.avatar,
    required this.device,
    this.workout,
    this.previous,
    this.next,
    this.notices = const [],
    this.status,
    this.alarm,
    this.journalDay,
    this.insights,
    this.connect,
    this.badge,
    this.details,
  });

  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> {
  final _frame = GlobalKey(), _rings = GlobalKey();

  /// What an open breakdown draws. It is a route above this one, so it follows
  /// a later read (an overlay switched off, a sync) through this and not
  /// through a rebuild. Never disposed here: that route can outlive this state.
  late final ValueNotifier<Dashboard> _shown = ValueNotifier(widget);
  bool _pinned = false;

  DayReadings get data => widget.data;
  ValueChanged<Destination> get open => widget.open;

  /// Today's Recovery is still calibrating on this phone's own nights: no
  /// native score, no export, no estimate standing in, and nothing syncing.
  /// Only then can WHOOP history shorten the wait, so only then is it offered.
  bool get _calibrating =>
      widget.today &&
      widget.connect != null &&
      !data.vitalsOnly &&
      data.nativeDay &&
      data.recovery == null &&
      !data.exportedRecovery &&
      !data.seeded &&
      !data.provisional &&
      !data.sleepPending;

  @override
  void didUpdateWidget(Dashboard old) {
    super.didUpdateWidget(old);
    // After the frame: the listener lives in another route, which must not be
    // marked dirty while this one is building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _shown.value = widget;
      _pin();
    });
  }

  /// The strip replaces the dials once they have left the screen. Measured, not
  /// a fixed offset: notices and text size move them.
  void _pin() {
    final frame = _frame.currentContext?.findRenderObject();
    final rings = _rings.currentContext?.findRenderObject();
    if (frame is! RenderBox || !frame.hasSize) return;
    final gone =
        rings is! RenderBox ||
        !rings.attached ||
        !rings.hasSize ||
        rings
                .localToGlobal(Offset(0, rings.size.height), ancestor: frame)
                .dy <
            24;
    if (gone != _pinned) setState(() => _pinned = gone);
  }

  void _score(Score score) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => _ScorePager(_shown, score.route)),
    );
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollNotification>(
    onNotification: (n) {
      if (n.depth == 0 && n is ScrollUpdateNotification) {
        // Positions are only final once this frame has laid out.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _pin();
        });
      }
      return false;
    },
    child: Stack(
      key: _frame,
      children: [
        _list(context),
        if (_pinned)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: MiniRings(data, open: _score),
          ),
      ],
    ),
  );

  Widget _list(BuildContext context) {
    final scores = data.scores;
    final today = widget.today;
    final badge = data.seeded
        ? widget.badge?.call(context, Destination.recovery, data)
        : null;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(16, 6, 16, floatingBarClearance(context)),
      children: [
        _header(),
        const SizedBox(height: 16),
        const Center(child: logo),
        const SizedBox(height: 18),
        ...widget.notices,
        Row(
          key: _rings,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, score) in scores.indexed) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(
                child: Dial(
                  score,
                  // WHOOP's rings are smaller than their column, with wide
                  // gaps; the label still gets the whole column.
                  ringScale: .8,
                  // The target is cardio only, so it has no place on a dial
                  // that also counts lifting.
                  target: i == 2 && !data.strainBlended ? data.target : null,
                  onTap: () => _score(score),
                ),
              ),
            ],
          ],
        ),
        if (badge != null) ...[
          const SizedBox(height: 14),
          Center(child: badge),
        ],
        const SizedBox(height: 22),
        if (today) ...[_insight(), const SizedBox(height: 18)],
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _healthMonitor()),
              const SizedBox(width: 12),
              Expanded(child: _stressMonitor()),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(
              child: Text(
                today ? ParityCopy.myDay : ParityCopy.dayOverview,
                style: title.copyWith(fontSize: 24),
              ),
            ),
            if (today)
              IconButton.filled(
                tooltip: ParityCopy.addToMyDay,
                style: IconButton.styleFrom(
                  backgroundColor: white,
                  foregroundColor: sheet,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(11),
                  ),
                ),
                onPressed: () => _add(context),
                icon: const Icon(LucideIcons.plus, size: 21),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (today) ...[_outlook(), const SizedBox(height: 14)],
        _activities(),
        // Tonight's plan belongs to today. A past date never shows it.
        if (today) ...[const SizedBox(height: 14), _tonight()],
        const SizedBox(height: 14),
        _journal(context),
        if (data.pulse.any((v) => v != null)) ...[
          const SizedBox(height: 14),
          Panel(
            PulsePlot(data.pulse, data.midnight),
            tap: () => open(Destination.timeline),
          ),
        ],
        const SizedBox(height: 26),
        Text(ParityCopy.myDashboard, style: title.copyWith(fontSize: 24)),
        const SizedBox(height: 12),
        _metrics(),
        if (widget.status != null) ...[
          const SizedBox(height: 16),
          Center(child: widget.status!),
        ],
      ],
    );
  }

  Widget _header() => Row(
    children: [
      Expanded(
        child: Align(
          alignment: Alignment.centerLeft,
          child: FittedBox(fit: BoxFit.scaleDown, child: widget.avatar),
        ),
      ),
      Panel(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _arrow(
              ParityCopy.previousDay,
              LucideIcons.chevronLeft,
              widget.previous,
            ),
            Semantics(
              button: true,
              label: ParityCopy.calendar,
              child: GestureDetector(
                onTap: widget.calendar,
                child: Container(
                  alignment: Alignment.center,
                  width: 92,
                  height: 36,
                  decoration: BoxDecoration(
                    color: Colors.white10,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(widget.date.toUpperCase(), style: micro),
                  ),
                ),
              ),
            ),
            _arrow(ParityCopy.nextDay, LucideIcons.chevronRight, widget.next),
          ],
        ),
        padding: EdgeInsets.zero,
        color: Colors.white.withValues(alpha: .045),
      ),
      Expanded(
        child: Align(
          alignment: Alignment.centerRight,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => open(Destination.device),
            child: Semantics(
              button: true,
              label: ParityCopy.devices,
              child: SizedBox(
                height: 44,
                child: FittedBox(fit: BoxFit.scaleDown, child: widget.device),
              ),
            ),
          ),
        ),
      ),
    ],
  );

  Widget _insight() => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: DecoratedBox(
      decoration: const BoxDecoration(
        borderRadius: curve,
        boxShadow: [
          // WHOOP's second card peeking out under the first.
          BoxShadow(
            color: Color(0xff161b1f),
            spreadRadius: -6,
            offset: Offset(0, 13),
          ),
          BoxShadow(
            color: Colors.black38,
            blurRadius: 12,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        data.heading,
                        style: body.copyWith(
                          fontWeight: FontWeight.w800,
                          color: white,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(data.summary, style: body),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                const Icon(LucideIcons.chevronRight, color: subtle, size: 17),
              ],
            ),
            if (_calibrating) ...[
              const SizedBox(height: 16),
              const Divider(height: 1, color: Colors.white10),
              const SizedBox(height: 16),
              _skipWait(),
            ],
          ],
        ),
        tap: () => open(Destination.plan),
        padding: const EdgeInsets.fromLTRB(18, 18, 14, 20),
      ),
    ),
  );

  /// WHOOP history can seed Recovery instead of waiting out the baseline.
  Widget _skipWait() => Padding(
    padding: const EdgeInsets.only(right: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Icon(LucideIcons.history, color: ice, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                ParityCopy.skipCalibrationTitle,
                style: body.copyWith(fontWeight: FontWeight.w800, color: white),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          ParityCopy.skipCalibrationBody,
          style: body.copyWith(fontSize: 14, color: subtle),
        ),
        const SizedBox(height: 14),
        Material(
          color: white,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.connect,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(LucideIcons.link2, color: sheet, size: 18),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        ParityCopy.skipCalibrationAction,
                        textAlign: TextAlign.center,
                        style: body.copyWith(
                          color: sheet,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _healthMonitor() {
    final assessed = data.assessed, within = data.withinRange;
    final (level, color, icon) = switch (null) {
      _ when assessed == 0 => (
        data.measured == 0
            ? ParityCopy.noReading
            : ParityCopy.waitingForReadings,
        subtle,
        LucideIcons.heartPulse,
      ),
      _ when within < assessed => (
        ParityCopy.outOfRange,
        amber,
        LucideIcons.triangleAlert,
      ),
      _ when assessed < data.monitor.length => (
        ParityCopy.partialReadings,
        ice,
        LucideIcons.heartPulse,
      ),
      _ => (ParityCopy.withinRange, mint, LucideIcons.check),
    };
    return _monitor(
      ParityCopy.healthMonitorTitle,
      Icon(icon, color: color, size: 18),
      level,
      ParityCopy.healthMonitorTileCount(
        withinRangeCount: within,
        assessedCount: assessed,
      ),
      color,
      Destination.health,
    );
  }

  Widget _stressMonitor() {
    final point = data.recentStress, night = data.stress;
    final color = point != null
        ? (point.score >= 2
              ? amber
              : point.score >= 1
              ? mint
              : ice)
        : night == null
        ? subtle
        : ice;
    return _monitor(
      ParityCopy.stressMonitorTitle,
      point == null
          ? Icon(LucideIcons.activity, color: color, size: 18)
          : Text(
              point.score.toStringAsFixed(1),
              style: micro.copyWith(color: color, fontSize: 14),
            ),
      point != null
          ? switch (stressBand(point.score)) {
              'Low' => ParityCopy.stressLow,
              'Medium' => ParityCopy.stressMedium,
              _ => ParityCopy.stressHigh,
            }
          : night == null
          ? ParityCopy.noReading
          : (data.stressLevel ?? 'Recorded').toUpperCase(),
      point != null
          ? clockAt(point.at)
          : night == null
          ? ParityCopy.noReadingYet
          : '${figure(night)}/100 • Night',
      color,
      Destination.stress,
    );
  }

  Widget _outlook() => Material(
    color: Colors.transparent,
    child: Ink(
      decoration: const BoxDecoration(
        borderRadius: curve,
        gradient: LinearGradient(
          colors: [Color(0xff7d7164), Color(0xff4d565c), Color(0xff2c4353)],
        ),
      ),
      child: InkWell(
        borderRadius: curve,
        onTap: () => open(Destination.plan),
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Row(
            children: [
              const Icon(LucideIcons.sunMedium, color: white, size: 21),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  ParityCopy.dailyOutlook,
                  style: body.copyWith(
                    color: white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const Icon(LucideIcons.chevronRight, color: white, size: 17),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _activities() => Panel(
    Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                widget.today
                    ? ParityCopy.todaysActivities
                    : ParityCopy.dayActivities,
                style: micro,
              ),
            ),
            IconButton(
              tooltip: 'Day timeline',
              onPressed: () => open(Destination.timeline),
              icon: const Icon(LucideIcons.expand, size: 17, color: white),
            ),
          ],
        ),
        if (data.entries.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              data.extraFailed
                  ? ParityCopy.activitiesLoadError
                  : ParityCopy.noActivitiesYet,
              style: body.copyWith(color: subtle),
            ),
          ),
        for (final item in data.entries) ...[
          const Divider(height: 1, color: Colors.white10),
          _row(
            item.icon,
            item.name,
            item.sleep ? Destination.sleep : Destination.timeline,
            detail: item.time,
            strain: item.session?['strain'] as num?,
            onTap: item.session == null || widget.workout == null
                ? null
                : () => widget.workout!(item.session!),
            color: item.sleep ? ice : blue,
          ),
        ],
        if (widget.today) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _button(
                  ParityCopy.addActivity,
                  () => open(Destination.log),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _button(
                  ParityCopy.startActivity,
                  () => open(Destination.start),
                  icon: LucideIcons.timer,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
        ],
      ],
    ),
    padding: const EdgeInsets.fromLTRB(16, 5, 12, 5),
    tap: () => open(Destination.timeline),
  );

  Widget _tonight() {
    final alarm = widget.alarm;
    Widget half(IconData icon, String value, String label, Color color) =>
        Expanded(
          child: Column(
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  children: [
                    Icon(icon, color: subtle, size: 20),
                    const SizedBox(width: 8),
                    Text(
                      value,
                      style: title.copyWith(
                        fontSize: 25,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                style: micro.copyWith(color: color),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        );
    return Panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _heading(ParityCopy.tonightsSleep),
          const SizedBox(height: 18),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              half(
                LucideIcons.bed,
                data.bedtime ?? ParityCopy.absentValue,
                ParityCopy.recommendedBedtime,
                subtle,
              ),
              const SizedBox(width: 12),
              half(
                LucideIcons.alarmClock,
                alarm?.time ?? ParityCopy.absentValue,
                alarm?.status ?? ParityCopy.alarmOff,
                alarm?.on == true ? mint : subtle,
              ),
            ],
          ),
          const SizedBox(height: 16),
          _button(
            alarm?.time == null ? ParityCopy.setAlarm : ParityCopy.editAlarm,
            () => open(Destination.alarm),
            icon: LucideIcons.pencil,
          ),
        ],
      ),
      tap: () => open(Destination.plan),
      padding: const EdgeInsets.all(16),
    );
  }

  Widget _journal(BuildContext context) {
    final written = data.journalDays;
    final names = MaterialLocalizations.of(context).narrowWeekdays;
    return Panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _heading(ParityCopy.myJournal),
          const SizedBox(height: 14),
          if (written == null || data.week.isEmpty)
            Text(
              ParityCopy.journalPrompt,
              style: body.copyWith(color: subtle),
            )
          else
            Row(
              children: [
                for (final d in data.week)
                  Expanded(
                    child: Semantics(
                      button: true,
                      checked: written.contains(d.day),
                      label: d.day,
                      excludeSemantics: true,
                      child: InkWell(
                        onTap: widget.journalDay == null
                            ? () => open(Destination.journal)
                            : () => widget.journalDay!(d.day),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Column(
                            children: [
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  names[DateTime.parse(d.day).weekday % 7],
                                  style: micro.copyWith(color: subtle),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Container(
                                width: 28,
                                height: 28,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: written.contains(d.day) ? mint : null,
                                  border: written.contains(d.day)
                                      ? null
                                      : Border.all(
                                          color: Colors.white24,
                                          width: 1.5,
                                        ),
                                ),
                                child: written.contains(d.day)
                                    ? const Icon(
                                        Icons.check,
                                        color: sheet,
                                        size: 18,
                                      )
                                    : null,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          if (widget.insights != null) ...[
            const SizedBox(height: 16),
            _button(ParityCopy.behaviorInsights, widget.insights!),
          ],
        ],
      ),
      tap: () => open(Destination.journal),
      padding: const EdgeInsets.all(16),
    );
  }

  Widget _metrics() {
    final z = data.zones;
    final zoned = z != null && z.length == 5;
    final rows = <(IconData, String, String, Destination)>[
      (
        LucideIcons.activity,
        ParityCopy.metricHrv,
        data.hrv == null ? ParityCopy.absentValue : '${figure(data.hrv)} ms',
        Destination.health,
      ),
      (
        LucideIcons.heartPulse,
        ParityCopy.metricRhr,
        data.resting == null
            ? ParityCopy.absentValue
            : '${figure(data.resting)} bpm',
        Destination.health,
      ),
      (
        LucideIcons.footprints,
        ParityCopy.metricSteps,
        count(data.steps),
        Destination.steps,
      ),
      (
        LucideIcons.gauge,
        ParityCopy.metricHrZones13,
        hours(zoned ? z[0] + z[1] + z[2] : null),
        Destination.strain,
      ),
      (
        LucideIcons.gauge,
        ParityCopy.metricHrZones45,
        hours(zoned ? z[3] + z[4] : null),
        Destination.strain,
      ),
      if (data.strengthMin != null)
        (
          LucideIcons.dumbbell,
          ParityCopy.metricStrengthTime,
          hours(data.strengthMin),
          Destination.strain,
        ),
    ];
    return Panel(
      Column(
        children: [
          for (final (i, (icon, label, value, dest)) in rows.indexed) ...[
            if (i > 0) const Divider(height: 1, color: Colors.white10),
            InkWell(
              onTap: () => open(dest),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Row(
                  children: [
                    Icon(icon, size: 19, color: subtle),
                    const SizedBox(width: 12),
                    Expanded(child: Text(label, style: micro)),
                    const SizedBox(width: 8),
                    Text(value, style: title.copyWith(fontSize: 17)),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    );
  }

  Widget _heading(String text) => Row(
    children: [
      Expanded(child: Text(text, style: micro)),
      const Icon(LucideIcons.chevronRight, color: subtle, size: 17),
    ],
  );

  Widget _button(String label, VoidCallback tap, {IconData? icon}) => Material(
    color: Colors.white.withValues(alpha: .07),
    borderRadius: BorderRadius.circular(11),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: tap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 46),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 16, color: white),
                    const SizedBox(width: 8),
                  ],
                  Text(label, style: micro),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _arrow(String hint, IconData icon, VoidCallback? tap) => IconButton(
    tooltip: hint,
    constraints: const BoxConstraints.tightFor(width: 39, height: 42),
    padding: EdgeInsets.zero,
    onPressed: tap,
    color: white,
    disabledColor: Colors.white24,
    icon: Icon(icon, size: 19),
  );

  Widget _monitor(
    String label,
    Widget badge,
    String level,
    String sub,
    Color color,
    Destination destination,
  ) => Panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            children: [
              Text(label, style: micro),
              const Icon(LucideIcons.chevronRight, size: 14, color: white),
            ],
          ),
        ),
        const SizedBox(height: 15),
        Row(
          children: [
            Container(
              decoration: BoxDecoration(
                color: color.withValues(alpha: .11),
                borderRadius: BorderRadius.circular(7),
              ),
              padding: const EdgeInsets.all(6),
              child: badge,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FittedBox(
                alignment: Alignment.centerLeft,
                fit: BoxFit.scaleDown,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      level,
                      style: micro.copyWith(color: color),
                    ),
                    Text(sub, style: body.copyWith(fontSize: 12)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    ),
    tap: () => open(destination),
    padding: const EdgeInsets.symmetric(vertical: 19, horizontal: 14),
  );

  Widget _row(
    IconData icon,
    String label,
    Destination dest, {
    String? detail,
    Color color = white,
    VoidCallback? onTap,
    num? strain,
  }) => InkWell(
    onTap: onTap ?? () => open(dest),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        children: [
          Icon(icon, size: 19, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: body.copyWith(fontWeight: FontWeight.w700)),
                if (detail != null)
                  Text(
                    detail,
                    style: body.copyWith(fontSize: 12, color: subtle),
                  ),
              ],
            ),
          ),
          if (strain != null && strain.isFinite && strain >= 0 && strain <= 21)
            Padding(
              padding: const EdgeInsets.only(left: 6, right: 8),
              child: Text(
                figure(strain, 1),
                style: title.copyWith(color: blue, fontSize: 16),
              ),
            ),
          const Icon(LucideIcons.chevronRight, size: 16, color: subtle),
        ],
      ),
    ),
  );

  Future<void> _add(BuildContext c) async {
    final selected = await showModalBottomSheet<Destination>(
      context: c,
      backgroundColor: tile,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final (icon, label, dest) in const [
              (
                LucideIcons.play,
                ParityCopy.quickStartActivity,
                Destination.start,
              ),
              (
                LucideIcons.dumbbell,
                ParityCopy.quickLogActivity,
                Destination.log,
              ),
              (
                LucideIcons.notebookPen,
                ParityCopy.quickWriteJournal,
                Destination.journal,
              ),
              (
                LucideIcons.alarmClock,
                ParityCopy.quickSetAlarm,
                Destination.alarm,
              ),
            ])
              ListTile(
                leading: Icon(icon, color: white),
                title: Text(label, style: body),
                onTap: () => Navigator.pop(context, dest),
              ),
          ],
        ),
      ),
    );
    if (c.mounted && selected != null) open(selected);
  }
}

/// The floating four-tab pill with the detached Coach button. The shell keeps
/// its own domain indices; this only reports which of the four was tapped.
class RhythmBar extends StatelessWidget {
  const RhythmBar({
    super.key,
    required this.index,
    required this.select,
    required this.coach,
  });
  final int index;
  final ValueChanged<int> select;
  final VoidCallback coach;

  /// WHOOP 5.84.0's frosted obsidian: translucent, so the page scrolling
  /// underneath stays visible through the blur.
  static const _pill = BorderRadius.all(Radius.circular(32));
  static const _rim = BorderSide(color: Color(0x24ffffff));
  static const _frost = BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xbd1c252b), Color(0xd113191e)],
    ),
    borderRadius: _pill,
    border: Border.fromBorderSide(_rim),
  );
  static const _depth = BoxDecoration(
    borderRadius: _pill,
    boxShadow: [
      BoxShadow(color: Color(0x40000000), blurRadius: 24, offset: Offset(0, 8)),
    ],
  );

  /// The Coach orb: the same glass, tinted, with its soft radial halo.
  static const _orb = BoxDecoration(
    shape: BoxShape.circle,
    border: Border.fromBorderSide(BorderSide(color: ice)),
    gradient: RadialGradient(
      center: Alignment(-.35, -.45),
      radius: .95,
      colors: [Color(0xd9323c79), Color(0xd113191e)],
    ),
  );
  static const _halo = BoxDecoration(
    shape: BoxShape.circle,
    boxShadow: [
      BoxShadow(color: Color(0x886366ff), blurRadius: 14),
      BoxShadow(color: Color(0x40000000), blurRadius: 24, offset: Offset(0, 8)),
    ],
  );
  static final _blur = ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20);

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
      child: Row(
        children: [
          Expanded(
            child: DecoratedBox(
              decoration: _depth,
              child: ClipRRect(
                borderRadius: _pill,
                child: BackdropFilter(
                  filter: _blur,
                  child: DecoratedBox(
                    decoration: _frost,
                    child: Material(
                      type: MaterialType.transparency,
                      child: Row(
                        children: [
                          for (final (i, t) in const [
                            (LucideIcons.house, ParityCopy.navHome),
                            (LucideIcons.heartPulse, ParityCopy.navHealth),
                            (LucideIcons.users, ParityCopy.navCommunity),
                            (LucideIcons.menu, ParityCopy.navMore),
                          ].indexed)
                            Expanded(
                              child: Semantics(
                                selected: i == index,
                                button: true,
                                child: InkWell(
                                  borderRadius: _pill,
                                  onTap: () => select(i),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 11,
                                      horizontal: 4,
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          t.$1,
                                          color: i == index ? white : subtle,
                                          size: 22,
                                        ),
                                        const SizedBox(height: 4),
                                        FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            t.$2,
                                            style: body.copyWith(
                                              fontSize: 11,
                                              color: i == index
                                                  ? white
                                                  : subtle,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          DecoratedBox(
            decoration: _halo,
            child: ClipOval(
              child: BackdropFilter(
                filter: _blur,
                child: DecoratedBox(
                  decoration: _orb,
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: coach,
                      child: const SizedBox.square(
                        dimension: 56,
                        child: Icon(
                          LucideIcons.sparkles,
                          color: white,
                          size: 23,
                          semanticLabel: ParityCopy.navCoach,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _ScorePager extends StatefulWidget {
  final ValueListenable<Dashboard> source;
  final Destination first;
  const _ScorePager(this.source, this.first);
  @override
  State<_ScorePager> createState() => _ScorePagerState();
}

class _ScorePagerState extends State<_ScorePager> {
  late final controller = PageController(
    initialPage: widget.source.value.data.scores.indexWhere(
      (s) => s.route == widget.first,
    ),
  );
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => ValueListenableBuilder(
    valueListenable: widget.source,
    builder: (_, home, _) {
      final data = home.data, scores = data.scores;
      return PageView.builder(
        controller: controller,
        itemCount: scores.length,
        itemBuilder: (ctx, i) {
          final route = scores[i].route;
          return Breakdown(
            key: PageStorageKey(route),
            score: scores[i],
            data: data,
            date: home.date,
            onMore: () => home.open(route),
            badge: home.badge?.call(ctx, route, data),
            details: home.details?.call(ctx, route, data),
          );
        },
      );
    },
  );
}
