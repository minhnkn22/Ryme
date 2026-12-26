// Local validation only. Never import the comparison file or write its scores
// to the engine, even when the file contains days the phone has never seen.
import 'dart:isolate';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../data/day_label.dart';
import '../data/db.dart';
import '../import/whoop_import.dart';
import '../ui2/sleep_ring_model.dart';
import 'day.dart' show ice;
import 'face.dart';

import 'calibration.dart';
import 'score_lab.dart';
import 'model_reader.dart';
import 'model_settings.dart';
import 'band_model.dart';
import 'lab_view.dart';
export 'calibration.dart' show MatchDay;

enum Measure {
  recovery('Recovery', 'readiness', 'recovery', 'pts'),
  strain('Strain', 'strain', 'strain', 'pts', 1),
  sleep('Sleep dial', 'tst_min', 'performancePct', 'pts'),
  duration('Time asleep', 'tst_min', 'asleepMin', 'min'),
  efficiency('Sleep efficiency', 'efficiency', 'effPct', 'pts'),
  resting('Resting heart rate', 'rhr', 'rhr', 'bpm'),
  hrv('Heart rate variability', 'rmssd', 'rmssd', 'ms'),
  respiration('Respiratory rate', 'resp_rate', 'resp', '/min', 1);

  const Measure(
    this.label,
    this.key,
    this.column,
    this.unit, [
    this.digits = 0,
  ]);
  final String label, key, column, unit;
  final int digits;
}

class Difference {
  final Measure measure;
  final List<MatchDay> pairs;
  const Difference(this.measure, this.pairs);
  int get matches => pairs.where((p) => p.local == p.reference).length;
  double? get meanDistance => pairs.isEmpty
      ? null
      : pairs.fold<double>(0, (sum, p) => sum + (p.local - p.reference).abs()) /
            pairs.length;
}

class ScoreReport {
  final int referenceDays;
  final List<Difference> metrics;
  final LabReport? lab;
  const ScoreReport(this.referenceDays, this.metrics, {this.lab});
  Map<Measure, Calibration> get proposals {
    final out = <Measure, Calibration>{};
    for (final m in metrics) {
      if (!const {
        Measure.sleep,
        Measure.recovery,
        Measure.strain,
      }.contains(m.measure)) {
        continue;
      }
      final fit = Calibration.fit(m.pairs, strain: m.measure == Measure.strain);
      if (fit != null) out[m.measure] = fit;
    }
    return out;
  }

  int get pairedDays => {
    for (final m in metrics)
      for (final p in m.pairs) p.day,
  }.length;

  static Future<ScoreReport> read(
    List<String> paths, {
    String? today,
    bool Function()? cancelled,
  }) async {
    final activities = <ActivityLabel>[];
    final export = await WhoopImporter.readReferenceDays(
      paths,
      activities: activities,
    );
    final cutoff = today ?? todayLabel();
    final days = export.keys.where((day) => day.compareTo(cutoff) < 0).toList()
      ..sort((a, b) => b.compareTo(a));
    if (days.isEmpty) return const ScoreReport(0, []);
    final local = await LocalDb.withReadExecutor((db) async {
      // Require positive provenance in addition to the imported-day mask.
      // A missing source stamp must never count as independent evidence.
      final measured = {
        for (final row in await LocalDb.metricSeriesVersions(executor: db))
          if (row['source'] == 'band' &&
              !(row['coverage_devices']?.toString().contains(',') ?? false))
            row['date'],
      };
      final data = <String, Map<String, num>>{};
      for (final key in {
        for (final m in Measure.values) m.key,
        'sleep_need_min',
      }) {
        final rows = await LocalDb.metricSeries(
          key,
          from: days.last,
          measuredOnly: true,
          executor: db,
        );
        for (final row in rows) {
          final date = row['date'] as String;
          if (!measured.contains(date) || !export.containsKey(date)) continue;
          final value = row['value'];
          if (value is num && value.isFinite) (data[date] ??= {})[key] = value;
        }
      }
      return data;
    });
    final metrics = <Difference>[];
    for (final m in Measure.values) {
      final pairs = <MatchDay>[];
      for (final day in days) {
        if (export[day]?['ambiguous'] == true) continue;
        final reference = export[day]?[m.column];
        final value = local[day]?[m.key];
        if (reference is! num || !reference.isFinite || value == null) continue;
        num dial = value;
        if (m == Measure.sleep) {
          final need = local[day]?['sleep_need_min'];
          if (need == null || need.round() <= 0 || value < 0) continue;
          // Use the actual local dial, never the reference file's sleep need.
          dial = sleepRingModel(durationMin: value, needMin: need).pct;
        }
        double displayed(num n) => double.parse(n.toStringAsFixed(m.digits));
        pairs.add((
          day: day,
          local: displayed(dial),
          reference: displayed(reference),
        ));
      }
      metrics.add(Difference(m, pairs));
    }
    BandHistory history;
    bool unavailable = false;
    try {
      history = await readBandHistory(
        days[days.length > 180 ? 179 : days.length - 1],
        days.first,
        cancelled: cancelled,
      );
    } catch (_) {
      history = BandHistory({});
      unavailable = true;
    }
    if (cancelled?.call() == true) return const ScoreReport(0, []);
    final lab = await _evaluate(
      export,
      history,
      activities,
      cutoff,
      unavailable,
    );
    return ScoreReport(days.length, metrics, lab: lab);
  }
}

Future<LabReport> _evaluate(
  Map<String, Map<String, dynamic>> refs,
  BandHistory history,
  List<ActivityLabel> activities,
  String cutoff,
  bool unavailable,
) => Isolate.run(
  () => LabReport.evaluate(
    refs,
    history,
    activities,
    cutoff,
    unavailable: unavailable,
  ),
);

class CompareScreen extends StatefulWidget {
  const CompareScreen({super.key});
  @override
  State<CompareScreen> createState() => _CompareScreenState();
}

class _CompareScreenState extends State<CompareScreen> {
  bool busy = false;
  ScoreReport? report;
  ModelSettings settings = ModelSettings.load();

  Future<void> _reviewSummary(String summary) async {
    final copy = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: const Text('Review summary'),
        content: Text(
          'This includes error statistics for all eligible pairs, even when the latest 30 filter is on. Dates, readings and scores are omitted. Your clipboard may sync across devices.\n\n$summary',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Copy summary'),
          ),
        ],
      ),
    );
    if (!mounted || copy != true) return;
    var copied = false;
    try {
      await Clipboard.setData(ClipboardData(text: summary));
      copied = true;
    } on Exception {
      copied = false;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          copied ? 'Summary copied.' : 'Couldn’t copy the summary.',
        ),
      ),
    );
  }

  Future<void> _change(ModelSettings value) async {
    if (busy) return;
    setState(() => busy = true);
    final ok = await value.save();
    if (!mounted) return;
    setState(() {
      busy = false;
      if (ok) settings = value;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          !ok
              ? 'Couldn’t save scoring settings.'
              : value.enabled
              ? 'Open estimates enabled when inputs are complete.'
              : 'Standard dials enabled.',
        ),
      ),
    );
  }

  Widget _modes() => Panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Open scoring models', style: title),
          value: settings.enabled,
          onChanged: busy
              ? null
              : (enabled) => _change(
                  ModelSettings(enabled: enabled, fits: settings.fits),
                ),
        ),
        Text(
          'Optional estimates on Home. Sleep needs four main sleep windows and a prior target. Recovery needs 30 prior HRV readings. Cycle Strain needs 28 resting heart rates, a maximum HR and at least 95% minute coverage through the next sleep onset.',
          style: body.copyWith(fontSize: 13),
        ),
        const SizedBox(height: 10),
        Text(
          'Unavailable dials keep the original value. Today’s Strain, stored history, goals and notifications stay on the original model. Enabling open scoring pauses simple offsets.',
          style: body.copyWith(fontSize: 13, color: subtle),
        ),
        if (settings.fits.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            'Personal models stored for ${settings.fits.keys.join(', ')}.',
            style: body,
          ),
          TextButton(
            onPressed: busy
                ? null
                : () => _change(ModelSettings(enabled: settings.enabled)),
            child: const Text('Clear fitted models'),
          ),
        ],
      ],
    ),
  );
  Widget _fits(LabReport lab) => Panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Personal model check', style: title),
        const SizedBox(height: 8),
        const Text(
          'Each dial needs 90 independent pairs. We fit on the oldest dates, select on the next 15 and test once on the final 30. Only improvements of more than 10% over both original and open scores qualify. P90 must also hold or improve.',
          style: body,
        ),
        for (final key in ['sleep', 'recovery', 'strain']) ...[
          const SizedBox(height: 10),
          Text(
            '${key.toUpperCase()}   •   ${lab.eligible[key] ?? 0} pairs',
            style: micro,
          ),
          if (lab.fits[key] case final fit?)
            Text(
              'Test miss ${fit.before.mae.toStringAsFixed(2)} → ${fit.after.mae.toStringAsFixed(2)} points. Applies after ${fit.fit.through}.',
              style: body,
            )
          else if ((lab.eligible[key] ?? 0) >= 90)
            const Text('No improvement qualified.', style: body),
        ],
        if (lab.fits.isNotEmpty) ...[
          const SizedBox(height: 12),
          const Text(
            'Enables open scoring and replaces existing fitted models. Only coefficients, version and comparison cutoffs are saved.',
            style: body,
          ),
          FilledButton(
            onPressed: busy
                ? null
                : () => _change(
                    ModelSettings(
                      enabled: true,
                      fits: {
                        for (final entry in lab.fits.entries)
                          entry.key: entry.value.fit,
                      },
                    ),
                  ),
            child: const Text('Apply validated models'),
          ),
        ],
      ],
    ),
  );

  String? message;
  Future<void> _enable(Map<Measure, Calibration> fits) async {
    final success = await PersonalDials.save({
      for (final e in fits.entries) e.key.name: e.value,
    });
    if (!mounted) return;
    if (success) {
      setState(() {
        report = null;
      });
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          success
              ? fits.isEmpty
                    ? 'Personal calibration removed.'
                    : 'Personal calibration enabled.'
              : 'Couldn’t save the preference.',
        ),
      ),
    );
  }

  Future<void> _choose() async {
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final pick = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        withReadStream: false,
      );
      if (pick == null || !mounted) return;
      final paths = pick.paths.whereType<String>().toList();
      if (paths.isEmpty || paths.length != pick.files.length) {
        throw const FormatException();
      }
      final result = await ScoreReport.read(paths, cancelled: () => !mounted);
      if (!mounted) return;
      setState(() => report = result);
    } catch (_) {
      if (mounted) {
        setState(() {
          report = null;
          message =
              'Couldn’t read the comparison. Choose the original WHOOP ZIP or the daily CSV files from Files.';
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext c) => Scaffold(
    backgroundColor: sheet,
    body: Container(
      decoration: sky,
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
          children: [
            const Row(
              children: [
                BackButton(color: white),
                Expanded(child: Text('Compare with WHOOP', style: title)),
              ],
            ),
            const SizedBox(height: 16),
            const Text(
              'Choose your WHOOP data export to compare past dates with scores calculated on this phone. This check runs locally and leaves your history unchanged.',
              style: body,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: busy ? null : _choose,
              icon: const Icon(Icons.folder_open),
              label: Text(busy ? 'Comparing…' : 'Choose ZIP or CSV files'),
            ),
            const SizedBox(height: 16),
            _modes(),
            if (PersonalDials.enabled)
              OutlinedButton(
                onPressed: busy ? null : () => _enable({}),
                child: const Text('Remove personal calibration'),
              ),
            if (busy)
              const LinearProgressIndicator()
            else if (message != null)
              Text(message!, style: body)
            else if (report case final r?)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (r.lab case final lab?) ...[
                    LabView(lab),
                    if (lab.summary case final summary?)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.copy_outlined),
                        onPressed: () => _reviewSummary(summary),
                        label: const Text('Review summary'),
                      ),
                    if (lab.overlap > 0) ...[
                      const SizedBox(height: 16),
                      _fits(lab),
                    ],
                    const SizedBox(height: 24),
                    const Text('Original model and inputs', style: title),
                    const SizedBox(height: 12),
                  ],
                  ComparisonResults(r),
                ],
              ),
            if (!busy &&
                !settings.enabled &&
                report != null &&
                report!.pairedDays > 0) ...[
              const SizedBox(height: 24),
              const Text('Simple dial offsets', style: title),
              const SizedBox(height: 10),
              const Text(
                'A correction needs at least 28 paired dates per dial. We test it on later dates that were left out of training. Only corrections that reduce average error by over 10% and help at least two thirds of those dates without increasing the worst miss are offered.',
                style: body,
              ),
              if (report!.proposals.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text(
                    'No correction qualifies for this export.',
                    style: body,
                  ),
                )
              else ...[
                for (final e in report!.proposals.entries)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(e.key.label, style: body),
                    subtitle: Text(
                      'Mean error over ${e.value.validationDays} test dates',
                      style: body.copyWith(fontSize: 12, color: subtle),
                    ),
                    trailing: Text(
                      '${e.value.before.toStringAsFixed(1)} → ${e.value.after.toStringAsFixed(1)}',
                      style: body,
                    ),
                  ),
                const Text(
                  'Apply only to later dates on this phone. Strain adjusts on completed days. The underlying scores and training targets stay unchanged. This replaces any previous calibration.',
                  style: body,
                ),
                FilledButton(
                  onPressed: () => _enable(report!.proposals),
                  child: const Text('Use personal estimates'),
                ),
              ],
            ],
          ],
        ),
      ),
    ),
  );
}

class ComparisonResults extends StatelessWidget {
  const ComparisonResults(this.report, {super.key});
  final ScoreReport report;
  @override
  Widget build(BuildContext context) {
    final n = report.pairedDays;
    if (n == 0) {
      return Panel(
        Text(
          report.referenceDays == 0
              ? 'No past dates found. Choose a WHOOP export with physiological cycles or sleeps.'
              : 'No matching readings. Record a full day with your band in Rhythm and choose an export covering that day. Today, imported results and days with unknown sources are excluded.',
          style: body,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$n of ${report.referenceDays} past dates compared', style: title),
        const SizedBox(height: 10),
        const Text(
          'Each row counts equal readings at display precision and gives the average absolute difference. Tap for individual dates. Today, missing values and imported days are excluded.',
          style: body,
        ),
        const SizedBox(height: 12),
        for (final metric in report.metrics) ...[
          _Result(metric),
          const SizedBox(height: 10),
        ],
        const Text(
          'Dates follow the local morning in each export. Rhythm uses calendar days, so Strain windows may differ. The Sleep dial compares hours versus need with WHOOP Sleep Performance. A matching value cannot establish identical formulas.',
          style: body,
        ),
      ],
    );
  }
}

class _Result extends StatelessWidget {
  final Difference metric;
  const _Result(this.metric);
  @override
  Widget build(BuildContext context) {
    final m = metric.measure;
    final pairs = metric.pairs;
    final distance = metric.meanDistance;
    return Panel(
      ExpansionTile(
        enabled: pairs.isNotEmpty,
        iconColor: ice,
        collapsedIconColor: subtle,
        title: Text(m.label, style: title.copyWith(fontSize: 16)),
        subtitle: Text(
          distance == null
              ? 'No paired readings'
              : '${metric.matches}/${pairs.length} equal  •  ${distance.toStringAsFixed(m.digits + 1)} ${m.unit} apart',
          style: body.copyWith(fontSize: 13, color: subtle),
        ),
        children: [
          if (pairs.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
              child: Column(
                children: [
                  _line('Date', 'Rhythm', 'WHOOP', micro),
                  // Keep long histories scrollable without building every row.
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: ListView.builder(
                      shrinkWrap: true,
                      primary: false,
                      itemCount: pairs.length,
                      itemBuilder: (context, i) {
                        final p = pairs[i];
                        return _line(
                          p.day,
                          p.local.toStringAsFixed(m.digits),
                          p.reference.toStringAsFixed(m.digits),
                          body.copyWith(fontSize: 13),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
      padding: EdgeInsets.zero,
    );
  }

  Widget _line(String date, String local, String reference, TextStyle style) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Expanded(flex: 3, child: Text(date, style: style)),
            Expanded(
              flex: 2,
              child: Text(local, style: style, textAlign: TextAlign.end),
            ),
            Expanded(
              flex: 2,
              child: Text(reference, style: style, textAlign: TextAlign.end),
            ),
          ],
        ),
      );
}
