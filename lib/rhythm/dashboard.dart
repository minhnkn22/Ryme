import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'day.dart';
import 'face.dart';

class Dashboard extends StatelessWidget {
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
  });

  void _score(BuildContext c, Score score) {
    Navigator.push(
      c,
      MaterialPageRoute<void>(
        builder: (_) => _ScorePager(data, date, score.route, open),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scores = data.scores;
    final items = data.entries;
    final stress = data.stress;
    final point = data.recentStress;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 40),
      children: [
        Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(fit: BoxFit.scaleDown, child: avatar),
              ),
            ),
            Panel(
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _arrow('Previous day', LucideIcons.chevronLeft, previous),
                  Semantics(
                    button: true,
                    label: 'Calendar',
                    child: GestureDetector(
                      onTap: calendar,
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
                          child: Text(date.toUpperCase(), style: micro),
                        ),
                      ),
                    ),
                  ),
                  _arrow('Next day', LucideIcons.chevronRight, next),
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
                    label: 'Devices',
                    child: SizedBox(
                      height: 44,
                      child: FittedBox(fit: BoxFit.scaleDown, child: device),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 19),
        const Center(child: logo),
        const SizedBox(height: 21),
        ...notices,
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, score) in scores.indexed) ...[
              if (i > 0) const SizedBox(width: 18),
              Expanded(
                child: Dial(
                  score,
                  target: i == 2 ? data.target : null,
                  onTap: () => _score(context, score),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 25),
        if (today) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: curve,
                boxShadow: const [
                  BoxShadow(
                    color: Color(0xff1b1f22),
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
                    const Icon(
                      LucideIcons.chevronRight,
                      color: subtle,
                      size: 17,
                    ),
                  ],
                ),
                tap: () => open(Destination.plan),
                padding: const EdgeInsets.fromLTRB(18, 18, 14, 20),
              ),
            ),
          ),
          const SizedBox(height: 18),
        ],
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _monitor(
                  'Health monitor',
                  LucideIcons.heartPulse,
                  data.measured == data.vitals.length
                      ? 'Recorded'
                      : data.measured == 0
                      ? 'Waiting'
                      : 'Partial',
                  '${data.measured}/${data.vitals.length} vitals',
                  data.measured == data.vitals.length ? mint : subtle,
                  Destination.health,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _monitor(
                  'Stress monitor',
                  LucideIcons.activity,
                  point != null
                      ? stressBand(point.score)
                      : stress == null
                      ? 'No reading'
                      : data.stressLevel ?? 'Recorded',
                  point != null
                      ? '${point.score.toStringAsFixed(1)}  •  ${clockAt(point.at)}'
                      : stress == null
                      ? 'Overnight'
                      : '${figure(stress)}/100 • Night',
                  point != null
                      ? (point.score >= 2 ? amber : mint)
                      : stress == null
                      ? subtle
                      : ice,
                  Destination.stress,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: Text(today ? 'My Day' : 'Day overview', style: title),
            ),
            if (today)
              IconButton.filled(
                tooltip: 'Add to my day',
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
        if (today) ...[
          Material(
            color: Colors.transparent,
            child: Ink(
              decoration: BoxDecoration(
                borderRadius: curve,
                gradient: const LinearGradient(
                  colors: [Color(0xff425262), Color(0xff303d48)],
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
                          'Daily Outlook',
                          style: body.copyWith(
                            color: white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const Icon(
                        LucideIcons.chevronRight,
                        color: white,
                        size: 17,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
        ],
        Panel(
          Column(
            children: [
              Row(
                children: [
                  const Expanded(child: Text('MY ACTIVITIES', style: micro)),
                  IconButton(
                    tooltip: 'Day timeline',
                    onPressed: () => open(Destination.timeline),
                    icon: const Icon(
                      LucideIcons.expand,
                      size: 17,
                      color: white,
                    ),
                  ),
                ],
              ),
              if (items.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    data.extraFailed
                        ? 'Couldn’t read activities. Pull down to retry.'
                        : 'No activities recorded yet.',
                    style: body.copyWith(color: subtle),
                  ),
                ),
              for (final item in items) ...[
                const Divider(height: 1, color: Colors.white10),
                _row(
                  item.icon,
                  item.name,
                  item.sleep ? Destination.sleep : Destination.timeline,
                  detail: item.time,
                  strain: item.session?['strain'] as num?,
                  onTap: item.session == null || workout == null
                      ? null
                      : () => workout!(item.session!),
                  color: item.sleep ? ice : blue,
                ),
              ],
              if (today) ...[
                const Divider(height: 1, color: Colors.white10),
                _row(
                  LucideIcons.play,
                  'Start activity',
                  Destination.start,
                  color: mint,
                ),
              ],
            ],
          ),
          padding: const EdgeInsets.fromLTRB(16, 5, 12, 5),
          tap: () => open(Destination.timeline),
        ),
        if (data.pulse.any((v) => v != null)) ...[
          const SizedBox(height: 14),
          Panel(
            PulsePlot(data.pulse, data.midnight),
            tap: () => open(Destination.timeline),
          ),
        ],
        const SizedBox(height: 14),
        Panel(
          Column(
            children: [
              _row(LucideIcons.notebookPen, 'Journal', Destination.journal),
              const Divider(height: 1, color: Colors.white10),
              _row(
                LucideIcons.footprints,
                'Steps',
                Destination.steps,
                detail: count(data.steps),
              ),
              if (today) ...[
                const Divider(height: 1, color: Colors.white10),
                _row(LucideIcons.alarmClock, 'Alarm', Destination.alarm),
              ],
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        ),
        if (status != null) ...[
          const SizedBox(height: 16),
          Center(child: status!),
        ],
      ],
    );
  }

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
    IconData icon,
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
              Text(label.toUpperCase(), style: micro),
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
              child: Icon(icon, color: color, size: 18),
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
                      level.toUpperCase(),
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
              (LucideIcons.play, 'Start activity', Destination.start),
              (LucideIcons.dumbbell, 'Log past activity', Destination.log),
              (
                LucideIcons.notebookPen,
                'Write in journal',
                Destination.journal,
              ),
              (LucideIcons.alarmClock, 'Set alarm', Destination.alarm),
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
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: sheet,
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
        child: Row(
          children: [
            Expanded(
              child: Panel(
                Row(
                  children: [
                    for (final (i, t) in const [
                      (LucideIcons.house, 'Home'),
                      (LucideIcons.heartPulse, 'Health'),
                      (LucideIcons.users, 'Community'),
                      (LucideIcons.menu, 'More'),
                    ].indexed)
                      Expanded(
                        child: Semantics(
                          selected: i == index,
                          button: true,
                          child: InkWell(
                            onTap: () => select(i),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    t.$1,
                                    color: i == index ? white : subtle,
                                    size: 21,
                                  ),
                                  const SizedBox(height: 5),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      t.$2,
                                      style: body.copyWith(
                                        fontSize: 11,
                                        color: i == index ? white : subtle,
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
                padding: EdgeInsets.zero,
              ),
            ),
            const SizedBox(width: 10),
            Panel(
              Container(
                width: 37,
                height: 37,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: ice),
                  boxShadow: const [
                    BoxShadow(color: Color(0x886366ff), blurRadius: 14),
                  ],
                  gradient: const LinearGradient(
                    colors: [Color(0xff323c79), sheet],
                  ),
                ),
                child: const Icon(
                  LucideIcons.sparkles,
                  color: white,
                  size: 19,
                  semanticLabel: 'Coach',
                ),
              ),
              tap: coach,
              padding: const EdgeInsets.all(12),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ScorePager extends StatefulWidget {
  final DayReadings data;
  final String date;
  final Destination first;
  final ValueChanged<Destination> open;
  const _ScorePager(this.data, this.date, this.first, this.open);
  @override
  State<_ScorePager> createState() => _ScorePagerState();
}

class _ScorePagerState extends State<_ScorePager> {
  late final controller = PageController(
    initialPage: widget.data.scores.indexWhere((s) => s.route == widget.first),
  );
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final scores = widget.data.scores;
    return PageView.builder(
      controller: controller,
      itemCount: scores.length,
      itemBuilder: (ctx, i) => Breakdown(
        key: PageStorageKey(scores[i].route),
        score: scores[i],
        data: widget.data,
        date: widget.date,
        onMore: () => widget.open(scores[i].route),
      ),
    );
  }
}
