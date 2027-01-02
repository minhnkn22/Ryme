# WHOOP 5.0 and Ryme for iPhone

Reviewed on 26 December 2026 against the [OpenStrap Edge revision used here](https://github.com/OpenStrap/edge/tree/f1bfd8dd88ab9babca7c787951ece4001fd91551), WHOOP’s public iPhone listing, its support documentation and device-owner reports.

## Your WHOOP 5.0 on firmware 50.44.1.0

**Keep the current firmware while evaluating Ryme.** On your exact 50.44.1.0 release, one team read 20 days of records. Another owner reported that transfers stalled around the end of a trial and later resumed on 50.41.1.0. Neither report shows a user-written firmware build or establishes ongoing subscription-free iPhone access.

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
| [20 December, same owner’s iPhone bug](https://github.com/OpenStrap/edge/issues/1367) | The owner confirmed both historical transfer and live HR on OpenStrap 0.14.0+86 and iOS 26.7.2. The same report describes overnight disconnects and stretches exceeding eight hours without automatic reconnection. | This is the upstream release behind Ryme. The timing did not establish a cause. A gap in phone connectivity need not mean records were lost. |
| [25 December follow-up](https://github.com/OpenStrap/edge/issues/673#issuecomment-8063611486) | The second owner reported sync, sleep and recovery working again, reported never having paid for a membership, and described more recent connection stability. | Nine days after the initial report. This is one owner’s follow-up, with no confirmation for 50.44.1.0 or long-term operation after a paid plan expires. |

### How strong is the modified firmware claim?

Three separate capabilities get called “custom firmware” in discussions.

1. **An alternative client** such as OpenStrap runs on the phone. The band supplies measurements and stored records. The app computes the displayed sleep, readiness and strain estimates. This is the workflow implemented here.
2. **A change to an existing vendor image** could change a narrowly scoped behavior. Community references, including NOOP Forge’s project description, use the term “patch” for StrapLab. StrapLab’s December 8 announcement in r/NoopBand describes an update client that ships without firmware. A client that transfers an image and a [catalog of firmware versions and hashes](https://github.com/digitalerdude/whoop-firmware) provide no source-to-device demonstration of a new application. Neither owner report above identifies a verified custom payload.
3. **An independently built replacement** would require an accepted executable on the exact board, a repeatable build and a verifiable behavior produced by that executable. A practical daily wearable would also need reliable charging and thermal management, optical acquisition, sensor calibration, clock and storage management, Bluetooth, sleep power states and a recovery path. I found no such end-to-end demonstration. [WHOOP’s release notes](https://support.whoop.com/s/article/WHOOP-5-0-MG-Firmware-Release-Notes?language=en_US) describe phased vendor updates through its app.

This evidence leaves open what future projects might achieve. For an everyday tracker, an unverified image carries risks of data loss, an unusable device and unreliable measurements. If fully programmable firmware is a hard requirement, choose a development wearable with published board support and a documented install and recovery process.

## Parity review

**1:1 parity is not established.** This table was first written against the [public iPhone listing](https://apps.apple.com/us/app/whoop/id933944389) and the feature descriptions below, and updated on 1 January 2027 for the parity build. The screen-by-screen comparison with the installed WHOOP 5.84.0 app follows the table. Nothing here claims a pixel match or numerical equivalence, and the parity build has not yet run on the owner’s iPhone with the band.

| Area | Ryme after review | Remaining difference |
| --- | --- | --- |
| [Home and navigation](https://support.whoop.com/s/article/Navigating-the-WHOOP-Mobile-App?language=en_US) | The default dark layout has Home, Health, Community, More and Coach. Swipe between the three score breakdowns, inspect a week of readings, jump between days, check both monitors and Daily Outlook or open a saved workout directly. | Branding, icons and many detail screens differ. The flame represents workout days. More opens the original sleep planner and workout screens. Light and Vitals only modes use the upstream layout. |
| [Sleep](https://support.whoop.com/s/article/WHOOP-Sleep?language=en_US) | An exported Sleep Performance value takes priority on an imported day. Imported consistency, need, debt and efficiency remain distinct. The breakdown has the five WHOOP sections (stages, hours versus needed, consistency, efficiency, sleep stress) and a Sleep Coach card. The standard dial shows time asleep versus need. The optional estimate adds schedule overlap and efficiency. | WHOOP combines sufficiency, consistency, efficiency and high sleep stress. Local sleep staging, need and stress processing differ. Sleep stress needs 70% beat coverage and is otherwise blank. It does not feed the Sleep dial. |
| [Recovery](https://support.whoop.com/s/article/WHOOP-Recovery?language=en_US) | The Ryme dial uses red through 33%, yellow at 34–66% and green from 67%. Imported Recovery is labeled. The standard model uses eligible HRV, resting HR, respiration and temperature signals. Until it has 14 native nights, an optional estimate compares tonight’s band readings with WHOOP history. It is marked as an estimate on the dial, mini-rings and week chart, and a native score always replaces it. | WHOOP describes sleep-stage and time weighting for HRV. Its full score calibration is unavailable. The seeded estimate stays blank when WHOOP and band readings have not been shown to agree. The upstream analysis screens and notifications retain their own score interpretation. |
| [Strain](https://support.whoop.com/s/article/WHOOP-Strain?language=en_US) | Nonlinear 0–21 day score, cardio target, five heart rate zones, steps, energy, workouts and time in logged strength activities with overlaps counted once. Exported Strain is labeled. Logged sets add a muscular load estimate to native days, with the cardio score shown beside it. The optional open model measures cardiovascular load between consecutive main sleep onsets. | WHOOP measures muscular load from wrist motion. Ryme’s comes only from sets the user logs. It is never added to an exported day, an open-model score or a personally corrected score. Day boundaries can differ. |
| [Health Monitor](https://support.whoop.com/s/article/WHOOP-Health-Monitor-Report?language=en_US) | Five columns: breathing rate, measured SpO₂, resting HR, HRV and skin temperature. A tick needs a reading and a personal range in the same unit. `N/5` appears only when all five can be assessed. Otherwise the summary gives the assessed count and names what is missing. | A relative oxygen dip index is never rendered as saturation. Imported absolute temperatures have no comparable range, so they are shown without a tick. |
| [Stress Monitor](https://support.whoop.com/s/article/Get-to-Know-the-Stress-Monitor?language=en_US) | Saved five-minute estimates on a 0–3 display, refreshed while the app is open. Logged workouts and high movement are excluded. Low, Medium and High durations, chart scrubbing, three-hour zoom, a live rolling window on supported feeds and breathing. The nightly 0–100 index is separate. | Ryme uses OpenStrap’s Baevsky index mapping, with no verified match to WHOOP’s model. There is no background catch-up and no comparison with a typical weekday. Missing windows stay blank. |
| Workouts, alarms, journal, Coach and health integrations | Existing OpenStrap workflows and optional model providers. | No verified match for detection, advice, haptics, journal insights, background delivery or Apple Health behavior on this phone. Some optional providers may charge or receive user data. |
| Healthspan | Ryme Age, Pace of Aging on the same −1.0x to 3.0x ruler and nine pillars with six-month and 30-day averages. Seven pillars are scored from published research. Two are tracked without a score. | An independent estimate. WHOOP’s model, weights and cohort are not public, so the two ages are not interchangeable. |
| Community, Advanced Labs and premium services | Community has a private leaderboard for a single date and metric. Friends’ results are entered manually and stay in memory. Some lab records are available. | No WHOOP community, vendor lab service or associated hosted features. This review concerns a standard 5.0, with no assumption of MG features. |

### Screen and control audit against WHOOP 5.84.0

Compared on 1 January 2027 with live captures of WHOOP 5.84.0 on a 402 × 874 point iPhone, taken at the top of each screen and at each scroll stop. The captures are private and are not in this repository. Ryme was checked in widget tests at 320 × 568, 390 × 844, 402 × 874 and 430 × 932 points, at normal and doubled text size, and by eye from rendered Home, Health and More screens with made-up data. **It has not been compared side by side on the phone.**

“Match” means the same control in the same position doing the same job. It does not cover icons, artwork, motion or exact spacing.

| Screen and stop | Match | Different or missing |
| --- | --- | --- |
| Navigation bar | Four-tab pill (Home, Health, Community, More) with a separate round Coach button. Back history and safe areas are kept. | The bar sits on a solid strip. WHOOP’s floats over the page. Community is a local private board. |
| Home, top | Profile, flame, day picker and battery in the header. Three tappable rings, Insight card, Health and Stress Monitor side by side. | The Ryme logo sits above the rings. The flame counts workout days. |
| Home, scrolled | Compact Sleep, Recovery and Strain rings stay pinned once the large rings leave the screen. | Ring labels shorten at large text sizes. |
| Home, My Day | `+` menu, Daily Outlook pill, activities with both buttons, Tonight’s Sleep with bedtime, alarm and EDIT ALARM, seven-day journal strip with BEHAVIOR INSIGHTS. | A heart rate timeline card follows the journal. Past dates leave out the outlook, `+` and Tonight’s Sleep. |
| Home, My Dashboard | HRV, resting HR, steps, heart rate zones and strength time. Each row opens its detail. | No CUSTOMIZE button, 30-day average or trend arrow. |
| Health, top | HEALTH title, connection status, Ryme Age orb, Pace of Aging ruler, GO TO HEALTHSPAN. | The orb is Ryme’s own drawing. |
| Health, scrolled | Five-column Health Monitor, then the Stress preview with high-stress time and the day’s curve. | No weekday comparison and no live value on the preview. Rows for Health details and Fitness Age are added at the end. |
| Healthspan, top to end | Week switcher, method sheet, age and pace collapsing into a pinned bar, Sleep, Strain and Fitness groups, expandable pillar rows with both averages. Lean mass can be typed in. | VIEW TREND opens the nearest existing Ryme screen, which can cover a different range. |
| Sleep breakdown | Stages with restorative total, hours versus needed, consistency, efficiency with wake events, sleep stress, week chart. | No typical ranges, 30-day averages or optimal bed and wake lines, and no W / M / 6M switch on this page. |
| Recovery breakdown | Large ring, contributor card with arrows against the usual range, behavior insights, week chart in red, yellow and green. | Arrows compare with the personal range. WHOOP compares with the last 30 days. |
| Strain breakdown | Ring with target, zones, strength time and steps, week chart. Cardio strain and muscular load appear when sets were logged. | The target is hidden when lifting is included because it covers cardio only. No 30-day baselines. |
| Health Monitor detail | Live heart rate card today, then the vitals with their ranges and the same assessed count as Home. | The vitals are rows, where WHOOP uses a two-column grid. |
| Stress Monitor detail | Date switcher, gauge, full-day curve with shaded workouts, three-hour zoom, Low, Medium and High totals. | No typical-weekday bar and no percentage change pills. |
| Journal entry | Existing OpenStrap journal, reached from Home and More. | Layout and controls were not rebuilt to match WHOOP’s journal. |
| More | Healthspan, Connect WHOOP, Health details, training, sleep, alarm, data and device links. | Order and entries are Ryme’s own. |

**Inputs that are not available**

- WHOOP’s scoring code and calibration, its community, labs and challenges, and its wrist-motion muscular load.
- Typical sleep-stage ranges and 30-day averages are not computed by the current engines. The screens leave them out.
- When only some logged sets have a usable weight, the muscular load is the part that could be scored. The Strain page does not yet say that the total is partial, because the saved result does not carry that flag.
- In Vitals only mode, Home uses the original OpenStrap layout. Health keeps the vitals and leaves out the age, pace and stress scores.

**Order of precedence**

1. An imported day keeps its exported scores. No estimate is added to it.
2. A native Recovery always beats the WHOOP-history estimate. The estimate also needs a settled night for that same date.
3. The open models and personal corrections apply as before. When either one sets the Strain dial, muscular load is left off.
4. Turning off an estimate restores the original native dial exactly.

### What independent score research tells us

The [wearable5.0 score study](https://github.com/LeonardSEO/wearable5.0#rebuild-whoop-scores-with-your-own-data) describes a strong fit for individual score components. A [second wearer’s test](https://github.com/LeonardSEO/wearable5.0/issues/1) used 660 cycles and 387 workouts, with some heart rate from Apple Watch. In the project’s summary, an earlier model missed Recovery by 11.9 points, Sleep Performance by 4.3 and Day Strain by 1.48 on average before personal refitting. These are results for another model and dataset. No accuracy estimate for Ryme can be inferred from them. This review leaves the pinned OpenStrap analytics unchanged and adds a direct comparison with your data.

## Measure agreement on your iPhone

Open **More → Compare with WHOOP** or **Home → battery icon → Band check → Compare with WHOOP** in the native build and select an existing WHOOP ZIP or daily CSV files from Files. The check reads the export locally, cleans up its own extracted files and leaves history unchanged. It does not need a WHOOP login. The browser demo contains fictional data and cannot access the band.

- Testing scores calculated from the band requires overlapping past dates from a WHOOP export and independently computed local data. It skips today, dates without explicit band provenance, imported snapshots and pairs with a missing value. It cannot verify that every local day used the same physical device.
- Under **Original model and inputs**, each row shows equal pairs at dashboard precision, total pairs, average absolute difference and individual dates. The eight rows cover Recovery, Strain, Sleep dial, time asleep, sleep efficiency, resting HR, HRV and respiratory rate. A dash or missing comparison never counts as agreement.
- Check differences on ordinary nights, naps, travel dates and strength workouts. Inspect timing and missing records before interpreting score differences. Identical rounded values on a few dates cannot establish an identical algorithm.
- For existing historical imports, reimport the original export to populate newly supported fields. Measured days are protected. The importer cannot recover previously discarded fields without the source export.

### How the open models are tested

Ryme includes an optional implementation of the public [whoop-formulas estimates](https://github.com/majcheradam/whoop-formulas). These are independently developed estimates. WHOOP has not supplied its production code, training data or individual calibration. Any numerical match on a public example checks the implementation of that example only.

- **Band scores** uses local measurements to predict scores before comparing them with the export. The check looks at up to 180 recent past export dates, plus earlier local history for baselines. It excludes ambiguous records, mixed or missing device attribution, imported snapshots and incomplete local days. Where both wake times are available, a difference over four hours disqualifies the pair. A legacy single-device label cannot prove which physical strap supplied the data.
- **Export formulas** checks Sleep and Recovery using processed WHOOP inputs even without a local history. It tests the effect of using estimated Sleep in place of official Sleep. A strong result here can still coexist with a poor band result if, for example, Ryme measured a different overnight HRV.
- **Diagnostics** tests alternative sleep need, debt, schedule consistency and HRV weighting. The cycle and workout comparisons use reference start and end times to isolate timing errors. Include workouts.csv with daily files for workout checks. Those reference times never train a personal model.

**Sleep Performance.** A saturating curve combines time asleep relative to the prior evening’s need with efficiency and a consistency estimate. Ryme averages the overlap divided by the union for all six pairs of four local sleep windows. Missing or zero consistency leaves the estimate blank. The model has no measurement of WHOOP’s high-stress sleep percentage. A separate sleep-need experiment combines the upper quartile of prior sleep duration, estimated debt, an exertion adjustment and nap minutes.

**Recovery.** The model compares log HRV against seven-night and 30-night medians and uses variability, estimated sleep and consistency. It requires 30 previous HRV values. One diagnostic weights cleaned five-minute HRV windows more heavily in deep sleep and later in the night. These are hypotheses. The standard HRV record is preserved.

**Cycle Strain.** The estimate integrates intensity from minute-average heart rate relative to the mean of 28 prior resting heart rates and the stored maximum. A logarithmic curve maps the accumulated load to 0–21. The interval runs from one main sleep onset to the next. Coverage must reach 95% of minutes with no long gap. A minute containing a reading still may have missing seconds. Minute averages smooth short bursts, and logged strength duration cannot establish muscular load.

**Interpreting the comparison.** Tap any scored row to see dates, mean absolute error, signed bias, the 90th percentile of absolute errors and exact matches at display precision. Recovery also reports color agreement and red/green flips. Compare the original and alternative on their shared dates. The latest-30 switch filters each row separately. **Review summary** shows all eligible pairs for rows with at least five observations. Copying it is optional. It omits individual scores and dates.

### Personal models for the open scores

Each dial requires at least 90 distinct dates with an original reading, an independent estimate and a reference score. Ryme fits a bounded correction to the earliest dates, at least 45, and uses the next 15 to select a simple model or one with an extra local signal. The extra signal is the effect of HRV weighting for Recovery, the overnight stress index for Sleep or logged strength minutes for Strain. Each serves as a proxy.

The last 30 dates are reserved for a final test. The fit must lower mean absolute error by more than 10% versus **both** the standard and open models and preserve or improve both 90th-percentile errors. Recovery must match or improve both color counts and produce zero red-to-green or green-to-red reversals. These are engineering criteria. They provide no guarantee on subsequent days.

**Open scoring models** is off by default. Enable it to try the independent estimates without an export. **Apply validated models** saves only qualifying fits and replaces any prior set. A fit applies only after the last comparison date. Ineligible scores fall back to the open or standard model. The dashboard labels each estimate and shows the original score in detail. Saved history, targets, notifications and today’s ongoing Strain retain standard values. **Clear fitted models** removes the personal fits. Switching off open scoring restores standard dials and any previously enabled simple offsets.

### Optional personal correction

For each of the three dials, Ryme requires at least 28 distinct usable paired dates. It estimates a median difference from earlier dates. The most recent quarter, at least seven dates, is reserved for validation. A correction must reduce mean absolute error by more than 10%, improve at least two thirds of those held-out dates and leave the largest error no worse. Corrections exceeding 20% of the scale are rejected. In a synthetic test, a stable five-point difference qualified. A shift that reversed sign on later dates was rejected. No personal results were available.

**Use personal estimates** applies qualifying corrections to later local dashboard readings only. The screen identifies each adjusted value and shows the original. Today’s unfinished Strain is excluded. Imported values and the underlying calculations are unchanged. Charts, notifications, training targets and scorecards retain the saved values. Remove the correction at any time in **More → Compare with WHOOP**. A software change to the analytics version invalidates it. Historical agreement cannot guarantee future accuracy.

### What to verify with the phone and band

| Check | Evidence to look for |
| --- | --- |
| Pairing and live data | Compare the firmware shown with 50.44.1.0. Watch for fresh, changing pulse values. Absence of a live stress value can mean the band has supplied too few usable beat intervals. |
| Catch-up | Wear the band out of range, return and check history. Verify the missing interval in the heart-rate timeline. A current record alone can conceal gaps. |
| Overnight | Lock the iPhone and leave Ryme in the background overnight. Repeat across several nights. Confirm automatic reconnection, a complete timeline and overnight signals. Wait for enough nights before interpreting baseline-dependent scores. |
| Score agreement | Compare dates with overlapping exports before relying on the dials. Check workouts, travel and unusual nights separately. If scores drift after calibration, remove it. |
| Visual agreement | Compare the same date and display size against the installed WHOOP app. The public marketing screenshots do not cover every screen or gesture. |
| Service continuity | History recorded during an active subscription cannot predict future access. Keep an independent export. The app does not modify firmware or issue subscription credentials. |

## Checks performed

### Wave 3 review, 1 January 2027

- The pinned analytics library serializes absent Recovery as a dash. The integration test now uses that output and checks native takeover, ineligible nights and immediate removal of disabled estimates. Home reads the same masked stress results as the monitor. Sleep and strength colors follow the signed Healthspan curves.
- WHOOP sync binds the account in secure storage before writing any history, even if rollup later fails. Day deletion, merge restore and disconnect preserve that binding until a full reset. Malformed pages stop the import before cursor advancement. Sparse API records no longer acquire invented sleep values.
- Restore treats stress and seeds as rebuildable and WHOOP references as local only. All three are excluded from diagnostic slices. The reload guard follows CSV imports through the shared import path.
- The focused seed, integration and API run passed 70 tests. The standalone preview built with the pinned analytics implementation. Its web copy uses only the standing VO₂ module because the full pipeline includes integers the JavaScript compiler cannot represent. The generated demo package lives under `.dart_tool` so the app analyzer does not include these temporary copies. The web output remains at `build/rhythm_demo/build/web`.

### Initial parity build, 1 January 2027

- `tool/verify_rhythm.sh` reported no analysis issues and all 935 tests passed. It now covers every Rhythm, WHOOP and Ryme store test. Analysis of the whole repository was also clean.
- The stored-day replay matched its fixture in UTC, Asia/Kolkata and America/New_York, so saved OpenStrap calculations are unchanged.
- `test/rhythm_parity_integration_test.dart` follows made-up WHOOP history through a seeded Recovery to native takeover, and checks that turning each estimate off restores the native dial. It also drives the dark Home and Health tabs, back history, light theme, Vitals only mode and the sync at launch and resume.
- A run of the whole test suite stopped at its one-hour limit with more than 6,400 tests passed. Rerunning the affected files left 19 failures, including checks for the OpenStrap name, the original Home guides and timing. Wave 3 addressed the new table classification and import signal checks separately.
- No band, phone or real WHOOP account was used.

### First review, 26 December 2026

- Static analysis reported no issues in the changed Dart paths. All 484 targeted tests passed, including widget tests at 320, 390 and 430 logical pixels, synthetic 5.0 storage and pairing tests, historical import and readiness tests. The 50.44.1.0 test distinguished unchanged and advancing timestamps, released the live stream on exit and exercised an offline reconnect with a simulated band. The compact comparison result screen was also exercised at 320 pixels. The Linux test harness logged a missing secure-storage plugin in the optional Hue integration, which was outside this review.
- A loaded Linux run exposed a reconnect test closing SQLite before its background write finished and a crash in the SQLite worker during the Gen 5 migration test. The reconnect check now waits for its scheduled job. The migration check can use the same single-isolate driver as the replay. Both changes are confined to test code.
- The UTC synthetic Gen 5 replay matched the stored three-day fixture byte for byte with the inline SQLite test driver. This guards the saved OpenStrap calculations. It provides no measurement of WHOOP agreement. The harness required manual confirmation of its test nap.
- Fixed inputs checked the Sleep, Recovery, activity and cycle equations against independent numerical calculations. A 35-day temporary SQLite test read compressed band history and compared synthetic exports while leaving the stored day and workout list unchanged. Other tests cover missing minutes, above-target sleep, held-out errors, fit persistence and aggregate output. All 19 scoring tests also passed in Asia/Kolkata. A browser test verified the standalone CSV checker on synthetic rows with no network requests.
- A synthetic ZIP in English and French explicitly distinguishes 76% Sleep Performance, 82% hours versus need and 89.1% efficiency. The comparison test sees a six-point dial difference, excludes a WHOOP snapshot and checks that the band row is unchanged. These are test values only.
- The browser preview was built and inspected at 393 × 852. The sample [Home](dashboard.png), [Recovery](recovery.png), [Health Monitor](health.png), [Stress Monitor](stress.png) and [Score agreement](score-lab.png) captures use fictional data.
- The iPhone project declares Bluetooth background operation, Bluetooth and Health usage descriptions, HealthKit and a shared app group for the app, widget and Watch targets. These configuration checks cannot verify provisioning or iOS background behavior.
- No firmware or hardware test was performed. On the real iPhone, verify a changing pulse, advancing last-record time, history catch-up after separation, background reconnection and complete overnight readings on multiple nights. A test during active membership cannot establish access after expiration.
