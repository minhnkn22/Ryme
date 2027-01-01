import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/day_label.dart' show localDayStartSec;
import 'package:openstrap_edge/models/metric.dart';
import 'package:openstrap_edge/rhythm/sleep_coach.dart';
import 'package:openstrap_edge/rhythm/sleep_journal_copy.dart';
import 'package:openstrap_edge/state/clock_format.dart';
import 'package:openstrap_edge/ui2/screens/home_screen.dart';
import 'package:openstrap_edge/ui2/sleep_ring_model.dart';

final _jargon = RegExp(
  r'\b(Readiness|readiness|RMSSD|SDNN|TRIMP|baselines?|Baselines?|'
  r'z-scores?|percentiles?|Baevsky|Lipponen|Tarvainen|Keytel|Mifflin|'
  r'derived?|MET)\b',
);

Map<String, dynamic> _freshInsights(
  String day, {
  double? needSec = 28800,
  double? debtHours = 1.25,
  double? bedtimeMin = 1365,
  double? wakeMin = 420,
  num? strainBonusMin = 24,
  num? napCreditMin = 15,
  double? sri = 82.4,
}) => <String, dynamic>{
  'built_for_day': day,
  'regularity': sri == null
      ? const {'value': '—', 'confidence': 0}
      : {
          'value': {'sri': sri, 'days': 14, 'cases': 12000},
          'confidence': 0.8,
        },
  'sleep_debt': debtHours == null
      ? const {'value': '—', 'confidence': 0}
      : {
          'value': {
            'osd_hours': 8.2,
            'habitual_hours': 7.0,
            'debt_hours': debtHours,
            'has_free_night': true,
          },
          'confidence': 0.7,
        },
  'sleep_coach': <String, dynamic>{
    'need': needSec == null
        ? const {'value': '—', 'confidence': 0}
        : {
            'value': {'need_sec': needSec},
            'confidence': 0.6,
          },
    'strain_bonus_min': strainBonusMin,
    'nap_credit_min': napCreditMin,
    'bedtime': bedtimeMin == null
        ? const {'value': '—', 'confidence': 0}
        : {
            'value': {'bedtime_min_of_day': bedtimeMin},
            'confidence': 0.6,
          },
    'wake': wakeMin == null
        ? const {'value': '—', 'confidence': 0}
        : {
            'value': {'wake_min_of_day': wakeMin},
            'confidence': 0.55,
          },
  },
};

void main() {
  setUp(() {
    ClockFormatController.seed(ClockFormat.h24);
  });

  tearDown(ClockFormatController.debugReset);

  test('today native day populates SleepCoach from HomeData and fresh insights', () {
    const day = '2026-03-06';
    final dayStart = localDayStartSec(day)!;
    final coach = sleepCoachOf(
      home: const HomeData(
        dayId: day,
        sleepNeedMin: Metric(value: 480, confidence: 0.6),
        bedtime: Metric(value: 1365, confidence: 0.6),
      ),
      day: day,
      night: {
        'has_sleep': true,
        'onset_ts': dayStart - 3600,
        'wake_ts': dayStart + 7 * 3600,
        'duration_min': 430,
        'need_min': 480,
        'debt_min': 50, // one-night deficit; must not overwrite multi-night debt
      },
      insights: _freshInsights(day),
      overlap: 71.0,
      sleepStressPct: 18.5,
    );

    expect(coach.needMin, 480);
    expect(coach.debtMin, 75.0);
    expect(coach.sri, 82.4);
    expect(coach.consistencyPct, isNull);
    expect(coach.consistencyIsOverlap, isFalse);
    expect(coach.bedtime, '22:45');
    expect(coach.wake, '07:00');
    expect(coach.strainMin, 24);
    expect(coach.napCreditMin, 15);
    expect(coach.minimumMin, isNull);
    expect(coach.appliedDebtMin, isNull);
    expect(coach.sleepStressPct, 18.5);
  });

  test('falls back to 4-night schedule overlap only when SRI is absent', () {
    const day = '2026-03-06';
    final withOverlap = sleepCoachOf(
      home: const HomeData(dayId: day),
      day: day,
      insights: _freshInsights(day, sri: null),
      overlap: 76.5,
    );
    expect(withOverlap.sri, isNull);
    expect(withOverlap.consistencyPct, 76.5);
    expect(withOverlap.consistencyIsOverlap, isTrue);

    final withNegativeSri = sleepCoachOf(
      home: const HomeData(dayId: day),
      day: day,
      insights: _freshInsights(day, sri: -14.2),
      overlap: 76.5,
    );
    expect(withNegativeSri.sri, -14.2);
    expect(withNegativeSri.consistencyPct, isNull);
    expect(withNegativeSri.consistencyIsOverlap, isFalse);

    final withZeroSri = sleepCoachOf(
      home: const HomeData(dayId: day),
      day: day,
      insights: _freshInsights(day, sri: 0),
      overlap: 76.5,
    );
    expect(withZeroSri.sri, 0);
    expect(withZeroSri.consistencyPct, isNull);
    expect(withZeroSri.consistencyIsOverlap, isFalse);
  });

  test('stale, withheld, or unstamped insights suppress plan fields cleanly', () {
    const day = '2026-03-06';
    final dayStart = localDayStartSec(day)!;
    final night = {
      'has_sleep': true,
      'onset_ts': dayStart - 3600,
      'wake_ts': dayStart + 6 * 3600,
      'need_min': 465,
      'debt_min': 40,
    };

    final staleMap = sleepCoachOf(
      home: const HomeData(
        dayId: day,
        sleepNeedMin: Metric(value: 500, confidence: 0.6),
        bedtime: Metric(value: 1350, confidence: 0.6),
      ),
      day: day,
      night: night,
      insights: const {
        'stale': {'kind': 'algo_version'},
      },
      overlap: 80.0,
    );
    expect(staleMap.needMin, 465);
    expect(staleMap.debtMin, isNull);
    expect(staleMap.bedtime, isNull);
    expect(staleMap.wake, isNull);
    expect(staleMap.sri, isNull);
    expect(staleMap.strainMin, isNull);
    expect(staleMap.napCreditMin, isNull);
    expect(staleMap.consistencyPct, 80.0);
    expect(staleMap.consistencyIsOverlap, isTrue);

    final homeStale = sleepCoachOf(
      home: const HomeData(
        dayId: day,
        sleepNeedMin: Metric(value: 500, confidence: 0.6),
        bedtime: Metric(value: 1350, confidence: 0.6),
        insightsStale: {'kind': 'stale'},
      ),
      day: day,
      night: night,
      insights: _freshInsights(day),
    );
    expect(homeStale.bedtime, isNull);
    expect(homeStale.wake, isNull);
    expect(homeStale.debtMin, isNull);
    expect(homeStale.sri, isNull);
    expect(homeStale.needMin, 465);

    final unstamped = sleepCoachOf(
      home: const HomeData(dayId: day),
      day: day,
      insights: {
        ..._freshInsights(day),
        'built_for_day': null,
      },
    );
    expect(unstamped.bedtime, isNull);
    expect(unstamped.wake, isNull);
    expect(unstamped.debtMin, isNull);
    expect(unstamped.sri, isNull);
  });

  test('historical plan isolation never projects today bedtime or wake onto past dates', () {
    const pastDay = '2026-03-01';
    const today = '2026-03-06';
    final pastStart = localDayStartSec(pastDay)!;
    final coach = sleepCoachOf(
      home: const HomeData(
        dayId: pastDay,
        sleepNeedMin: Metric(value: 455, confidence: 0.6),
        bedtime: Metric(value: 1380, confidence: 0.6),
      ),
      day: pastDay,
      night: {
        'has_sleep': true,
        'onset_ts': pastStart - 3600,
        'wake_ts': pastStart + 7 * 3600,
        'need_min': 455,
        'debt_min': 35,
      },
      insights: _freshInsights(today),
      overlap: 84.0,
    );

    expect(coach.needMin, 455);
    expect(coach.bedtime, isNull);
    expect(coach.wake, isNull);
    expect(coach.debtMin, isNull);
    expect(coach.sri, isNull);
    expect(coach.strainMin, isNull);
    expect(coach.napCreditMin, isNull);
    expect(coach.consistencyPct, 84.0);
    expect(coach.consistencyIsOverlap, isTrue);

    // Mismatched HomeData.dayId must never leak today's figures onto pastDay.
    final mismatchedHome = sleepCoachOf(
      home: const HomeData(
        dayId: today,
        sleepNeedMin: Metric(value: 510, confidence: 0.6),
        bedtime: Metric(value: 1380, confidence: 0.6),
        whoopExport: {'whoop_need_min': 510, 'whoop_debt_min': 20},
      ),
      day: pastDay,
    );
    expect(mismatchedHome.needMin, isNull);
    expect(mismatchedHome.debtMin, isNull);
    expect(mismatchedHome.bedtime, isNull);
  });

  test('prior-night sleep map without served_day and unsettled states are rejected', () {
    const day = '2026-03-06';
    final yesterdayStart = localDayStartSec('2026-03-05')!;
    final priorNight = {
      'has_sleep': true,
      'onset_ts': yesterdayStart - 3600,
      'wake_ts': yesterdayStart + 7 * 3600,
      'need_min': 470,
      'duration_min': 420,
      'deep_min': 90,
      'rem_min': 100,
    };

    final coach = sleepCoachOf(
      home: const HomeData(dayId: day),
      day: day,
      night: priorNight,
    );
    expect(coach.needMin, isNull);

    final stages = sleepStagesSummaryOf(
      home: const HomeData(dayId: day),
      day: day,
      night: priorNight,
    );
    expect(stages.durationMin, isNull);
    expect(stages.restorativeMin, isNull);

    // Held-over night cannot donate export values or overlap to today.
    final heldOver = sleepCoachOf(
      home: const HomeData(
        dayId: day,
        heldOverNight: '2026-03-05',
        whoopExport: {
          'whoop_need_min': 480,
          'whoop_debt_min': 30,
          'whoop_consistency_pct': 85,
        },
      ),
      day: day,
      overlap: 78.0,
    );
    expect(heldOver.needMin, isNull);
    expect(heldOver.debtMin, isNull);
    expect(heldOver.consistencyPct, isNull);
    expect(heldOver.consistencyIsOverlap, isFalse);
  });

  test('imported WHOOP day uses WHOOP minutes and matching reference breakdown only', () {
    const day = '2026-03-04';
    final withRef = sleepCoachOf(
      home: const HomeData(
        dayId: day,
        whoopExport: {
          'whoop_need_min': 480,
          'whoop_debt_min': 30,
          'whoop_consistency_pct': 88,
        },
      ),
      day: day,
      reference: const {
        'needMin': 480,
        'needBaselineMin': 435,
        'needStrainMin': 35,
        'needDebtMin': 30,
        'needNapMin': -20,
      },
      overlap: 65.0,
    );

    expect(withRef.needMin, 480);
    expect(withRef.debtMin, 30);
    expect(withRef.consistencyPct, 88);
    expect(withRef.consistencyIsOverlap, isFalse);
    expect(withRef.sri, isNull);
    expect(withRef.minimumMin, 435);
    expect(withRef.strainMin, 35);
    expect(withRef.appliedDebtMin, 30);
    expect(withRef.napCreditMin, 20);
    expect(withRef.bedtime, isNull);
    expect(withRef.wake, isNull);

    // ZIP-only import without breakdown never infers healthy minimum by subtraction.
    final zipOnly = sleepCoachOf(
      home: const HomeData(
        dayId: day,
        whoopExport: {
          'whoop_need_min': 480,
          'whoop_debt_min': 30,
        },
      ),
      day: day,
    );
    expect(zipOnly.needMin, 480);
    expect(zipOnly.debtMin, 30);
    expect(zipOnly.minimumMin, isNull);
    expect(zipOnly.strainMin, isNull);
    expect(zipOnly.appliedDebtMin, isNull);
    expect(zipOnly.napCreditMin, isNull);

    // Mismatched reference total must not attach segments to a different need.
    final mismatchedTotal = sleepCoachOf(
      home: const HomeData(
        dayId: day,
        whoopExport: {'whoop_need_min': 480},
      ),
      day: day,
      reference: const {
        'needMin': 540,
        'needBaselineMin': 450,
        'needStrainMin': 60,
        'needDebtMin': 30,
      },
    );
    expect(mismatchedTotal.needMin, 480);
    expect(mismatchedTotal.minimumMin, isNull);
    expect(mismatchedTotal.strainMin, isNull);
    expect(mismatchedTotal.appliedDebtMin, isNull);

    // Native day must never mix WHOOP reference segments onto native need.
    final nativeWithRef = sleepCoachOf(
      home: const HomeData(
        dayId: day,
        sleepNeedMin: Metric(value: 480, confidence: 0.6),
      ),
      day: day,
      insights: _freshInsights(
        day,
        needSec: 480 * 60,
        strainBonusMin: null,
        napCreditMin: null,
      ),
      reference: const {
        'needMin': 480,
        'needBaselineMin': 440,
        'needStrainMin': 25,
        'needDebtMin': 15,
      },
    );
    expect(nativeWithRef.minimumMin, isNull);
    expect(nativeWithRef.strainMin, isNull);
    expect(nativeWithRef.appliedDebtMin, isNull);
  });

  test('preserves measured zeros and never fabricates zeros for missing inputs', () {
    const day = '2026-03-06';
    final measuredZeros = sleepCoachOf(
      home: const HomeData(
        dayId: day,
        sleepNeedMin: Metric(value: 450, confidence: 0.6),
        bedtime: Metric(value: 0, confidence: 0.6),
      ),
      day: day,
      insights: _freshInsights(
        day,
        needSec: 450 * 60,
        debtHours: 0.0,
        bedtimeMin: 0,
        wakeMin: 450,
        strainBonusMin: 0,
        napCreditMin: 0,
        sri: null,
      ),
      overlap: 0.0,
      sleepStressPct: 0.0,
    );
    expect(measuredZeros.debtMin, 0.0);
    expect(measuredZeros.strainMin, 0);
    expect(measuredZeros.napCreditMin, 0);
    expect(measuredZeros.consistencyPct, 0.0);
    expect(measuredZeros.consistencyIsOverlap, isTrue);
    expect(measuredZeros.sleepStressPct, 0.0);
    expect(measuredZeros.bedtime, '00:00');
    expect(measuredZeros.wake, '07:30');

    final importedZeros = sleepCoachOf(
      home: const HomeData(
        dayId: day,
        whoopExport: {
          'whoop_need_min': 460,
          'whoop_debt_min': 0,
          'whoop_consistency_pct': 0,
        },
      ),
      day: day,
      reference: const {
        'needMin': 460,
        'needBaselineMin': 460,
        'needStrainMin': 0,
        'needDebtMin': 0,
        'needNapMin': 0,
      },
    );
    expect(importedZeros.debtMin, 0);
    expect(importedZeros.consistencyPct, 0);
    expect(importedZeros.consistencyIsOverlap, isFalse);
    expect(importedZeros.strainMin, 0);
    expect(importedZeros.appliedDebtMin, 0);
    expect(importedZeros.napCreditMin, 0.0);

    final absent = sleepCoachOf(
      home: const HomeData(dayId: day),
      day: day,
      insights: _freshInsights(
        day,
        needSec: null,
        debtHours: null,
        bedtimeMin: null,
        wakeMin: null,
        strainBonusMin: null,
        napCreditMin: null,
        sri: null,
      ),
      overlap: double.nan,
      sleepStressPct: double.infinity,
    );
    expect(absent.needMin, isNull);
    expect(absent.debtMin, isNull);
    expect(absent.consistencyPct, isNull);
    expect(absent.sri, isNull);
    expect(absent.sleepStressPct, isNull);
    expect(absent.bedtime, isNull);
    expect(absent.wake, isNull);
    expect(absent.minimumMin, isNull);
    expect(absent.strainMin, isNull);
    expect(absent.appliedDebtMin, isNull);
    expect(absent.napCreditMin, isNull);
  });

  test('sleepStagesSummaryOf handles missing stages, restorative sum, efficiency and wake events', () {
    const day = '2026-03-06';
    final dayStart = localDayStartSec(day)!;

    // Missing REM means restorative sleep MUST stay null.
    final missingRem = sleepStagesSummaryOf(
      home: const HomeData(
        dayId: day,
        sleepMin: Metric(value: 400, confidence: 0.7),
        sleepStages: SleepStageMin(light: 260, deep: 90, awake: 30),
      ),
      day: day,
      night: {
        'has_sleep': true,
        'onset_ts': dayStart - 3600,
        'wake_ts': dayStart + 6 * 3600,
        'duration_min': 400,
        'in_bed_min': 430,
        'light_min': 260,
        'deep_min': 90,
        'rem_min': null,
        'awake_min': 30,
        'efficiency': 0.93,
        'stages_confidence': 0.65,
        'hypnogram': const [
          {'t': 100, 'stage': 'awake'},
          {'t': 200, 'stage': 'light'},
          {'t': 300, 'stage': 'awake'},
          {'t': 360, 'stage': 'awake'},
          {'t': 420, 'stage': 'deep'},
          {'t': 500, 'stage': 'unobserved'},
          {'t': 560, 'stage': 'light'},
          {'t': 620, 'stage': 'awake'},
        ],
      },
    );
    expect(missingRem.deepMin, 90);
    expect(missingRem.remMin, isNull);
    expect(missingRem.restorativeMin, isNull);
    expect(missingRem.efficiencyPct, closeTo(93.0, 1e-6));
    expect(missingRem.confidence, 0.65);
    expect(missingRem.wakeEvents, 1);
    expect(missingRem.hasUnknownSpans, isTrue);

    // Measured zeros for deep and rem yield restorative 0; no hypnogram yields null wakeEvents.
    final measuredZeroStages = sleepStagesSummaryOf(
      home: const HomeData(
        dayId: day,
        whoopExport: {'efficiency': 88},
      ),
      day: day,
      night: {
        'has_sleep': true,
        'onset_ts': dayStart - 3600,
        'wake_ts': dayStart + 6 * 3600,
        'duration_min': 360,
        'deep_min': 0,
        'rem_min': 0,
        'light_min': 360,
        'awake_min': 0,
      },
    );
    expect(measuredZeroStages.restorativeMin, 0);
    expect(measuredZeroStages.efficiencyPct, 88);
    expect(measuredZeroStages.wakeEvents, isNull);
    expect(measuredZeroStages.hasUnknownSpans, isFalse);

    // Continuous sleep hypnogram with no interior wake returns measured 0 wake events.
    final uninterrupted = sleepStagesSummaryOf(
      home: const HomeData(dayId: day),
      day: day,
      night: {
        'has_sleep': true,
        'onset_ts': dayStart - 3600,
        'wake_ts': dayStart + 6 * 3600,
        'deep_min': 85,
        'rem_min': 95,
        'hypnogram': const [
          {'t': 100, 'stage': 'light'},
          {'t': 200, 'stage': 'deep'},
          {'t': 300, 'stage': 'rem'},
        ],
      },
    );
    expect(uninterrupted.restorativeMin, 180);
    expect(uninterrupted.wakeEvents, 0);
    expect(uninterrupted.hasUnknownSpans, isFalse);
  });

  test('locked sleep/journal copy formatters and jargon audit', () {
    expect(formatSleepDuration(null), '—');
    expect(formatSleepDuration(double.nan), '—');
    expect(formatSleepDuration(0), '0:00');
    expect(formatSleepDuration(455), '7:35');
    expect(formatSleepDuration(-25), '-0:25');
    expect(formatSignedDuration(null), '—');
    expect(formatSignedDuration(0), '0:00');
    expect(formatSignedDuration(30), '+0:30');
    expect(formatSignedDuration(-15), '-0:15');
    expect(formatSleepPercent(null), '—');
    expect(formatSleepPercent(0), '0%');
    expect(formatSleepPercent(88.4), '88%');
    expect(formatSri(null), '—');
    expect(formatSri(-12.6), '-13');
    expect(formatWakeEvents(null), '—');
    expect(formatWakeEvents(0), '0');
    expect(formatImpactMoreCount(3), '+3 more');

    for (final text in allSleepJournalCopyStrings) {
      expect(
        _jargon.hasMatch(text),
        isFalse,
        reason: 'Banned jargon found in locked copy: "$text"',
      );
    }
  });
}
