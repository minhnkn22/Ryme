// Ryme dark widgets for provisional (WHOOP-seeded) Day-1 Recovery (Slice U1).
//
// Standalone: W mounts [SeedRecoveryBadge] under the Recovery dial in the
// Recovery breakdown (UX_BLUEPRINT §4.1, captures 43_recovery_*), and may open
// [showSeedExplainer] from any seeded surface. Every user-facing string comes
// verbatim from `seed_copy.dart` (E1); this file adds no copy of its own.
//
// Honesty rules honoured here:
// - Nothing is drawn for a missing value: a refused input shows its refusal
//   reason, an offset that does not exist shows `—` (from the E1 formatter),
//   and a non-finite score shows `—` instead of a number.
// - The toggle is not optimistic: the switch only flips once the injected
//   writer acknowledges the save, and every async continuation checks
//   `mounted` before touching state.
// - Once seeding is switched off the sheet stops showing the seeded score and
//   its inputs immediately, matching `kSeedToggleSubtitle`.

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'day.dart' show amber, green, recoveryTint, red;
import 'face.dart' show body, curve, micro, sheet, subtle, tile, title, white;
import 'seed.dart' show SeedInput, SeedRecovery, SeedStore;
import 'seed_copy.dart';

/// Persists the seeded-Recovery switch. Returns `true` only when the write was
/// acknowledged. Defaults to [SeedStore.setEnabled].
typedef SeedToggle = Future<bool> Function(bool enabled);

// ── Local palette (Ryme dark, UX_BLUEPRINT §0) ──────────────────────────────
const _pillFill = Color(0xff1a2126);
const _hairline = Color(0xff2b353c);
const _card = Color(0xff181e24);
const _soft = Color(0xffe0e5e9);
const _tabular = [FontFeature.tabularFigures()];

bool _readSeedEnabled() => SeedStore.enabled;

/// The crisp pill shown under the Recovery dial while the score is seeded:
/// `Calibrating · seeded from WHOOP · X/14 native nights` plus an info glyph.
/// Tapping it opens [SeedExplainerSheet] unless [onTap] overrides the action.
class SeedRecoveryBadge extends StatelessWidget {
  final SeedRecovery seed;

  /// Current switch state for the explainer. `null` reads [SeedStore.enabled].
  final bool? enabled;

  /// Writer for the explainer's switch. `null` uses [SeedStore.setEnabled].
  final SeedToggle? onToggle;

  /// Called after the explainer's switch was saved successfully.
  final ValueChanged<bool>? onEnabledChanged;

  /// Replaces the default "open the explainer" tap.
  final VoidCallback? onTap;

  const SeedRecoveryBadge({
    super.key,
    required this.seed,
    this.enabled,
    this.onToggle,
    this.onEnabledChanged,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final label = seedBadgeText(seed.nativeNights);
    return Semantics(
      button: true,
      label: label,
      hint: kSeedLearnMoreAction,
      excludeSemantics: true,
      child: Tooltip(
        message: kSeedLearnMoreAction,
        excludeFromSemantics: true,
        child: Material(
          color: _pillFill,
          shape: const StadiumBorder(side: BorderSide(color: _hairline)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap:
                onTap ??
                () => showSeedExplainer(
                  context,
                  seed: seed,
                  enabled: enabled,
                  onToggle: onToggle,
                  onEnabledChanged: onEnabledChanged,
                ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
                child: _BadgeContent(label: label, score: seed.score),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BadgeContent extends StatelessWidget {
  final String label;
  final double score;
  final bool showInfo;
  const _BadgeContent({
    required this.label,
    required this.score,
    this.showInfo = true,
  });

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: recoveryTint(score.isFinite ? score : null),
        ),
      ),
      const SizedBox(width: 8),
      Flexible(
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 12.5,
            height: 1.25,
            fontWeight: FontWeight.w600,
            color: _soft,
            fontFeatures: _tabular,
          ),
        ),
      ),
      if (showInfo) ...[
        const SizedBox(width: 6),
        const Icon(LucideIcons.info, size: 15, color: subtle),
      ],
    ],
  );
}

/// Compact `Seeded estimate` tag for mini-rings and week strips.
class SeedEstimateTag extends StatelessWidget {
  const SeedEstimateTag({super.key});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const ShapeDecoration(
      color: _pillFill,
      shape: StadiumBorder(side: BorderSide(color: _hairline)),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Text(
        kSeedEstimateLabel,
        style: micro.copyWith(
          fontSize: 10,
          letterSpacing: .4,
          color: _soft,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );
}

/// Opens the provisional Recovery explainer as a dark modal sheet.
///
/// Pass [seed] for a published estimate, or `seed: null` with one of the E1
/// `kSeedAbsent*` reasons in [absentReason] to explain why nothing is shown
/// (the switch stays available so a disabled seed can be re-enabled).
Future<void> showSeedExplainer(
  BuildContext context, {
  SeedRecovery? seed,
  String? absentReason,
  bool? enabled,
  SeedToggle? onToggle,
  ValueChanged<bool>? onEnabledChanged,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: sheet,
  barrierColor: Colors.black.withValues(alpha: .6),
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
  ),
  builder: (_) => FractionallySizedBox(
    heightFactor: .92,
    child: SeedExplainerSheet(
      seed: seed,
      absentReason: absentReason,
      enabled: enabled,
      onToggle: onToggle,
      onEnabledChanged: onEnabledChanged,
    ),
  ),
);

/// Body of the provisional Recovery explainer: estimate disclosure, per-input
/// breakdown (own vs WHOOP nights, offset source and value or refusal reason),
/// top drivers, how-it-works notes and the seeded-Recovery switch.
class SeedExplainerSheet extends StatefulWidget {
  final SeedRecovery? seed;
  final String? absentReason;
  final bool? enabled;
  final SeedToggle? onToggle;
  final ValueChanged<bool>? onEnabledChanged;

  const SeedExplainerSheet({
    super.key,
    this.seed,
    this.absentReason,
    this.enabled,
    this.onToggle,
    this.onEnabledChanged,
  });

  @override
  State<SeedExplainerSheet> createState() => _SeedExplainerSheetState();
}

class _SeedExplainerSheetState extends State<SeedExplainerSheet> {
  late bool _enabled = widget.enabled ?? _readSeedEnabled();
  bool _saving = false;
  bool _failed = false;

  Future<void> _toggle(bool next) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    bool ok;
    try {
      ok = await (widget.onToggle ?? SeedStore.setEnabled)(next);
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (ok) {
        _enabled = next;
      } else {
        _failed = true;
      }
    });
    if (ok) widget.onEnabledChanged?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final seed = _enabled ? widget.seed : null;
    final absent = !_enabled ? kSeedAbsentDisabled : widget.absentReason;
    final usesLevel =
        seed?.inputs.any(
          (i) => i.refusal == null && i.offsetSource == 'level',
        ) ??
        false;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        10,
        20,
        20 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xff3a444b),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 18),
          _Header(seed: seed),
          if (seed != null) ...[
            const SizedBox(height: 12),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DecoratedBox(
                decoration: const ShapeDecoration(
                  color: _pillFill,
                  shape: StadiumBorder(side: BorderSide(color: _hairline)),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: _BadgeContent(
                    label: seedBadgeText(seed.nativeNights),
                    score: seed.score,
                    showInfo: false,
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Text(kSeedEstimateDisclosure, style: body),
          if (absent != null && absent.isNotEmpty) ...[
            const SizedBox(height: 14),
            _Notice(absent),
          ],
          if (seed != null) ...[
            const SizedBox(height: 24),
            _Heading(kSeedInputsHeading),
            Text(
              seedUsedInputsSummary(seed),
              style: body.copyWith(color: subtle, fontSize: 14),
            ),
            const SizedBox(height: 10),
            _InputsCard(seed.inputs),
            if (seedInputsHaveMixedCounts(seed.inputs)) ...[
              const SizedBox(height: 8),
              Text(
                kSeedMixedCountsNote,
                style: body.copyWith(color: subtle, fontSize: 13),
              ),
            ],
            if (seed.drivers.isNotEmpty) ...[
              const SizedBox(height: 24),
              _Heading(kSeedDriversHeading),
              _Drivers(seed.drivers),
            ],
          ],
          const SizedBox(height: 24),
          _Heading(kSeedHowItWorksHeading),
          _Paragraph(kSeedTakeoverNote),
          _Paragraph(kSeedNativeScopeNote),
          if (usesLevel) _Paragraph(kSeedLevelCaveat),
          _Paragraph(kSeedVendorNote),
          const SizedBox(height: 14),
          _SeedSwitchCard(
            title: kSeedToggleTitle,
            subtitle: kSeedToggleSubtitle,
            value: _enabled,
            saving: _saving,
            failed: _failed,
            onChanged: _toggle,
          ),
          const SizedBox(height: 20),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: white,
              foregroundColor: sheet,
              minimumSize: const Size.fromHeight(50),
              shape: const StadiumBorder(),
              textStyle: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            onPressed: () => Navigator.maybePop(context),
            child: const Text(kSeedDoneAction, textAlign: TextAlign.center),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final SeedRecovery? seed;
  const _Header({required this.seed});

  @override
  Widget build(BuildContext context) {
    final s = seed;
    final finite = s != null && s.score.isFinite;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(kSeedExplainerTitle, style: title.copyWith(fontSize: 22)),
        ),
        if (s != null) ...[
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                finite ? '${s.score.round()}%' : '—',
                style: TextStyle(
                  fontSize: 30,
                  height: 1.05,
                  fontWeight: FontWeight.w800,
                  color: recoveryTint(finite ? s.score : null),
                  fontFeatures: _tabular,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                kSeedDialNote.toUpperCase(),
                style: micro.copyWith(color: subtle, fontSize: 10),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  final String text;
  const _Heading(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Semantics(
      header: true,
      child: Text(
        text.toUpperCase(),
        style: micro.copyWith(letterSpacing: 1.4),
      ),
    ),
  );
}

class _Paragraph extends StatelessWidget {
  final String text;
  const _Paragraph(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Text(text, style: body.copyWith(color: subtle, fontSize: 14)),
  );
}

class _Notice extends StatelessWidget {
  final String text;
  const _Notice(this.text);

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: _card,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: _hairline),
    ),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(LucideIcons.info, size: 16, color: subtle),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: body.copyWith(fontSize: 14))),
        ],
      ),
    ),
  );
}

class _InputsCard extends StatelessWidget {
  final List<SeedInput> inputs;
  const _InputsCard(this.inputs);

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: _card,
      borderRadius: curve,
      border: Border.all(color: _hairline),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (int i = 0; i < inputs.length; i++) ...[
            if (i > 0) const Divider(height: 1, thickness: 1, color: _hairline),
            _InputRow(inputs[i]),
          ],
        ],
      ),
    ),
  );
}

class _InputRow extends StatelessWidget {
  final SeedInput input;
  const _InputRow(this.input);

  @override
  Widget build(BuildContext context) {
    final refused = input.refusal != null;
    final source = input.offsetSource;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 4,
              children: [
                Text(
                  seedInputDisplayName(input.label).toUpperCase(),
                  style: micro.copyWith(
                    fontSize: 12,
                    letterSpacing: 1.1,
                    color: refused ? subtle : white,
                  ),
                ),
                Text(
                  seedInputCountsText(input),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: _soft,
                    fontFeatures: _tabular,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (refused)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(
                      LucideIcons.circleSlash,
                      size: 14,
                      color: amber,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      seedRefusalText(input.refusal),
                      style: body.copyWith(fontSize: 13.5, color: amber),
                    ),
                  ),
                ],
              )
            else ...[
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: tile,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Text(
                        seedOffsetSourceLabel(source),
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: _soft,
                        ),
                      ),
                    ),
                  ),
                  Text(
                    seedOffsetValueText(input),
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: white,
                      fontFeatures: _tabular,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                seedOffsetSourceExplanation(source),
                style: body.copyWith(fontSize: 13.5, color: subtle),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Drivers extends StatelessWidget {
  final List<({String label, double contribution})> drivers;
  const _Drivers(this.drivers);

  @override
  Widget build(BuildContext context) {
    final sorted = [
      for (final d in drivers)
        if (d.contribution.isFinite) d,
    ]..sort((a, b) => b.contribution.abs().compareTo(a.contribution.abs()));
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final d in sorted)
          _DriverChip(
            label: seedInputShortName(d.label),
            contribution: d.contribution,
          ),
      ],
    );
  }
}

class _DriverChip extends StatelessWidget {
  final String label;
  final double contribution;
  const _DriverChip({required this.label, required this.contribution});

  @override
  Widget build(BuildContext context) {
    final up = contribution > 0;
    final down = contribution < 0;
    final tint = up ? green : (down ? amber : subtle);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: up || down ? tint.withValues(alpha: .14) : tile,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 6, 12, 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              up
                  ? Icons.arrow_drop_up
                  : (down ? Icons.arrow_drop_down : LucideIcons.minus),
              size: up || down ? 20 : 12,
              color: tint,
            ),
            const SizedBox(width: 2),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: up || down ? tint : _soft,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SeedSwitchCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool value;
  final bool saving;
  final bool failed;
  final ValueChanged<bool> onChanged;

  const _SeedSwitchCard({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.saving,
    required this.failed,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: _card,
      borderRadius: curve,
      border: Border.all(color: _hairline),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MergeSemantics(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        style: body.copyWith(fontSize: 13.5, color: subtle),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Switch(
                  value: value,
                  onChanged: saving ? null : onChanged,
                  activeThumbColor: white,
                  activeTrackColor: const Color(0xff16a34a),
                  inactiveThumbColor: subtle,
                  inactiveTrackColor: tile,
                ),
              ],
            ),
          ),
          if (failed) ...[
            const SizedBox(height: 8),
            Semantics(
              liveRegion: true,
              child: Text(
                kSeedToggleSaveFailed,
                style: body.copyWith(fontSize: 13.5, color: red),
              ),
            ),
          ],
        ],
      ),
    ),
  );
}
