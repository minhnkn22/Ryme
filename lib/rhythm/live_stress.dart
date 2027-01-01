import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../compute/stress_windows.dart';
import '../data/day_label.dart';
import '../state/app_state.dart';
import '../ui2/screens/calm_breathing.dart';
import 'day.dart';
import 'stress.dart';
import 'stress_cache.dart';
import 'stress_copy.dart';
import 'stress_day.dart';

/// Bounded in-memory window for the primary band's already decoded RR feed.
class BeatWindow {
  String? device;
  int? receivedAt;
  final times = <double>[], beats = <double>[];
  void clear() {
    times.clear();
    beats.clear();
    receivedAt = null;
    device = null;
  }

  void add(String source, int stamp, List<int> rr, int now) {
    if (source != device || (receivedAt != null && now - receivedAt! > 10000)) {
      clear();
    }
    if ((now ~/ 1000 - stamp).abs() > 10 || rr.isEmpty) return;
    if (times.isNotEmpty && stamp * 1000 <= times.last) return;
    for (final v in rr) {
      if (v < 300 || v > 2000) continue;
      device = source;
      receivedAt = now;
      times.add(stamp * 1000.0);
      beats.add(v.toDouble());
    }
    final keep = times.indexWhere((t) => t >= (stamp - 300) * 1000);
    if (keep > 0) {
      times.removeRange(0, keep);
      beats.removeRange(0, keep);
    }
  }

  StressPoint? read(String? source, int now) {
    if (source == null ||
        device != source ||
        receivedAt == null ||
        now - receivedAt! > 10000 ||
        now < receivedAt!) {
      clear();
      return null;
    }
    final score = stressBlock(beats, times);
    return score == null ? null : (at: times.last ~/ 1000, score: score);
  }
}

/// Owns the Stress Monitor route: the cached day (`readStressDay`, refreshed
/// on open and on resume, re-read whenever `stressCacheRevision` moves) and
/// the RAM-only live window, which runs only while today's monitor is the
/// visible top route.
class StressMonitor extends StatefulWidget {
  final String day;
  final List<String> days;
  final num? overnight;
  const StressMonitor(this.day, this.days, this.overnight, {super.key});
  @override
  State<StressMonitor> createState() => _StressMonitorState();
}

class _StressMonitorState extends State<StressMonitor>
    with WidgetsBindingObserver {
  late final AppState app;
  late String date;
  final window = BeatWindow();
  StreamSubscription<Object?>? subscription;
  Timer? timer;
  StressDay? cached;
  StressPoint? live;
  int generation = 0;
  bool busy = false, failed = false, visible = true;
  String? get source {
    final id = app.paired?.remoteId;
    return app.isConnected &&
            id != null &&
            app.device.address?.toLowerCase() == id.toLowerCase()
        ? id
        : null;
  }

  @override
  void initState() {
    super.initState();
    app = context.read<AppState>();
    date = widget.day;
    WidgetsBinding.instance.addObserver(this);
    stressCacheRevision.addListener(_onCacheChanged);
    _load(refresh: true);
  }

  // A committed cache change (after a drain or our own refresh) is a cheap
  // row read; the generation token keeps only the newest result.
  void _onCacheChanged() {
    if (mounted) _load(refresh: false);
  }

  bool onTop = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (onTop == current) return;
    onTop = current;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _watch();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasVisible = visible;
    visible = state == AppLifecycleState.resumed;
    _watch();
    if (visible && !wasVisible) _load(refresh: true);
  }

  void _watch() {
    final active = visible && date == todayLabel() && onTop;
    if (!active) {
      final hadLive = live != null;
      _stop();
      if (mounted && hadLive) setState(() {});
      return;
    }
    if (subscription != null) return;
    app.retainLiveHrView();
    subscription = app.stressBeats.listen((sample) {
      final id = source;
      if (id != null) {
        window.add(
          id,
          sample.ts,
          sample.rrMs,
          DateTime.now().millisecondsSinceEpoch,
        );
      }
    });
    timer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted) return;
      _watch();
      if (subscription != null) {
        setState(
          () =>
              live = window.read(source, DateTime.now().millisecondsSinceEpoch),
        );
      }
    });
  }

  void _stop() {
    timer?.cancel();
    timer = null;
    if (subscription != null) {
      unawaited(subscription!.cancel());
      subscription = null;
      app.releaseLiveHrView();
    }
    window.clear();
    live = null;
  }

  /// Reads [date]'s cached stress day. A failed incremental refresh falls
  /// back to the saved row so an I/O error never hides good cached data.
  /// `busy` is cleared by whichever load is newest, on every path.
  Future<void> _load({bool refresh = true}) async {
    final token = ++generation;
    final target = date;
    setState(() => busy = true);
    StressDay? result;
    var ok = true;
    try {
      result = await readStressDay(target, refresh: refresh);
    } catch (_) {
      ok = false;
      if (refresh) {
        try {
          result = await readStressDay(target);
          ok = true;
        } catch (_) {}
      }
    }
    if (!mounted || token != generation) return;
    setState(() {
      busy = false;
      failed = !ok;
      if (ok) cached = result;
    });
  }

  void _move(String target) {
    _stop();
    setState(() {
      date = target;
      cached = null;
      failed = false;
    });
    _load(refresh: true);
    _watch();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    stressCacheRevision.removeListener(_onCacheChanged);
    generation++;
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final today = date == todayLabel();
    final index = widget.days.indexOf(date);
    final day = cached?.day == date ? cached : null;
    final points = day?.points ?? const <StressPoint>[];
    return StressView(
      date: today
          ? stressTodayLabel
          : DateFormat.MMMd().format(DateTime.parse(date)),
      previous: index > 0 ? () => _move(widget.days[index - 1]) : null,
      next: index >= 0 && index + 1 < widget.days.length
          ? () => _move(widget.days[index + 1])
          : null,
      points: points,
      day: day,
      live: today ? live : null,
      // Footer text only: the 0–100 overnight index never feeds the 0–3 curve.
      overnight: date == widget.day ? widget.overnight : null,
      failed: failed,
      reload: busy ? null : () => _load(refresh: true),
      status: busy && day == null
          ? stressLoadingStatus
          : failed
          ? stressLoadErrorStatus
          : today && source != null && live == null
          ? stressLiveWarmupStatus
          : points.isEmpty && live == null
          ? stressEmptyDayStatus
          : null,
      breathe: () async {
        _stop();
        await Navigator.push<void>(
          context,
          MaterialPageRoute(builder: (_) => const CalmBreathing()),
        );
        if (mounted) _watch();
      },
    );
  }
}
