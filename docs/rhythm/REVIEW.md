# WHOOP 5.0 and Rhythm for iPhone

Reviewed on 26 December 2026 against the [OpenStrap Edge revision used here](https://github.com/OpenStrap/edge/tree/f1bfd8dd88ab9babca7c787951ece4001fd91551), WHOOP’s public iPhone listing, its support documentation and device-owner reports.

## Your WHOOP 5.0 on firmware 50.44.1.0

**Keep the current firmware while evaluating Rhythm.** On your exact 50.44.1.0 release, one team read 20 days of records. Another owner reported that transfers stalled around the end of a trial and later resumed on 50.41.1.0. Neither report shows a user-written firmware build or establishes ongoing subscription-free iPhone access.

### Can we build our own?

I did not find a reproducible demonstration of an independently compiled program booting on a retail 5.0, a developer signing program, or a supported installation route for an owner-built operating system. We could write firmware, but there is no verified way to install and run our own build on your band. No firmware was installed, modified or included in this project.

The strongest iPhone report confirms restored access to recorded data and live heart rate. Those let the phone run its own analytics. An earlier revision number alone cannot tell us what bytes ran, who built them, whether a specific patch ran or whether the change lasts. You supplied the firmware version. Your board revision is unknown, so no hardware match to another owner is assumed.

## Evidence for your firmware

- **History access on 50.44.1.0.** [wearable5.0](https://github.com/LeonardSEO/wearable5.0) reports reading 1,778,209 records spanning 20 days from one WHOOP 5.0 on 50.44.1.0 after an official app sync. That is evidence of an external client reading records in that setup. The report does not establish that an expired account would have the same access. [A second owner](https://github.com/59n/gosling/issues/6) reports a separate client reading a 5.0 on the same 50.44 family.
- **An earlier revision ran on one 5.0 that started on 50.44.1.0.** In [Tether issue 68](https://github.com/vmenon04/tether/issues/68), the owner described transfers stopping near the end of a trial. A [Dec 23 outcome report](https://github.com/vmenon04/tether/issues/68#issuecomment-7980509972) says the band changed to 50.41.1.0 on Dec 16. On Dec 17 it supplied 215,041 one-second records and 7,040 optical records. Tether runs on a Mac or Linux host. This is a single owner’s account of a version change. No custom application running on the wrist was demonstrated.
- **The cause remains uncertain.** A flat battery had reset the band’s clock, leaving part of Dec 10–14 unrecorded. The owner’s [correction](https://github.com/vmenon04/tether/issues/68#issuecomment-7712283174) says the recorded authorization timer had time remaining when transfers stopped. History resumed for data the band had actually stored. The timing cannot establish why the original transfer failed, or prove that the subscription ending caused it.
- **Practical check.** In the iPhone build, tap the battery icon and use **Sync and check history**, or **Reconnect and check history** if offline. This invokes the normal manual sync and compares the last stored timestamps. Look for a recent advancing time, changing pulse, and actual overnight records in the timeline. No movement could mean the app was already caught up. One advancing time cannot prove that every record transferred. The 50.44.1.0 notice is advisory. The app does not classify an individual band as locked based on this number.

## Related evidence from iPhone owners and earlier releases

| Evidence | What was observed | Limits |
| --- | --- | --- |
| [Initial 50.43.1.0 report](https://github.com/OpenStrap/edge/issues/673) and [OpenStrap compatibility notes](https://github.com/OpenStrap/edge#whoop-firmware-compatibility) | Bluetooth connection and command responses continued while history and live HR stopped. A separate [50.43.2.0 report](https://github.com/ryanbr/noop/issues/2890#issuecomment-6614654919) described working live readings with stalled history. | A connection icon, battery reading or live pulse alone cannot establish that a night’s data will be available. The failure modes and causes can differ. |
| [9 December, first owner](https://github.com/OpenStrap/edge/issues/673#issuecomment-7565462853) | The owner checked the band’s reported firmware revision after a change and saw 50.41.1.0. | A revision string does not establish binary provenance, a custom build or sustained sync. |
| [16 December, second owner](https://github.com/OpenStrap/edge/issues/673#issuecomment-7762786853) | A WHOOP 5.0, hardware WG50_r52, previously showing 50.43.1.0, reported 50.41.1.0. OpenStrap’s last-record time moved from Dec 12 to Dec 16 and was within four minutes of the phone clock when checked 37 minutes later. | The owner explicitly could not confirm every intervening record was recovered. WHOOP [documents local storage for up to 14 days](https://support.whoop.com/s/article/Why-is-my-WHOOP-Catching-Up?language=en_US), which makes a backlog plausible. |
| [20 December, same owner’s iPhone bug](https://github.com/OpenStrap/edge/issues/1367) | The owner confirmed both historical transfer and live HR on OpenStrap 0.14.0+86 and iOS 26.7.2. The same report describes overnight disconnects and stretches exceeding eight hours without automatic reconnection. | This is the upstream release behind Rhythm. The timing did not establish a cause. A gap in phone connectivity need not mean records were lost. |
| [25 December follow-up](https://github.com/OpenStrap/edge/issues/673#issuecomment-8063611486) | The second owner reported sync, sleep and recovery working again, reported never having paid for a membership, and described more recent connection stability. | Nine days after the initial report. This is one owner’s follow-up, with no confirmation for 50.44.1.0 or long-term operation after a paid plan expires. |

### How strong is the modified firmware claim?

Three separate capabilities get called “custom firmware” in discussions.

1. **An alternative client** such as OpenStrap runs on the phone. The band supplies measurements and stored records. The app computes the displayed sleep, readiness and strain estimates. This is the workflow implemented here.
2. **A change to an existing vendor image** could change a narrowly scoped behavior. Community references, including NOOP Forge’s project description, use the term “patch” for StrapLab. StrapLab’s December 8 announcement in r/NoopBand describes an update client that ships without firmware. A client that transfers an image and a [catalog of firmware versions and hashes](https://github.com/digitalerdude/whoop-firmware) provide no source-to-device demonstration of a new application. Neither owner report above identifies a verified custom payload.
3. **An independently built replacement** would require an accepted executable on the exact board, a repeatable build and a verifiable behavior produced by that executable. A practical daily wearable would also need reliable charging and thermal management, optical acquisition, sensor calibration, clock and storage management, Bluetooth, sleep power states and a recovery path. I found no such end-to-end demonstration. [WHOOP’s release notes](https://support.whoop.com/s/article/WHOOP-5-0-MG-Firmware-Release-Notes?language=en_US) describe phased vendor updates through its app.

This evidence leaves open what future projects might achieve. For an everyday tracker, an unverified image carries risks of data loss, an unusable device and unreliable measurements. If fully programmable firmware is a hard requirement, choose a development wearable with published board support and a documented install and recovery process.

## Parity review

**1:1 parity is not established.** The reference is the [public iPhone listing](https://apps.apple.com/us/app/whoop/id933944389) and the feature descriptions below. These are selected marketing screens and published behavior. No signed iOS build, paired physical strap, personal export or complete interactive reference session was available. The comparison covers the visible screens and the implementation, with no pixel-match or numerical-equivalence claim.

| Area | Rhythm after review | Remaining difference |
| --- | --- | --- |
| [Home and navigation](https://support.whoop.com/s/article/Navigating-the-WHOOP-Mobile-App?language=en_US) | The default dark layout has Home, Health, Community, More and Coach. Swipe between the three score breakdowns, inspect a week of readings, jump between days, check both monitors and Daily Outlook or open a saved workout directly. | Branding, icons and many detail screens differ. The flame represents workout days. More opens the original sleep planner and workout screens. Light and Vitals only modes use the upstream layout. |
| [Sleep](https://support.whoop.com/s/article/WHOOP-Sleep?language=en_US) | An exported Sleep Performance value takes priority on an imported day. Imported consistency, need, debt and efficiency remain distinct. The breakdown charts sleep timing across seven dates and available stage totals. Locally the dial shows time asleep divided by personal need, or elapsed sleep without a target. | WHOOP combines sufficiency, consistency, efficiency and high sleep stress. Local sleep staging, need and stress processing differ. No high-stress percentage is inferred. |
| [Recovery](https://support.whoop.com/s/article/WHOOP-Recovery?language=en_US) | The Rhythm dial uses red through 33%, yellow at 34–66% and green from 67%. The preview shares this logic. Imported Recovery is labeled. The local model uses eligible HRV, resting HR, respiration and settled temperature signals. | WHOOP describes sleep-stage and time weighting for HRV. Its full score calibration is unavailable. Rhythm’s usual ranges use OpenStrap baselines after 14 qualifying nights. The upstream analysis screens and notifications retain their own score interpretation. |
| [Strain](https://support.whoop.com/s/article/WHOOP-Strain?language=en_US) | Nonlinear 0–21 day score, target, five heart rate zones, steps, energy, workouts and time in logged strength activities with overlaps counted once. Exported Strain is labeled. | Rhythm’s local model uses cardiovascular training impulse. WHOOP also models muscular load. Strength logging alone does not reproduce that load. Day boundaries can differ. |
| [Health Monitor](https://support.whoop.com/s/article/WHOOP-Health-Monitor-Report?language=en_US) | Five slots for HRV, resting HR, breathing rate, measured SpO₂ and skin temperature. Personal range indicators on the first three when available. Temperature changes and imported absolute temperatures have different labels. | The count indicates coverage. Five readings do not establish that all are within range. A relative oxygen dip index is never rendered as saturation. A band may yield fewer than five values. |
| [Stress Monitor](https://support.whoop.com/s/article/Get-to-Know-the-Stress-Monitor?language=en_US) | On-demand five-minute RR estimates on a 0–3 display, a live rolling window on supported feeds, daily distribution, chart scrubbing, three-hour zoom and breathing. The nightly 0–100 index is separate. | Rhythm uses OpenStrap’s Baevsky index mapping. It has no verified match to WHOOP’s stress model, movement filtering or coverage. Exercise can affect the result. Missing windows are excluded. |
| Workouts, alarms, journal, Coach and health integrations | Existing OpenStrap workflows and optional model providers. | No verified match for detection, advice, haptics, journal insights, background delivery or Apple Health behavior on this phone. Some optional providers may charge or receive user data. |
| Community, Healthspan, Advanced Labs and premium services | Community has a private leaderboard for a single date and metric. Friends’ results are entered manually and stay in memory. Some local health trends and lab records are available. | No WHOOP community, matching WHOOP Age or Pace of Aging model, vendor lab service or associated hosted features. This review concerns a standard 5.0, with no assumption of MG features. |

### What independent score research tells us

The [wearable5.0 score study](https://github.com/LeonardSEO/wearable5.0#rebuild-whoop-scores-with-your-own-data) describes a strong fit for individual score components. A [second wearer’s test](https://github.com/LeonardSEO/wearable5.0/issues/1) used 660 cycles and 387 workouts, with some heart rate from Apple Watch. In the project’s summary, an earlier model missed Recovery by 11.9 points, Sleep Performance by 4.3 and Day Strain by 1.48 on average before personal refitting. These are results for another model and dataset. No accuracy estimate for Rhythm can be inferred from them. This review leaves the pinned OpenStrap analytics unchanged and adds a direct comparison with your data.

## Measure agreement on your iPhone

Open **Home → battery icon → Band check → Compare with WHOOP** in the native build and select an existing WHOOP ZIP or daily CSV files from Files. The check reads the export locally, cleans up its own extracted files and leaves history unchanged. It does not need a WHOOP login. The browser demo contains fictional data and cannot access the band.

- The comparison needs overlapping past dates from a WHOOP export and independently computed local data. It skips today, dates without explicit band provenance, imported snapshots and pairs with a missing value. It cannot verify that every local day used the same physical device.
- Each row shows equal pairs at dashboard precision, total pairs, average absolute difference and individual dates. The eight rows cover Recovery, Strain, Sleep dial, time asleep, sleep efficiency, resting HR, HRV and respiratory rate. A dash or missing comparison never counts as agreement.
- Check differences on ordinary nights, naps, travel dates and strength workouts. Inspect timing and missing records before interpreting score differences. Identical rounded values on a few dates cannot establish an identical algorithm.
- For existing historical imports, reimport the original export to populate newly supported fields. Measured days are protected. The importer cannot recover previously discarded fields without the source export.

### Optional personal correction

For each of the three dials, Rhythm requires at least 28 distinct usable paired dates. It estimates a median difference from earlier dates. The most recent quarter, at least seven dates, is reserved for validation. A correction must reduce mean absolute error by more than 10%, improve at least two thirds of those held-out dates and leave the largest error no worse. Corrections exceeding 20% of the scale are rejected. In a synthetic test, a stable five-point difference qualified. A shift that reversed sign on later dates was rejected. No personal results were available.

**Use personal estimates** applies qualifying corrections to later local dashboard readings only. The screen identifies each adjusted value and shows the original. Today’s unfinished Strain is excluded. Imported values and the underlying calculations are unchanged. Charts, notifications, training targets and scorecards retain the saved values. Remove the correction at any time in **More → Compare with WHOOP**. A software change to the analytics version invalidates it. Historical agreement cannot guarantee future accuracy.

### What to verify with the phone and band

| Check | Evidence to look for |
| --- | --- |
| Pairing and live data | Compare the firmware shown with 50.44.1.0. Watch for fresh, changing pulse values. Absence of a live stress value can mean the band has supplied too few usable beat intervals. |
| Catch-up | Wear the band out of range, return and check history. Verify the missing interval in the heart-rate timeline. A current record alone can conceal gaps. |
| Overnight | Lock the iPhone and leave Rhythm in the background overnight. Repeat across several nights. Confirm automatic reconnection, a complete timeline and overnight signals. Wait for enough nights before interpreting baseline-dependent scores. |
| Score agreement | Compare dates with overlapping exports before relying on the dials. Check workouts, travel and unusual nights separately. If scores drift after calibration, remove it. |
| Visual agreement | Compare the same date and display size against the installed WHOOP app. The public marketing screenshots do not cover every screen or gesture. |
| Service continuity | History recorded during an active subscription cannot predict future access. Keep an independent export. The app does not modify firmware or issue subscription credentials. |

## Checks performed

- Static analysis reported no issues in the changed Dart paths. All 465 targeted tests passed, including widget tests at 320, 390 and 430 logical pixels, synthetic 5.0 storage and pairing tests, historical import and readiness tests. The 50.44.1.0 test distinguished unchanged and advancing timestamps, released the live stream on exit and exercised an offline reconnect with a simulated band. The compact comparison result screen was also exercised at 320 pixels. The Linux test harness logged a missing secure-storage plugin in the optional Hue integration, which was outside this review.
- The UTC synthetic Gen 5 replay matched the stored three-day fixture byte for byte with the inline SQLite test driver. This guards the saved OpenStrap calculations. It provides no measurement of WHOOP agreement. The harness required manual confirmation of its test nap.
- A synthetic ZIP in English and French explicitly distinguishes 76% Sleep Performance, 82% hours versus need and 89.1% efficiency. The comparison test sees a six-point dial difference, excludes a WHOOP snapshot and checks that the band row is unchanged. These are test values only.
- The browser preview was built and inspected at 393 × 852. The sample [Home](dashboard.png), [Recovery](recovery.png), [Health Monitor](health.png) and [Stress Monitor](stress.png) captures use fictional data.
- No firmware or hardware test was performed. On the real iPhone, verify a changing pulse, advancing last-record time, history catch-up after separation, background reconnection and complete overnight readings on multiple nights. A test during active membership cannot establish access after expiration.
