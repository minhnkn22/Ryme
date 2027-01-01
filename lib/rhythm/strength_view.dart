// Muscular load on the strength summary, and the Strain breakdown's
// composition panel. Every sentence comes from muscular_copy.dart; every number
// from muscular_load.dart. Nothing here is saved.
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../ui2/activity/catalogue.dart' show exerciseByKey;
import '../ui2/activity/summary.dart' show StrengthLog;
import 'day.dart' show blue;
import 'face.dart';
import 'muscular_copy.dart';
import 'muscular_load.dart';

const _track = Color(0xff353e43);

/// The part of blended strain that lifting added, beside cardio's [blue].
const _added = Color(0xff9ad8ff);

const _tabular = [FontFeature.tabularFigures()];
final _small = body.copyWith(fontSize: 13, color: subtle);

typedef MuscularLoadReader =
    Future<MuscularLoad> Function(String sessionId, {StrengthLog? currentLog});

/// Muscular load of one strength session, from the log on screen. That log is
/// scored as it stands, so a draft ([sessionId] null) and an edit not yet
/// written both count.
class StrengthMuscularCard extends StatefulWidget {
  const StrengthMuscularCard({
    super.key,
    required this.log,
    this.sessionId,
    this.load,
    this.read = readSessionMuscularLoad,
  });

  final StrengthLog log;
  final String? sessionId;

  /// Already scored by the caller. Null reads it here.
  final MuscularLoad? load;
  final MuscularLoadReader read;

  @override
  State<StrengthMuscularCard> createState() => _StrengthMuscularCardState();
}

class _StrengthMuscularCardState extends State<StrengthMuscularCard>
    with AutomaticKeepAliveClientMixin {
  MuscularLoad? _load;
  bool _failed = false;
  int _request = 0;

  // Scrolling the summary must not score the session again.
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void didUpdateWidget(StrengthMuscularCard old) {
    super.didUpdateWidget(old);
    if (!identical(old.log, widget.log) ||
        old.sessionId != widget.sessionId ||
        old.load != widget.load) {
      _refresh();
    }
  }

  /// Callers rebuild: the framework around init/update, setState on retry.
  Future<void> _refresh() async {
    final request = ++_request;
    _failed = false;
    // The old figure describes other sets, so it goes at once.
    _load =
        widget.load ??
        (widget.log.isEmpty
            ? muscularLoadOf(const [], oneRm: const {}, category: (_) => null)
            : null);
    if (_load != null) return;
    MuscularLoad? load;
    try {
      load = await widget.read(widget.sessionId ?? '', currentLog: widget.log);
    } catch (_) {
      // Shown as the error state below.
    }
    if (!mounted || request != _request) return;
    setState(() {
      _load = load;
      _failed = load == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final load = _load;
    return Panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(
            icon: LucideIcons.dumbbell,
            onInfo: () => _explain(
              context,
              kMuscularLoadTitle,
              kMuscularSummaryMethodNote,
              tag: kMuscularEstimateTag,
            ),
            infoLabel: kMuscularLoadTitle,
            child: _failed
                ? Text(
                    kMuscularLoadFailedTitle,
                    style: title.copyWith(fontSize: 17),
                  )
                : load == null
                ? Text(kMuscularLoadTitle, style: title.copyWith(fontSize: 17))
                : _Emphasis(
                    muscularLoadHeadline(load.points),
                    _points(load.points),
                    size: 30,
                    style: title.copyWith(fontSize: 17),
                  ),
          ),
          if (_failed) ...[
            // Says the sets are saved, which a draft's are not.
            if (widget.sessionId != null)
              Text(kMuscularLoadFailedBody, style: _small),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: blue,
                  padding: EdgeInsets.zero,
                ),
                onPressed: () => setState(() {
                  _refresh();
                }),
                child: const Text(kMuscularRetryAction),
              ),
            ),
          ] else ...[
            if (load == null)
              const _Blank(width: 150)
            else if (load.totalSets > 0)
              Wrap(
                spacing: 14,
                runSpacing: 4,
                children: [
                  Text(
                    muscularSetsScoredText(load.scoredSets, load.totalSets),
                    style: _small,
                  ),
                  if (load.strainAlone != null)
                    Text(
                      muscularStrainAloneText(load.strainAlone!),
                      style: _small.copyWith(
                        color: blue,
                        fontWeight: FontWeight.w700,
                        fontFeatures: _tabular,
                      ),
                    ),
                ],
              ),
            if (load == null || load.points != null) ..._exercises(load),
            if (load != null && _note(load) != null) ...[
              const SizedBox(height: 14),
              _Inset(_note(load)!),
            ],
          ],
        ],
      ),
      padding: const EdgeInsets.fromLTRB(17, 8, 17, 17),
    );
  }

  String? _note(MuscularLoad load) => load.totalSets == 0
      ? kMuscularNoSetsNote
      : load.points == null
      ? kMuscularTooFewScoredNote
      : load.scoredSets < load.totalSets
      ? kMuscularPartialCoverageNote
      : null;

  /// Every logged exercise, largest share first. One whose sets could not be
  /// scored keeps its row with a dash.
  List<Widget> _exercises(MuscularLoad? load) {
    final language = Localizations.localeOf(context).languageCode;
    final by = load?.byExercise ?? const <String, double>{};
    final keys = widget.log.exercises
      ..sort((a, b) => (by[b] ?? 0).compareTo(by[a] ?? 0));
    final total = load?.points ?? 0;
    return [
      const SizedBox(height: 14),
      const Divider(height: 1, color: Colors.white12),
      const SizedBox(height: 14),
      Semantics(
        header: true,
        child: Text(kMuscularByExerciseHeading.toUpperCase(), style: micro),
      ),
      for (final key in keys)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 10,
                  children: [
                    Text(
                      exerciseByKey(key)?.labelFor(language) ?? key,
                      style: body.copyWith(fontSize: 14),
                    ),
                    if (load == null)
                      const _Blank(width: 44)
                    else
                      Text(
                        by[key] == null
                            ? kMuscularAbsent
                            : muscularExercisePointsText(by[key]!),
                        style: title.copyWith(
                          fontSize: 14,
                          fontFeatures: _tabular,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 7),
                _Bar([
                  if (total > 0 && by[key] != null) (by[key]! / total, blue),
                ]),
              ],
            ),
          ),
        ),
    ];
  }
}

/// How a day's Strain splits into cardio strain and muscular load.
///
/// [cardioStrain] is the unmodified OpenStrap value, never a WHOOP export: its
/// row names OpenStrap. On an exported day pass null and [blends] false, which
/// drops the cardio row. [blends] is false whenever an export, another Strain
/// model or a personal shift owns the dial; the panel then shows stat rows only.
class StrainCompositionPanel extends StatelessWidget {
  const StrainCompositionPanel({
    super.key,
    required this.cardioStrain,
    required this.muscularPoints,
    this.blends = true,
    this.partialCoverage = false,
  });

  final num? cardioStrain;
  final double? muscularPoints;
  final bool blends;

  /// Some of the day's sets or sessions could not be scored.
  final bool partialCoverage;

  @override
  Widget build(BuildContext context) {
    final blended = blends ? blendedStrain(cardioStrain, muscularPoints) : null;
    final lifted = muscularPoints != null && muscularPoints! > 0;
    // Zero cardio leaves exactly what lifting would score by itself.
    final alone = lifted ? blendedStrain(0, muscularPoints) : null;
    return Panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(
            onInfo: blends
                ? () => _explain(
                    context,
                    kStrainCompositionTitle,
                    kStrainBlendExplanation,
                    tag: kMuscularEstimateTag,
                  )
                : null,
            infoLabel: kStrainCompositionTitle,
            child: Text(kStrainCompositionTitle.toUpperCase(), style: micro),
          ),
          if (blends) ...[
            MergeSemantics(
              child: Wrap(
                spacing: 12,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(kStrainBlendedLabel, style: _small),
                      Text(
                        blendedStrainValueText(blended),
                        style: title.copyWith(
                          fontSize: 42,
                          height: 1.12,
                          letterSpacing: -1,
                          fontWeight: FontWeight.w800,
                          fontFeatures: _tabular,
                        ),
                      ),
                    ],
                  ),
                  if (blended != null && lifted)
                    const _Tag(kStrainIncludesMuscularNote),
                ],
              ),
            ),
            if (blended != null) ...[
              const SizedBox(height: 12),
              // Cardio drawn over the blend, so what shows past it is the gain.
              _Bar([
                (blended / 21, _added),
                (cardioStrain! / 21, blue),
              ], height: 10),
            ],
            const SizedBox(height: 14),
            const Divider(height: 1, color: Colors.white12),
          ],
          if (blends || cardioStrain != null) ...[
            _StatRow(
              icon: LucideIcons.heartPulse,
              dot: blended == null ? null : blue,
              label: kCardioStrainLabel,
              line: cardioStrainStatLine(cardioStrain),
              value: _Emphasis(
                cardioStrainValueText(cardioStrain),
                blendedStrainValueText(cardioStrain),
                size: 20,
                style: _small,
              ),
            ),
            const Divider(height: 1, color: Colors.white12),
          ],
          _StatRow(
            icon: LucideIcons.dumbbell,
            dot: blended == null ? null : _added,
            label: kMuscularComponentLabel,
            line: muscularLoadStatLine(muscularPoints),
            tag: kMuscularEstimateTag,
            detail: alone == null ? null : muscularStrainAloneText(alone),
            value: _Emphasis(
              muscularLoadDeltaText(muscularPoints),
              muscularLoadDeltaText(muscularPoints),
              size: 20,
              style: _small,
            ),
          ),
          _Inset(
            [
              if (partialCoverage) kMuscularDayPartialCoverageNote,
              blends ? kStrainTargetCardioOnlyNote : kMuscularStatOnlyNote,
            ].join('\n\n'),
          ),
        ],
      ),
      padding: EdgeInsets.fromLTRB(17, blends ? 4 : 17, 17, 17),
    );
  }
}

String _points(double? v) =>
    v == null || !v.isFinite ? kMuscularAbsent : '${v.round()}';

Future<void> _explain(
  BuildContext context,
  String heading,
  String text, {
  required String tag,
}) => showModalBottomSheet<void>(
  context: context,
  backgroundColor: tile,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(heading, style: title),
                ),
              ),
              const CloseButton(color: subtle),
            ],
          ),
          _Tag(tag),
          const SizedBox(height: 14),
          Text(text, style: body),
        ],
      ),
    ),
  ),
);

class _Header extends StatelessWidget {
  const _Header({
    required this.child,
    required this.onInfo,
    required this.infoLabel,
    this.icon,
  });
  final Widget child;
  final IconData? icon;
  final VoidCallback? onInfo;
  final String infoLabel;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      if (icon != null) ...[
        Icon(icon, size: 19, color: subtle),
        const SizedBox(width: 11),
      ],
      Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Semantics(header: true, child: child),
        ),
      ),
      if (onInfo != null)
        // Out to the panel's edge, so the glyph lines up with the values.
        Transform.translate(
          offset: const Offset(14, 0),
          child: IconButton(
            tooltip: infoLabel,
            onPressed: onInfo,
            icon: const Icon(LucideIcons.info, size: 18, color: subtle),
          ),
        ),
    ],
  );
}

/// A locked sentence with its figure set larger.
class _Emphasis extends StatelessWidget {
  const _Emphasis(
    this.text,
    this.figure, {
    required this.size,
    required this.style,
  });
  final String text, figure;
  final double size;
  final TextStyle style;
  @override
  Widget build(BuildContext context) {
    final at = text.indexOf(figure);
    return Text.rich(
      TextSpan(
        style: style,
        children: [
          TextSpan(text: text.substring(0, at)),
          TextSpan(
            text: figure,
            style: TextStyle(
              fontSize: size,
              height: 1.15,
              color: white,
              fontWeight: FontWeight.w800,
              fontFeatures: _tabular,
            ),
          ),
          TextSpan(text: text.substring(at + figure.length), style: _small),
        ],
      ),
    );
  }
}

/// Label left, figure right. The figure drops below the label when large text
/// leaves no room for both.
class _StatRow extends StatelessWidget {
  const _StatRow({
    required this.icon,
    required this.label,
    required this.line,
    required this.value,
    this.dot,
    this.tag,
    this.detail,
  });
  final IconData icon;
  final String label, line;
  final Widget value;
  final Color? dot;
  final String? tag, detail;
  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: [line, ?tag, ?detail].join(', '),
    excludeSemantics: true,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 6,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 19, color: subtle),
              const SizedBox(width: 11),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          label.toUpperCase(),
                          style: micro.copyWith(letterSpacing: .7),
                        ),
                        if (dot != null)
                          Icon(Icons.circle, size: 8, color: dot),
                        if (tag != null) _Tag(tag!),
                      ],
                    ),
                    if (detail != null) ...[
                      const SizedBox(height: 3),
                      Text(detail!, style: _small.copyWith(fontSize: 12)),
                    ],
                  ],
                ),
              ),
            ],
          ),
          value,
        ],
      ),
    ),
  );
}

class _Tag extends StatelessWidget {
  const _Tag(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: sheet,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: Colors.white12),
    ),
    child: Text(
      text,
      style: micro.copyWith(letterSpacing: .2, color: const Color(0xffe0e5e9)),
    ),
  );
}

class _Inset extends StatelessWidget {
  const _Inset(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Panel(
    Text(text, style: _small.copyWith(fontSize: 12)),
    padding: const EdgeInsets.all(11),
    color: sheet,
  );
}

/// Fractions of one track, painted in order from the same start. Decorative:
/// the figures beside it carry the values.
class _Bar extends StatelessWidget {
  const _Bar(this.parts, {this.height = 6});
  final List<(double, Color)> parts;
  final double height;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(height / 2),
    child: SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: _track),
          for (final (fraction, color) in parts)
            FractionallySizedBox(
              alignment: AlignmentDirectional.centerStart,
              widthFactor: fraction.clamp(0.0, 1.0),
              child: ColoredBox(color: color),
            ),
        ],
      ),
    ),
  );
}

/// Holds one line for a figure still being read.
class _Blank extends StatelessWidget {
  const _Blank({required this.width});
  final double width;
  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    widthFactor: 1,
    child: Container(
      width: width,
      height: MediaQuery.textScalerOf(context).scale(13) * 1.34,
      decoration: BoxDecoration(
        color: _track,
        borderRadius: BorderRadius.circular(5),
      ),
    ),
  );
}
