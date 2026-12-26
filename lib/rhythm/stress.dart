import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'day.dart';
import 'face.dart';

const _cool = Color(0xff71b7ee), _hot = Color(0xffffab34);
Color _hue(double x) => x < 1
    ? _cool
    : x < 2
    ? mint
    : _hot;

/// Shared by the mobile screen and the separate sample app.
class StressView extends StatefulWidget {
  final String date;
  final List<StressPoint> points;
  final StressPoint? live;
  final String? status;
  final num? overnight;
  final VoidCallback breathe;
  final VoidCallback? previous, next, reload;
  const StressView({
    super.key,
    required this.date,
    required this.points,
    this.live,
    this.status,
    this.overnight,
    required this.breathe,
    this.previous,
    this.next,
    this.reload,
  });
  @override
  State<StressView> createState() => _StressViewState();
}

class _StressViewState extends State<StressView> {
  int? selected;
  bool zoom = false;
  @override
  void didUpdateWidget(StressView old) {
    super.didUpdateWidget(old);
    if (old.date != widget.date) {
      selected = null;
      zoom = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final live = widget.live;
    final all = widget.points;
    final last = live ?? all.lastOrNull;
    final end = last?.at ?? 0;
    final start = math.max(
      all.firstOrNull?.at ?? end,
      end - (zoom ? 3 : 24) * 3600,
    );
    final points = all.where((p) => p.at >= start && p.at <= end).toList();
    if (live != null) points.add(live);
    final focus = selected == null || points.isEmpty
        ? last
        : points[selected!.clamp(0, points.length - 1)];
    final value = focus?.score;
    final span = math.max(end - start, 1);
    final counts = List.filled(3, 0);
    for (final p in all) {
      counts[p.score.floor().clamp(0, 2)]++;
    }
    void inspect(double dx, double width) {
      if (points.isEmpty) return;
      final epoch = start + span * (dx / width).clamp(0, 1);
      int index = 0;
      for (int i = 1; i < points.length; i++) {
        if ((points[i].at - epoch).abs() < (points[index].at - epoch).abs()) {
          index = i;
        }
      }
      setState(() => selected = index);
    }

    return Scaffold(
      backgroundColor: sheet,
      body: Container(
        decoration: sky,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
            children: [
              Row(
                children: [
                  const BackButton(color: white),
                  const Expanded(
                    child: Center(child: Text('STRESS MONITOR', style: micro)),
                  ),
                  IconButton(
                    tooltip: 'How stress is estimated',
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (c) => AlertDialog(
                        title: const Text('Physiological stress'),
                        content: const Text(
                          'Rhythm estimates autonomic strain from the distribution of beat intervals over five minutes. The Baevsky stress index is log-scaled to 0–3. Motion, exercise and poor sensor contact can affect it. Gaps are left blank. This is a local estimate and cannot identify your mood or reproduce WHOOP’s proprietary score.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(c),
                            child: const Text('Done'),
                          ),
                        ],
                      ),
                    ),
                    icon: const Icon(LucideIcons.info, color: subtle, size: 19),
                  ),
                ],
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    onPressed: widget.previous,
                    tooltip: 'Previous day',
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text(widget.date.toUpperCase(), style: micro),
                  IconButton(
                    onPressed: widget.next,
                    tooltip: 'Next day',
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Center(
                child: SizedBox(
                  width: 246,
                  height: 184,
                  child: CustomPaint(
                    painter: _Gauge(value),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Text(
                          value?.toStringAsFixed(1) ?? '—',
                          style: title.copyWith(fontSize: 56, height: 1.12),
                        ),
                        Text(
                          value == null
                              ? 'NO READING'
                              : stressBand(value).toUpperCase(),
                          style: micro.copyWith(
                            fontSize: 14,
                            color: value == null ? subtle : _hue(value),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          focus == null
                              ? 'Waiting for beat intervals'
                              : '${selected != null
                                    ? 'Selected'
                                    : live != null
                                    ? 'Live estimate'
                                    : 'Last recorded'}  ${clockAt(focus.at)}',
                          style: body.copyWith(fontSize: 12, color: subtle),
                        ),
                        const SizedBox(height: 9),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 11),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('0.0', style: micro),
                              Text('3.0', style: micro),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (widget.status != null)
                Padding(
                  padding: const EdgeInsets.only(top: 5, bottom: 8),
                  child: Text(
                    widget.status!,
                    textAlign: TextAlign.center,
                    style: body.copyWith(fontSize: 12, color: subtle),
                  ),
                ),
              if (points.isNotEmpty) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        selected != null
                            ? 'INSPECTING  •  ${clockAt(focus!.at)}'
                            : zoom
                            ? 'LAST 3 HOURS'
                            : 'RECORDED STRESS',
                        style: micro,
                      ),
                    ),
                    if (selected != null)
                      TextButton(
                        onPressed: () => setState(() => selected = null),
                        child: const Text('Latest'),
                      ),
                    IconButton(
                      tooltip: zoom ? 'Full day' : 'Last 3 hours',
                      onPressed: () => setState(() {
                        zoom = !zoom;
                        selected = null;
                      }),
                      icon: Icon(
                        zoom ? LucideIcons.zoomOut : LucideIcons.zoomIn,
                        color: white,
                        size: 19,
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    SizedBox(
                      height: 166,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          for (int i = 3; i >= 0; i--)
                            Text(
                              '$i.0',
                              style: micro.copyWith(
                                color: subtle,
                                fontSize: 10,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (c, b) => GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapDown: (d) =>
                              inspect(d.localPosition.dx, b.maxWidth),
                          onHorizontalDragUpdate: (d) =>
                              inspect(d.localPosition.dx, b.maxWidth),
                          child: CustomPaint(
                            size: Size(b.maxWidth, 154),
                            painter: _Trace(points, start, span, focus!),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 25, top: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (int i = 0; i <= (span < 600 ? 0 : 3); i++)
                        Text(
                          clockAt(start + span * i ~/ 3),
                          style: micro.copyWith(color: subtle, fontSize: 10),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
              ],
              if (all.isNotEmpty)
                Panel(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('TOTAL DAY', style: micro),
                      const SizedBox(height: 13),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: Row(
                          children: [
                            for (final (i, n) in counts.indexed)
                              if (n > 0)
                                Expanded(
                                  flex: n,
                                  child: Container(
                                    height: 11,
                                    color: _hue(i.toDouble()),
                                  ),
                                ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            for (final (i, n) in counts.indexed)
                              Text(
                                '${stressBand(i.toDouble())} ${(n * 100 / all.length).round()}%',
                                style: body.copyWith(
                                  fontSize: 12,
                                  color: _hue(i.toDouble()),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 9),
                      Text(
                        '${all.length} recorded windows • gaps excluded',
                        style: body.copyWith(color: subtle, fontSize: 12),
                      ),
                    ],
                  ),
                )
              else if (widget.reload != null)
                OutlinedButton(
                  onPressed: widget.reload,
                  child: const Text('Check stored readings again'),
                ),
              const SizedBox(height: 14),
              Panel(
                Row(
                  children: [
                    const Icon(LucideIcons.wind, color: mint),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Guided breathing', style: title),
                          Text(
                            'Start a paced session',
                            style: body.copyWith(color: subtle, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                    const Icon(LucideIcons.chevronRight, color: white),
                  ],
                ),
                tap: widget.breathe,
              ),
              const SizedBox(height: 14),
              Text(
                'Rhythm estimate from beat timing. ${widget.overnight == null ? '' : 'Overnight index  ${figure(widget.overnight)}/100.'}',
                textAlign: TextAlign.center,
                style: body.copyWith(fontSize: 12, color: subtle),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Gauge extends CustomPainter {
  final double? value;
  const _Gauge(this.value);
  @override
  void paint(Canvas canvas, Size size) {
    const start = math.pi * .89, sweep = math.pi * 1.22;
    final c = Offset(size.width / 2, 118);
    final rect = Rect.fromCircle(center: c, radius: 113);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 12
      ..color = Colors.white.withValues(alpha: .07);
    canvas.drawArc(rect, start, sweep, false, p);
    p
      ..color = white
      ..strokeWidth = 6
      ..shader = const SweepGradient(
        startAngle: 0,
        endAngle: sweep,
        colors: [_cool, mint, _hot],
        transform: GradientRotation(start),
      ).createShader(rect);
    canvas.drawArc(rect, start, sweep, false, p);
    if (value != null) {
      final a = start + sweep * value! / 3;
      final unit = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(
        c + unit * 92,
        c + unit * 118,
        Paint()
          ..shader = LinearGradient(
            colors: [Colors.white, Colors.white.withValues(alpha: .1)],
          ).createShader(rect)
          ..strokeWidth = 5
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawCircle(c + unit * 113, 4, Paint()..color = white);
    }
  }

  @override
  bool shouldRepaint(_Gauge old) => old.value != value;
}

class _Trace extends CustomPainter {
  final List<StressPoint> points;
  final int start, span;
  final StressPoint selected;
  const _Trace(this.points, this.start, this.span, this.selected);
  @override
  void paint(Canvas c, Size s) {
    Offset pos(StressPoint p) => Offset(
      (p.at - start) / span * (s.width - 8) + 4,
      (1 - p.score / 3) * s.height,
    );
    final brush = Paint()..color = Colors.white12;
    for (int i = 0; i < 4; i++) {
      final y = i * s.height / 3;
      c.drawLine(Offset(0, y), Offset(s.width, y), brush);
    }
    for (final (i, p) in points.indexed) {
      brush
        ..strokeWidth = 2
        ..color = _hue(p.score)
        ..strokeCap = StrokeCap.round;
      if (i > 0 && p.at - points[i - 1].at <= 390) {
        c.drawLine(pos(points[i - 1]), pos(p), brush);
      } else {
        c.drawCircle(pos(p), 1.6, brush);
      }
    }
    final at = pos(selected);
    c.drawLine(
      Offset(at.dx, 0),
      Offset(at.dx, s.height),
      Paint()..color = Colors.white38,
    );
    c.drawCircle(at, 7, Paint()..color = sheet);
    c.drawCircle(at, 4.5, Paint()..color = _hue(selected.score));
  }

  @override
  bool shouldRepaint(_Trace old) => true;
}
