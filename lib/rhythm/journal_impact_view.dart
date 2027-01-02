// Journal Impact / Behavior Insights widgets (Slice U4).
//
// Presentation only: consumes `JournalImpactState` / `ImpactCard` from
// `journal_impact.dart` exactly as parsed — no statistics are recomputed,
// re-ordered, filtered or re-thresholded here. `helped` drives colour and the
// sign of the already-formatted `figure` drives the arrow direction. A
// confidence badge appears only when the repository supplied an adjusted q;
// otherwise the evidence sheet says so plainly (`noConfidenceNote`).
//
// All user-facing strings are the locked constants from
// `sleep_journal_copy.dart`. Headings are upper-cased only for WHOOP's caps
// style. The compact `BehaviorInsightsCard` mirrors WHOOP 5.84.0's Recovery
// "Behavior insights" preview (icon + heading + chevron, coloured pills,
// `+N more`). WHOOP's explanatory subtitle is omitted because no locked copy
// exists for it.
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'face.dart' show body, micro, subtle, title, white;
import 'journal_impact.dart';
import 'sleep_journal_copy.dart';

const _card = Color(0xff1a2026);
const _cardEdge = Color(0xff263038);
const _inset = Color(0xff12171b);
const _helped = Color(0xff3ee37a);
const _hurt = Color(0xfff5a623);
const _neutralPill = Color(0xff333b42);
const _tabular = [FontFeature.tabularFigures()];

final _heading = micro.copyWith(fontSize: 13, letterSpacing: 1.6);
final _note = body.copyWith(fontSize: 12, color: subtle);

/// +1 up, −1 down, 0 flat/unknown, read from an already-formatted figure.
int impactDirection(String figure) {
  final f = figure.trim();
  if (f.startsWith('+')) return 1;
  if (f.startsWith('-') || f.startsWith('−')) return -1;
  if (f.startsWith(higherWithMoreLabel) || f.startsWith(higherWhenLaterLabel)) {
    return 1;
  }
  if (f.startsWith(lowerWithMoreLabel) || f.startsWith(lowerWhenLaterLabel)) {
    return -1;
  }
  return 0;
}

Color _tone(bool helped) => helped ? _helped : _hurt;

IconData _arrow(int direction) => switch (direction) {
  1 => Icons.arrow_drop_up,
  -1 => Icons.arrow_drop_down,
  _ => Icons.remove,
};

// ── Full list ────────────────────────────────────────────────────────────────

/// Full Behavior insights list. [state] null means the read is in flight.
/// Not scrollable on its own; mount inside the screen's scroll view.
class JournalImpactView extends StatelessWidget {
  final JournalImpactState? state;
  final VoidCallback? onRetry;
  const JournalImpactView({super.key, required this.state, this.onRetry});

  @override
  Widget build(BuildContext context) {
    final s = state;
    return switch (s) {
      null => const Padding(
        key: Key('impact-loading'),
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(strokeWidth: 2.4, color: subtle),
          ),
        ),
      ),
      JournalImpactFailed() => _StatusCard(
        key: const Key('impact-error'),
        icon: LucideIcons.triangleAlert,
        heading: impactErrorTitle,
        message: impactErrorBody,
        action: onRetry == null
            ? null
            : _PillButton(
                key: const Key('impact-retry'),
                label: impactRetryAction,
                onTap: onRetry!,
              ),
      ),
      JournalImpactLoaded(cards: final cards) when cards.isEmpty =>
        const _StatusCard(
          key: Key('impact-empty'),
          icon: LucideIcons.lightbulb,
          heading: impactEmptyTitle,
          message: impactEmptyBody,
        ),
      JournalImpactLoaded(cards: final cards) => _CardList(cards, s.imported),
    };
  }
}

class _CardList extends StatelessWidget {
  final List<ImpactCard> cards;
  final bool imported;
  const _CardList(this.cards, this.imported);

  @override
  Widget build(BuildContext context) {
    final indexed = cards.indexed.toList();
    final tags = [
      for (final e in indexed)
        if (!e.$2.dose) e,
    ];
    final doses = [
      for (final e in indexed)
        if (e.$2.dose) e,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (tags.isNotEmpty) ...[
          _SectionLabel(tagsSectionHeading),
          for (final (i, c) in tags) ...[
            ImpactCardTile(c, imported: imported, key: Key('impact-card-$i')),
            const SizedBox(height: 12),
          ],
        ],
        if (doses.isNotEmpty) ...[
          if (tags.isNotEmpty) const SizedBox(height: 8),
          _SectionLabel(dosesSectionHeading),
          for (final (i, c) in doses) ...[
            ImpactCardTile(c, imported: imported, key: Key('impact-card-$i')),
            const SizedBox(height: 12),
          ],
        ],
        const SizedBox(height: 4),
        Text(evidenceDisclaimer, style: _note),
        const SizedBox(height: 4),
        Text(imported ? fromWhoopHistory : measuredOnlyNote, style: _note),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
    child: Semantics(
      header: true,
      child: Text(text.toUpperCase(), style: _heading.copyWith(color: subtle)),
    ),
  );
}

/// One behaviour with its outcome lines. Tapping opens the evidence sheet.
class ImpactCardTile extends StatelessWidget {
  final ImpactCard card;
  final bool imported;
  const ImpactCardTile(this.card, {this.imported = false, super.key});

  @override
  Widget build(BuildContext context) => Material(
    color: _card,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: const BorderSide(color: _cardEdge, width: .8),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: () => showImpactEvidence(context, card, imported: imported),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 14, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    card.behaviour,
                    style: title.copyWith(fontSize: 17),
                  ),
                ),
                const SizedBox(width: 6),
                const Icon(LucideIcons.chevronRight, size: 16, color: subtle),
              ],
            ),
            for (final line in card.lines) ...[
              const SizedBox(height: 12),
              card.dose ? _DoseLine(line) : _BinaryLine(line),
            ],
          ],
        ),
      ),
    ),
  );
}

/// Tag / binary layout: outcome on the left, signed figure right-aligned.
class _BinaryLine extends StatelessWidget {
  final ImpactLine line;
  const _BinaryLine(this.line);
  @override
  Widget build(BuildContext context) {
    final color = _tone(line.helped);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(_arrow(impactDirection(line.figure)), size: 22, color: color),
            const SizedBox(width: 4),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Text(line.outcome, style: body),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                line.figure,
                textAlign: TextAlign.end,
                style: body.copyWith(
                  color: color,
                  fontWeight: FontWeight.w800,
                  fontFeatures: _tabular,
                ),
              ),
            ),
          ],
        ),
        _LineFooter(line),
      ],
    );
  }
}

/// Dose layout: outcome, then the per-step figure (which can be long) on its
/// own line so it wraps instead of squeezing the outcome.
class _DoseLine extends StatelessWidget {
  final ImpactLine line;
  const _DoseLine(this.line);
  @override
  Widget build(BuildContext context) {
    final color = _tone(line.helped);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(_arrow(impactDirection(line.figure)), size: 22, color: color),
            const SizedBox(width: 4),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Text(line.outcome, style: body),
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(left: 26, top: 2),
          child: Text(
            line.figure,
            style: body.copyWith(
              color: color,
              fontWeight: FontWeight.w800,
              fontFeatures: _tabular,
            ),
          ),
        ),
        _LineFooter(line),
      ],
    );
  }
}

class _LineFooter extends StatelessWidget {
  final ImpactLine line;
  const _LineFooter(this.line);
  @override
  Widget build(BuildContext context) {
    final evidence = line.evidence;
    final confidence = line.confidence;
    if (evidence == null && confidence == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 26, top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (evidence != null) Text(evidence, style: _note),
          if (confidence != null) ...[
            const SizedBox(height: 6),
            _ConfidenceBadge(confidence),
          ],
        ],
      ),
    );
  }
}

class _ConfidenceBadge extends StatelessWidget {
  final String text;
  const _ConfidenceBadge(this.text);
  @override
  Widget build(BuildContext context) => Container(
    key: const Key('impact-confidence'),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: _inset,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: _cardEdge),
    ),
    child: Text(
      text,
      style: micro.copyWith(
        fontSize: 11,
        letterSpacing: .4,
        color: const Color(0xffc9d1d7),
        fontFeatures: _tabular,
      ),
    ),
  );
}

/// Evidence sheet: every line's figure, evidence and adjusted q (or the plain
/// note that none is reported), plus the association disclaimer.
Future<void> showImpactEvidence(BuildContext context, ImpactCard card, {bool imported = false}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xff101416),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(c).height * .85,
          ),
          child: SingleChildScrollView(
            key: const Key('impact-evidence-sheet'),
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(evidenceSheetTitle.toUpperCase(), style: _heading),
                const SizedBox(height: 8),
                Text(card.behaviour, style: title),
                for (final line in card.lines) ...[
                  const SizedBox(height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: Text(line.outcome, style: body)),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          line.figure,
                          textAlign: TextAlign.end,
                          style: body.copyWith(
                            color: _tone(line.helped),
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (line.evidence != null) ...[
                    const SizedBox(height: 4),
                    Text(line.evidence!, style: _note),
                  ],
                  const SizedBox(height: 4),
                  Text(line.confidence ?? noConfidenceNote, style: _note),
                ],
                const SizedBox(height: 20),
                Text(evidenceDisclaimer, style: body.copyWith(fontSize: 13)),
                const SizedBox(height: 6),
                Text(imported ? fromWhoopHistory : measuredOnlyNote, style: _note),
              ],
            ),
          ),
        ),
      ),
    );

// ── Compact preview (Recovery breakdown) ─────────────────────────────────────

/// WHOOP-style "Behavior insights" preview: up to [maxPills] coloured pills
/// and a `+N more` pill. Tapping the card calls [onOpen] (the full view).
class BehaviorInsightsCard extends StatelessWidget {
  final JournalImpactState? state;
  final VoidCallback? onOpen;
  final VoidCallback? onRetry;
  final int maxPills;
  const BehaviorInsightsCard({
    super.key,
    required this.state,
    this.onOpen,
    this.onRetry,
    this.maxPills = 2,
  });

  @override
  Widget build(BuildContext context) {
    final s = state;
    final Widget content = switch (s) {
      null => const Padding(
        padding: EdgeInsets.symmetric(vertical: 6),
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2, color: subtle),
        ),
      ),
      JournalImpactFailed() => Column(
        key: const Key('insights-error'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(impactErrorTitle, style: body.copyWith(color: subtle)),
          if (onRetry != null) ...[
            const SizedBox(height: 10),
            _PillButton(
              key: const Key('insights-retry'),
              label: impactRetryAction,
              onTap: onRetry!,
            ),
          ],
        ],
      ),
      JournalImpactLoaded(cards: final cards) when cards.isEmpty => Text(
        impactEmptyTitle,
        key: const Key('insights-empty'),
        style: body.copyWith(color: subtle),
      ),
      JournalImpactLoaded(cards: final cards) => _Pills(
        cards,
        maxPills < 1 ? 1 : maxPills,
      ),
    };
    return Material(
      color: _card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: _cardEdge, width: .8),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const Key('behavior-insights-card'),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 14, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(LucideIcons.lightbulb, size: 20, color: subtle),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        behaviorInsightsHeading.toUpperCase(),
                        style: _heading,
                      ),
                    ),
                  ),
                  if (onOpen != null)
                    const Icon(
                      LucideIcons.chevronRight,
                      size: 18,
                      color: subtle,
                    ),
                ],
              ),
              const SizedBox(height: 14),
              content,
              if (s case JournalImpactLoaded(imported: true))
                Text(fromWhoopHistory, style: _note),
            ],
          ),
        ),
      ),
    );
  }
}

class _Pills extends StatelessWidget {
  final List<ImpactCard> cards;
  final int max;
  const _Pills(this.cards, this.max);

  @override
  Widget build(BuildContext context) {
    final shown = cards.take(max).toList();
    final extra = cards.length - shown.length;
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final (i, c) in shown.indexed)
          if (c.lines.isNotEmpty) _BehaviourPill(c, key: Key('impact-pill-$i')),
        if (extra > 0)
          Container(
            key: const Key('impact-more'),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            decoration: BoxDecoration(
              color: _neutralPill,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              formatImpactMoreCount(extra),
              style: body.copyWith(
                fontSize: 15,
                color: const Color(0xffc9d1d7),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
      ],
    );
  }
}

class _BehaviourPill extends StatelessWidget {
  final ImpactCard card;
  const _BehaviourPill(this.card, {super.key});
  @override
  Widget build(BuildContext context) {
    final lead = card.lines.first;
    final color = _tone(lead.helped);
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 7, 14, 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .2),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(_arrow(impactDirection(lead.figure)), size: 24, color: color),
          const SizedBox(width: 2),
          Flexible(
            child: Text(
              card.behaviour,
              style: body.copyWith(
                fontSize: 15,
                color: color,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Shared states ────────────────────────────────────────────────────────────

class _StatusCard extends StatelessWidget {
  final IconData icon;
  final String heading, message;
  final Widget? action;
  const _StatusCard({
    super.key,
    required this.icon,
    required this.heading,
    required this.message,
    this.action,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: _card,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: _cardEdge, width: .8),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 22, color: subtle),
        const SizedBox(height: 12),
        Text(heading, style: title.copyWith(fontSize: 18)),
        const SizedBox(height: 6),
        Text(message, style: _bodyMuted),
        if (action != null) ...[const SizedBox(height: 16), action!],
      ],
    ),
  );
}

final _bodyMuted = body.copyWith(color: const Color(0xffc9d1d7));

class _PillButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _PillButton({super.key, required this.label, required this.onTap});
  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xff2a3238),
    borderRadius: BorderRadius.circular(22),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(LucideIcons.rotateCw, size: 15, color: white),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                style: body.copyWith(color: white, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
