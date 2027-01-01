import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'day.dart';
import 'face.dart';
import 'healthspan.dart';
import 'healthspan_view.dart';
import 'parity_copy.dart';
import 'stress.dart' show StressPreviewCard;
import 'stress_day.dart' show StressDay;

enum ToolPage {
  sleep('Sleep planner', LucideIcons.moon),
  activity('Activities and strength', LucideIcons.dumbbell),
  journal('Journal', LucideIcons.notebookPen),
  insights('Journal insights', LucideIcons.chartNoAxesCombined),
  breath('Guided breathing', LucideIcons.wind),
  alarm('Alarm', LucideIcons.alarmClock),
  profile('Profile and settings', LucideIcons.userRound),
  device('Band check', LucideIcons.watch),
  compare('Compare with WHOOP', LucideIcons.arrowLeftRight),
  data('Data and backups', LucideIcons.database),
  healthspan(ParityCopy.moreHealthspan, LucideIcons.orbit),
  healthDetails(ParityCopy.moreHealthDetails, LucideIcons.clipboardList),
  whoop(ParityCopy.moreWhoopAccount, LucideIcons.link2);

  final String label;
  final IconData icon;
  const ToolPage(this.label, this.icon);
}

class MorePage extends StatelessWidget {
  const MorePage(this.open, {super.key});
  final ValueChanged<ToolPage> open;
  @override
  Widget build(BuildContext context) => Container(
    decoration: sky,
    child: ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, floatingBarClearance(context)),
      children: [
        Text('More', style: title.copyWith(fontSize: 29)),
        for (final (name, items) in const [
          (
            'TRAINING AND SLEEP',
            [ToolPage.activity, ToolPage.sleep, ToolPage.alarm],
          ),
          (
            'WELLNESS',
            [
              ToolPage.healthspan,
              ToolPage.healthDetails,
              ToolPage.journal,
              ToolPage.insights,
              ToolPage.breath,
            ],
          ),
          (
            'MY ACCOUNT',
            [
              ToolPage.profile,
              ToolPage.device,
              ToolPage.whoop,
              ToolPage.compare,
              ToolPage.data,
            ],
          ),
        ]) ...[
          const SizedBox(height: 24),
          Text(name, style: micro.copyWith(color: subtle)),
          const SizedBox(height: 10),
          Panel(
            Column(
              children: [
                for (final (i, t) in items.indexed) ...[
                  if (i != 0) const Divider(height: 1, color: Colors.white10),
                  ListTile(
                    leading: Icon(t.icon, color: ice, size: 20),
                    minLeadingWidth: 20,
                    title: Text(
                      t.label,
                      style: body.copyWith(
                        color: white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    trailing: const Icon(
                      LucideIcons.chevronRight,
                      color: subtle,
                      size: 17,
                    ),
                    onTap: () => open(t),
                  ),
                ],
              ],
            ),
            padding: EdgeInsets.zero,
          ),
        ],
      ],
    ),
  );
}

/// The dark Health tab. Plain inputs only: the app reads them, the preview and
/// tests make them up.
class HealthLanding extends StatelessWidget {
  const HealthLanding({
    super.key,
    required this.data,
    required this.linked,
    required this.healthspan,
    required this.stress,
    required this.open,
    this.healthspanFailed = false,
    this.failed = false,
    this.vitalsOnly = false,
    this.live,
    this.onRetry,
    this.onDetails,
  });

  /// Null while today is still being read.
  final DayReadings? data;

  /// True when the band is connected, false when it is not, null without one.
  final bool? linked;

  /// Null while loading.
  final Healthspan? healthspan;
  final bool healthspanFailed, failed, vitalsOnly;
  final StressDay? stress;
  final StressPoint? live;
  final ValueChanged<Destination> open;
  final VoidCallback? onRetry, onDetails;

  @override
  Widget build(BuildContext context) {
    final data = this.data;
    final (status, tint, icon) = switch (linked) {
      true => (ParityCopy.statusConnected, mint, LucideIcons.check),
      false => (ParityCopy.statusOffline, subtle, LucideIcons.chevronRight),
      null => (ParityCopy.statusNotPaired, subtle, LucideIcons.chevronRight),
    };
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(16, 16, 16, floatingBarClearance(context)),
      children: [
        Center(
          child: Semantics(
            header: true,
            child: Text(
              ParityCopy.healthTitle,
              style: micro.copyWith(fontSize: 15, letterSpacing: 1.8),
            ),
          ),
        ),
        const SizedBox(height: 18),
        Panel(
          Row(
            children: [
              const Icon(LucideIcons.watch, color: subtle, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Text(status, style: micro.copyWith(fontSize: 13)),
              ),
              Icon(icon, color: tint, size: 20),
            ],
          ),
          color: Colors.black,
          tap: () => open(Destination.device),
        ),
        const SizedBox(height: 18),
        HealthspanHeroCard(
          data: healthspan,
          failed: healthspanFailed,
          vitalsOnly: vitalsOnly,
          onOpenDetail: () => open(Destination.healthspan),
          onRetry: onRetry,
        ),
        const SizedBox(height: 22),
        if (failed)
          Panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(ParityCopy.loadErrorRetry, style: body),
                if (onRetry != null)
                  TextButton(
                    onPressed: onRetry,
                    child: const Text(
                      ParityCopy.retryAction,
                      style: TextStyle(color: ice),
                    ),
                  ),
              ],
            ),
          )
        else if (data != null)
          HealthMonitorCard(data, onTap: () => open(Destination.health)),
        // Stress is a score, which Vitals only leaves out.
        if (data != null && !vitalsOnly) ...[
          const SizedBox(height: 18),
          StressPreviewCard(
            day: stress,
            live: live,
            onTap: () => open(Destination.stress),
          ),
        ],
        if (onDetails != null) ...[
          const SizedBox(height: 18),
          Panel(
            Column(
              children: [
                for (final (i, label) in const [
                  ParityCopy.moreHealthDetails,
                  ParityCopy.moreFitnessAge,
                ].indexed) ...[
                  if (i > 0) const Divider(height: 1, color: Colors.white10),
                  ListTile(
                    title: Text(
                      label,
                      style: body.copyWith(
                        color: white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    trailing: const Icon(
                      LucideIcons.chevronRight,
                      color: subtle,
                      size: 17,
                    ),
                    onTap: onDetails,
                  ),
                ],
              ],
            ),
            padding: EdgeInsets.zero,
          ),
        ],
      ],
    );
  }
}

enum Ranking {
  recovery('Recovery', '%'),
  strain('Strain', ''),
  sleep('Sleep', '');

  const Ranking(this.label, this.unit);
  final String label, unit;
  num? read(TrendDay d) => switch (this) {
    Ranking.recovery => d.recovery,
    Ranking.strain => d.strain,
    Ranking.sleep => d.sleep,
  };
  String show(num value) => this == Ranking.sleep
      ? hours(value)
      : '${figure(value, this == Ranking.strain ? 1 : 0)}$unit';
  String card(String date, num value) =>
      'Ryme | $date | $label | ${this == Ranking.sleep ? value.round().toString() : figure(value, this == Ranking.strain ? 1 : 0)}${this == Ranking.sleep ? ' min' : unit}';
  double? parse(String text, String date) {
    // Accept pre-rename cards while still validating the entire formatted row.
    final normalized = text.trim().replaceFirst(
      RegExp(r'^Rhythm \| '),
      'Ryme | ',
    );
    final parts = normalized.split(' | ');
    if (parts.length != 4 ||
        parts[0] != 'Ryme' ||
        parts[1] != date ||
        parts[2] != label) {
      return null;
    }
    final n = double.tryParse(parts.last.split(' ').first.replaceAll('%', ''));
    if (n == null ||
        !n.isFinite ||
        n < 0 ||
        n >
            switch (this) {
              Ranking.recovery => 100,
              Ranking.sleep => 1500,
              Ranking.strain => 21,
            }) {
      return null;
    }
    return card(date, n) == normalized ? n : null;
  }
}

/// Session-only scorecards. No directory, auto-upload or account linkage.
class CirclePage extends StatefulWidget {
  final List<TrendDay> week;
  final bool demo;
  final Future<void> Function()? refresh;
  const CirclePage(this.week, {super.key, this.demo = false, this.refresh});
  @override
  State<CirclePage> createState() => _CirclePageState();
}

class _CirclePageState extends State<CirclePage> {
  Ranking mode = Ranking.recovery;
  final cards = <(String, Ranking, String), double>{};
  String? selected;
  Future<void> add(String date) async {
    final m = mode;
    String name = '', code = '';
    final form = GlobalKey<FormState>();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Add ${m.label.toLowerCase()} result'),
        content: SingleChildScrollView(
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Use a scorecard your friend shared for $date. Results stay in this session.',
                  style: body,
                ),
                TextFormField(
                  maxLength: 24,
                  decoration: const InputDecoration(labelText: 'Display name'),
                  onChanged: (s) => name = s.trim(),
                  validator: (_) => name.isEmpty || name.toLowerCase() == 'you'
                      ? 'Choose a friend’s name'
                      : null,
                ),
                TextFormField(
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Paste scorecard',
                  ),
                  onChanged: (s) => code = s,
                  validator: (_) => m.parse(code, date) == null
                      ? 'Check the date and metric'
                      : null,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(c, true);
            },
            child: const Text('Add result'),
          ),
        ],
      ),
    );
    if (accepted == true && mounted) {
      setState(() => cards[(date, m, name)] = m.parse(code, date)!);
    }
  }

  @override
  Widget build(BuildContext c) {
    final week = widget.week;
    final current =
        week.where((d) => d.day == selected).firstOrNull ?? week.lastOrNull;
    final date = current?.day;
    final mine = current == null ? null : mode.read(current);
    final rows = <String, num>{
      'You': ?mine,
      for (final e in cards.entries)
        if (e.key.$1 == date && e.key.$2 == mode) e.key.$3: e.value,
    }.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return Container(
      decoration: sky,
      child: ListView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, floatingBarClearance(c)),
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Community', style: title.copyWith(fontSize: 29)),
              ),
              if (widget.refresh != null)
                IconButton(
                  tooltip: 'Refresh results',
                  onPressed: widget.refresh,
                  icon: const Icon(
                    LucideIcons.refreshCw,
                    color: white,
                    size: 19,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 18),
          const Text('Private leaderboard', style: title),
          const SizedBox(height: 8),
          const Text(
            'Compare a single day with friends. No profile or measurements are sent automatically.',
            style: body,
          ),
          const SizedBox(height: 18),
          if (date != null) ...[
            Row(
              children: [
                for (final d in week)
                  Expanded(
                    child: InkWell(
                      onTap: () => setState(() => selected = d.day),
                      child: Container(
                        alignment: Alignment.center,
                        height: 38,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          color: d.day == date ? white : Colors.transparent,
                        ),
                        child: Text(
                          d.day.substring(8),
                          style: body.copyWith(
                            color: d.day == date ? sheet : subtle,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 15),
            Row(
              children: [
                for (final m in Ranking.values)
                  Expanded(
                    child: TextButton(
                      onPressed: () => setState(() => mode = m),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        backgroundColor: m == mode ? tile : Colors.transparent,
                      ),
                      child: Text(
                        m.label,
                        style: micro.copyWith(
                          fontSize: 12,
                          letterSpacing: 0,
                          color: m == mode ? white : subtle,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$date   /   ${mode == Ranking.sleep ? 'TIME ASLEEP' : mode.label.toUpperCase()}',
                    style: micro,
                  ),
                  const SizedBox(height: 8),
                  if (rows.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text('No results for this date.', style: body),
                    ),
                  for (final (i, entry) in rows.indexed)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        radius: 14,
                        backgroundColor: sheet,
                        child: Text('${i + 1}', style: micro),
                      ),
                      title: Text(
                        entry.key,
                        style: body,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Text(
                        mode.show(entry.value),
                        style: title.copyWith(
                          color: entry.key == 'You' ? mint : white,
                        ),
                      ),
                      onLongPress: entry.key == 'You'
                          ? null
                          : () => setState(
                              () => cards.remove((date, mode, entry.key)),
                            ),
                    ),
                  if (mine != null) ...[
                    const Divider(color: Colors.white12),
                    Text(
                      mode.card(date, mine),
                      style: body.copyWith(fontSize: 12, color: subtle),
                    ),
                    const SizedBox(height: 6),
                    TextButton.icon(
                      onPressed: () async {
                        try {
                          await Clipboard.setData(
                            ClipboardData(text: mode.card(date, mine)),
                          );
                        } catch (_) {
                          if (c.mounted) {
                            ScaffoldMessenger.of(c).showSnackBar(
                              const SnackBar(
                                content: Text('Clipboard unavailable.'),
                              ),
                            );
                          }
                          return;
                        }
                        if (c.mounted) {
                          ScaffoldMessenger.of(c).showSnackBar(
                            const SnackBar(
                              content: Text('Copied the displayed scorecard.'),
                            ),
                          );
                        }
                      },
                      icon: const Icon(LucideIcons.copy, size: 16),
                      label: const Text('Copy my scorecard'),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => add(date),
              icon: const Icon(LucideIcons.plus),
              label: const Text('Add a friend’s result'),
            ),
            const SizedBox(height: 12),
            Text(
              'Uses saved daily values. Long press a result to remove it. Friends’ results clear when you close the app.',
              style: body.copyWith(fontSize: 12, color: subtle),
            ),
          ] else
            const Text('No dates available yet.', style: body),
        ],
      ),
    );
  }
}
