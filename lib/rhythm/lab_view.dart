// Same report for on-device evaluation and the separate fictional preview.
import 'package:flutter/material.dart';
import 'day.dart';
import 'face.dart';
import 'open_models.dart';
import 'score_lab.dart';

const _sections = [
  (
    'Band scores',
    'Rhythm computes the inputs from band records. The comparison uses up to 180 recent export dates and excludes conflicting records.',
    [Check.localRecovery, Check.localSleep, Check.localStrain],
  ),
  (
    'Export formulas',
    'These scores use WHOOP measurements. Each pair of rows uses the same nights. Recovery requires 30 earlier HRV values.',
    [Check.simple, Check.sleepFormula, Check.officialSleep, Check.modeledSleep],
  ),
  (
    'Diagnostics',
    'These experiments isolate HRV weighting, sleep need and cycle timing. The last two rows use WHOOP’s timestamps to slice local heart rate. They cannot establish independent agreement.',
    [
      Check.adjustedHrv,
      Check.weighted,
      Check.regularity,
      Check.priorNeed,
      Check.otherNeed,
      Check.debt,
      Check.aligned,
      Check.activity,
    ],
  ),
];

class LabView extends StatefulWidget {
  final LabReport report;
  const LabView(this.report, {super.key});
  @override
  State<LabView> createState() => _LabViewState();
}

class _LabViewState extends State<LabView> {
  late int section;
  bool recent = false;
  void reset() {
    section = widget.report.overlap > 0 ? 0 : 1;
    recent = false;
  }

  @override
  void initState() {
    super.initState();
    reset();
  }

  @override
  void didUpdateWidget(LabView old) {
    super.didUpdateWidget(old);
    if (widget.report != old.report) reset();
  }

  @override
  Widget build(BuildContext c) {
    final lab = widget.report;
    final group = _sections[section];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        const Text('Score agreement', style: title),
        const SizedBox(height: 8),
        Text(
          '${lab.days} past dates  •  ${lab.overlap} matched band days',
          style: body.copyWith(color: ice),
        ),
        if (lab.skipped > 0)
          Text(
            '${lab.skipped} ambiguous dates or unmatched nights excluded.',
            style: body,
          ),
        if (lab.bandUnavailable)
          const Text(
            'Couldn’t load band history. The export comparison is still available.',
            style: body,
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final (index, item) in _sections.indexed)
              ChoiceChip(
                showCheckmark: false,
                label: Text(
                  item.$1,
                  style: body.copyWith(
                    fontSize: 12,
                    color: index == section ? sheet : white,
                  ),
                ),
                selected: section == index,
                selectedColor: ice,
                backgroundColor: tile,
                onSelected: (_) => setState(() => section = index),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text(group.$2, style: body.copyWith(fontSize: 13, color: subtle)),
        if (section == 0 && lab.overlap == 0)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text(
              'Keep recording with Rhythm. Imported days cannot validate the independent model.',
              style: body,
            ),
          ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Latest 30 pairs per row', style: body),
          value: recent,
          onChanged: (v) => setState(() => recent = v),
        ),
        for (final k in group.$3) ...[
          _CheckRow(
            k,
            lab.rows[k] ?? const [],
            recent,
            key: ValueKey((k, recent, lab)),
          ),
          const SizedBox(height: 10),
        ],
        Text(
          'Mean miss averages absolute errors. Positive bias means the estimate runs high. P90 is the miss that 90% of pairs are at or below. Exact matches use display precision. Tap any scored row for details.',
          style: body.copyWith(color: subtle, fontSize: 12),
        ),
      ],
    );
  }
}

class _CheckRow extends StatelessWidget {
  final Check k;
  final List<Trial> all;
  final bool recent;
  const _CheckRow(this.k, this.all, this.recent, {super.key});
  @override
  Widget build(BuildContext c) {
    final sorted = [...all]..sort((a, b) => b.day.compareTo(a.day));
    final pairs = recent ? sorted.take(30).toList() : sorted;
    final stats = Agreement.of(pairs, digits: k.digits);
    final paired = pairs.where((p) => p.base != null).toList();
    final base = Agreement.of(paired, baseline: true);
    final matched = Agreement.of(paired);
    final tone = k.recovery ? mint : ice;
    final baseTitle = switch (k) {
      Check.weighted => 'Unweighted model',
      Check.adjustedHrv => 'Stored HRV',
      Check.otherNeed => 'Prior evening',
      Check.aligned => 'Local cycle',
      _ => 'Original score',
    };
    String fmt(double v) => v.toStringAsFixed(k.digits + 1);
    return Panel(
      ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        shape: const Border(),
        collapsedShape: const Border(),
        enabled: stats != null,
        iconColor: tone,
        collapsedIconColor: subtle,
        title: Text(
          k.label,
          style: body.copyWith(color: white, fontWeight: FontWeight.w700),
        ),
        subtitle: stats == null
            ? Text(
                'No eligible pairs',
                style: body.copyWith(fontSize: 12, color: subtle),
              )
            : Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${fmt(stats.mae)} ${k.unit} mean miss  •  ${stats.count} pairs',
                      style: body.copyWith(fontSize: 13, color: tone),
                    ),
                    if (k.recovery) ...[
                      const SizedBox(height: 9),
                      LinearProgressIndicator(
                        minHeight: 4,
                        borderRadius: BorderRadius.circular(4),
                        value: stats.colors / stats.count,
                        color: mint,
                        backgroundColor: Colors.white12,
                      ),
                      const SizedBox(height: 5),
                      Text(
                        '${(100 * stats.colors / stats.count).round()}% same color  •  ${stats.reversals} red/green flips',
                        style: body.copyWith(fontSize: 12, color: subtle),
                      ),
                    ],
                  ],
                ),
              ),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        children: [
          if (stats != null) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Bias ${fmt(stats.bias)}   •   P90 ${fmt(stats.p90)}   •   ${stats.matches} exact',
                style: body.copyWith(fontSize: 13),
              ),
            ),
            if (base != null && matched != null)
              Padding(
                padding: const EdgeInsets.only(top: 7),
                child: Text(
                  'Mean miss on ${base.count} common dates\n$baseTitle ${fmt(base.mae)}  •  Candidate ${fmt(matched.mae)}',
                  style: body.copyWith(fontSize: 13, color: ice),
                ),
              ),
            const SizedBox(height: 12),
            _line('Date', 'Estimate', 'WHOOP'),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: ListView.builder(
                primary: false,
                shrinkWrap: true,
                itemCount: pairs.length,
                itemBuilder: (c, i) {
                  final p = pairs[i];
                  return _line(
                    p.day,
                    p.prediction.toStringAsFixed(k.digits),
                    p.reference.toStringAsFixed(k.digits),
                  );
                },
              ),
            ),
          ],
        ],
      ),
      padding: EdgeInsets.zero,
    );
  }

  Widget _line(String a, String b, String d) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        for (final (i, v) in [a, b, d].indexed)
          Expanded(
            flex: i == 0 ? 3 : 2,
            child: Text(
              v,
              textAlign: i > 0 ? TextAlign.right : TextAlign.left,
              style: body.copyWith(fontSize: 12),
            ),
          ),
      ],
    ),
  );
}
