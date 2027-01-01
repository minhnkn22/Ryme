// Locked user-facing copy for Home, Health landing, navigation, and shared
// WHOOP 5.84.0 parity labels. UI slices consume these constants and formatters
// verbatim; plain English only (always "Recovery", no technical jargon).

class ParityCopy {
  ParityCopy._();

  // ── Navigation & global shell ─────────────────────────────────────────────
  static const navHome = 'Home';
  static const navHealth = 'Health';
  static const navCommunity = 'Community';
  static const navMore = 'More';
  static const navCoach = 'Coach';

  static const moreHealthspan = 'Healthspan';
  static const moreWhoopAccount = 'Connect WHOOP';
  static const moreHealthDetails = 'Health details';
  static const moreFitnessAge = 'Fitness Age';

  // ── Header & connection status ────────────────────────────────────────────
  static const today = 'Today';
  static const previousDay = 'Previous day';
  static const nextDay = 'Next day';
  static const calendar = 'Calendar';
  static const devices = 'Devices';

  static const statusConnected = 'CONNECTED';
  static const statusOffline = 'OFFLINE';
  static const statusNotPaired = 'NOT PAIRED';

  // ── Hero rings & pinned mini-ring strip ───────────────────────────────────
  static const ringSleep = 'SLEEP';
  static const ringRecovery = 'RECOVERY';
  static const ringStrain = 'STRAIN';

  static const estimateBadge = 'ESTIMATE';
  static const vitalsOnlyLabel = 'Vitals only';
  static const absentValue = '—';

  // ── 2-up monitor tiles (Home) ─────────────────────────────────────────────
  static const healthMonitorTitle = 'HEALTH MONITOR';
  static const stressMonitorTitle = 'STRESS MONITOR';

  static const withinRange = 'WITHIN RANGE';
  static const outOfRange = 'OUT OF RANGE';
  static const waitingForReadings = 'WAITING';
  static const partialReadings = 'PARTIAL';

  static const stressLow = 'LOW';
  static const stressMedium = 'MEDIUM';
  static const stressHigh = 'HIGH';
  static const noReading = 'NO READING';
  static const noReadingYet = 'No reading yet';

  /// Honest range status for the Health Monitor tile and Health landing card.
  /// Shows `N/5 metrics within range` only when all five vitals can be
  /// assessed against a personal usual range; otherwise names the assessed
  /// denominator and any unavailable vitals so nothing is implied.
  static String healthMonitorSummary({
    required int withinRangeCount,
    required int assessedCount,
    int totalCount = 5,
    List<String> unavailableLabels = const [],
  }) {
    if (assessedCount <= 0) {
      return 'No personal ranges available yet';
    }
    if (assessedCount >= totalCount) {
      return '$withinRangeCount/$totalCount metrics within range';
    }
    final base = '$withinRangeCount/$assessedCount assessed within range';
    if (unavailableLabels.isEmpty) return base;
    return '$base · Unavailable: ${unavailableLabels.join(', ')}';
  }

  /// Compact tile subtitle for Home's 2-up Health Monitor card.
  static String healthMonitorTileCount({
    required int withinRangeCount,
    required int assessedCount,
    int totalCount = 5,
  }) {
    if (assessedCount <= 0) return 'No range yet';
    if (assessedCount >= totalCount) {
      return '$withinRangeCount/$totalCount Metrics';
    }
    return '$withinRangeCount/$assessedCount Assessed';
  }

  // ── Home: My Day section ──────────────────────────────────────────────────
  static const myDay = 'My Day';
  static const dayOverview = 'Day overview';
  static const addToMyDay = 'Add to my day';
  static const dailyOutlook = 'Daily Outlook';

  static const todaysActivities = "TODAY'S ACTIVITIES";
  static const dayActivities = 'ACTIVITIES';
  static const addActivity = '+ ADD ACTIVITY';
  static const startActivity = 'START ACTIVITY';
  static const noActivitiesYet = 'No activities recorded yet.';
  static const activitiesLoadError =
      'Couldn’t read activities. Pull down to retry.';

  static const tonightsSleep = "TONIGHT'S SLEEP";
  static const recommendedBedtime = 'RECOMMENDED BEDTIME';
  static const alarmOn = 'ALARM ON';
  static const alarmOff = 'ALARM OFF';
  static const editAlarm = 'EDIT ALARM';
  static const setAlarm = 'SET ALARM';

  static const myJournal = 'MY JOURNAL';
  static const behaviorInsights = 'BEHAVIOR INSIGHTS';
  static const journalPrompt = 'Log daily habits to see what moves Recovery.';

  // Quick-add sheet actions
  static const quickStartActivity = 'Start activity';
  static const quickLogActivity = 'Log past activity';
  static const quickWriteJournal = 'Write in journal';
  static const quickSetAlarm = 'Set alarm';

  // ── Home: My Dashboard & shared metric row labels ─────────────────────────
  static const myDashboard = 'My Dashboard';
  static const customize = 'CUSTOMIZE';
  static const todayVsLast30Days = 'Today vs. last 30 days';
  static const weeklyTrends = 'Weekly Trends';

  static const metricHrv = 'HEART RATE VARIABILITY';
  static const metricRhr = 'RESTING HEART RATE';
  static const metricRespRate = 'RESPIRATORY RATE';
  static const metricSleepPerformance = 'SLEEP PERFORMANCE';
  static const metricSteps = 'STEPS';
  static const metricHrZones13 = 'HEART RATE ZONES 1-3';
  static const metricHrZones45 = 'HEART RATE ZONES 4-5';
  static const metricStrengthTime = 'STRENGTH ACTIVITY TIME';
  static const metricSpo2 = 'BLOOD OXYGEN (SPO₂)';
  static const metricSkinTemp = 'SKIN TEMP (USUAL RANGE)';

  static String thirtyDayAvgLabel(String formattedValue) =>
      '30-day avg $formattedValue';

  // ── Health tab landing ────────────────────────────────────────────────────
  static const healthTitle = 'HEALTH';
  static const rymeAgeLabel = 'RYME AGE';
  static const paceOfAgingTitle = 'PACE OF AGING';
  static const paceSlow = 'Slow';
  static const paceFast = 'Fast';
  static const paceMinTick = '-1.0x';
  static const paceCenterTick = '1.0x';
  static const paceMaxTick = '3.0x';
  static const paceSlowerVsLastWeek = '▼ slower vs. last week';
  static const paceFasterVsLastWeek = '▲ faster vs. last week';
  static const goToHealthspan = 'GO TO HEALTHSPAN';
  static const notEnoughDataYet = 'Not enough data yet';

  /// Formats the Physiological Age delta line under the Health orb.
  static String ageDeltaText(double? offsetYears) {
    if (offsetYears == null || !offsetYears.isFinite) return notEnoughDataYet;
    final rounded = double.parse(offsetYears.toStringAsFixed(1));
    if (rounded == 0) return 'Matches your age';
    final mag = rounded.abs().toStringAsFixed(1);
    final unit = mag == '1.0' ? 'year' : 'years';
    return rounded < 0 ? '$mag $unit younger' : '$mag $unit older';
  }

  /// Formats the Pace of Aging numeral with explicit bound markers when clamped.
  static String paceValueText(double? pace, {bool clamped = false}) {
    if (pace == null || !pace.isFinite) return absentValue;
    final text = '${pace.toStringAsFixed(1)}×';
    if (!clamped) return text;
    if (pace <= -1.0) return '≤-1.0×';
    if (pace >= 3.0) return '≥3.0×';
    return text;
  }

  // Health Monitor 5-column short labels
  static const colResp = 'RESP';
  static const colSpo2 = 'SPO₂';
  static const colRhr = 'RHR';
  static const colHrv = 'HRV';
  static const colTemp = 'TEMP';

  // Health tab Stress Monitor preview card
  static const todaysHighStress = "TODAY'S HIGH STRESS";
  static const seeTrends = 'SEE TRENDS';

  static String durationHoursText(int? minutes) {
    if (minutes == null || minutes < 0) return absentValue;
    final h = minutes ~/ 60;
    final m = (minutes % 60).toString().padLeft(2, '0');
    return '$h:$m hrs';
  }

  // ── Home: Calibration WHOOP import CTA ────────────────────────────────────
  static const skipCalibrationTitle = 'Skip the 14-night wait';
  static const skipCalibrationBody =
      'Connect your WHOOP account or import a WHOOP export to seed Recovery from your existing history right away.';
  static const skipCalibrationAction = 'Connect WHOOP or import history';

  // ── Shared breakdown & error states ───────────────────────────────────────
  static const inclMuscular = 'Incl. muscular';
  static const cardioStrain = 'Cardio strain';
  static const muscularLoad = 'Muscular load';
  static const loadErrorRetry = 'Couldn’t load data. Pull down to retry.';
  static const retryAction = 'Retry';
}
