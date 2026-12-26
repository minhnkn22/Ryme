# Rhythm for iPhone

Rhythm is a personal fork of [OpenStrap Edge](https://github.com/OpenStrap/edge/tree/f1bfd8dd88ab9babca7c787951ece4001fd91551), based on version 0.14.0+86. It runs on-device and is independent of WHOOP and OpenStrap. The app needs no WHOOP account or hosted backend for its own calculations. Actual data access depends on the band and its firmware.

[Read the WHOOP 5.0 firmware evidence and iPhone parity review](docs/rhythm/REVIEW.md). This build has no known way to load owner-written firmware on retail WHOOP hardware.

**Before cancelling anything**, export your WHOOP data and check the band. OpenStrap reports that some 5.0 firmware can connect but withhold readings, including reports about 50.43.1.0 and 50.43.2.0. Results for 50.44.1.0 are mixed. See [the report for this firmware](docs/rhythm/REVIEW.md). [Check the compatibility notes](https://github.com/OpenStrap/edge#whoop-firmware-compatibility). A successful test during membership cannot establish what the device will send after membership expires. Rhythm cannot issue membership tokens or change the band's restrictions.

<img src="docs/rhythm/dashboard.png" width="248" alt="Sample daily dashboard"> <img src="docs/rhythm/recovery.png" width="248" alt="Sample recovery breakdown"> <img src="docs/rhythm/stress.png" width="248" alt="Sample Stress Monitor">

These screenshots use fictional readings from the web demo. The iPhone entry point uses the local repository and never imports the demo.

## Check your band first

1. If you want to check compatibility before building, the [upstream TestFlight listing](https://testflight.apple.com/join/2BVSwq65) is for unmodified OpenStrap. Availability varies. The fork has its own storage. Make a local backup before changing apps.
2. Use one app at a time for Bluetooth. In Rhythm, pair your 5.0 through onboarding. Allow Bluetooth and complete any iOS pairing prompt. You can also import a WHOOP ZIP from Files. Keep that archive private.
3. Tap the battery or watch at the top right of Home to open **Band check**. The page requests live heart rate while visible and shows firmware, the last stored record and its age when the clock is reliable. If your paired device is offline, tap **Reconnect and check history**. Wear the band and check that the reading changes. A sample over 10 seconds old is withheld. Tap **Manage devices** for pairing and diagnostics.
4. Tap **Sync and check history** or pull down on Home. Confirm that the record time advances, leave the phone away from the band for a while, then reconnect and check that history fills in. Check a full night the following morning. If the endpoint stays stuck, do not rely on the app for continuous tracking.
5. New users can see blank scores while a baseline forms. This is different from a missing stream. Check the record time before interpreting a blank score.

## Build for iPhone

The source archive contains the Flutter project. There is no pre-signed app. Use Flutter **3.41.6** with its bundled Dart, CocoaPods, Xcode with the required iOS and watchOS SDKs, and a physical iPhone. Upstream builds with Xcode 27.1 or newer. Run commands from the extracted directory.

**Direct install on a Mac** uses a signing team with access to App Groups and HealthKit. In Xcode, sign into your account. Use your own unique bundle identifier and team, register the app group and link your phone. Use Developer Mode on the phone if prompted.

```sh
flutter doctor -v
flutter devices
TEAM_ID=YOURTEAMID BUNDLE_ID=com.yourname.rhythm DEVICE_ID=YOUR_IPHONE_ID bash tool/iphone.sh install
```

The script creates an ignored local signing file when none exists. To configure signing manually open ios/Runner.xcworkspace after dependency setup. Use the same team for Runner, the widget and Watch targets. The group is group.YOUR_BUNDLE_ID. The widget suffix is .OpenStrapWidget and the Watch suffix is .watchkitapp. The public defaults are placeholders. No Firebase project, API keys or .env file are required.

**Unsigned archive** on a Mac runs with `bash tool/iphone.sh archive`. Alternatively, run the manual **Rhythm iPhone archive** workflow in your own GitHub repository with a compatible macOS runner. It uploads a private workflow artifact when run in a private repository. Check runner availability and billing before use. The script writes build/ios/Rhythm-unsigned.ipa. It omits the Watch companion from the archive and does not sign it. An IPA must be signed before installation. Personal Team provisioning is short-lived and capabilities including App Groups or HealthKit may be unavailable. See [Apple's account limits](https://developer.apple.com/help/account/basics/about-your-developer-account/).

## Using Rhythm

The default dark dashboard is in English. Tap the center date to jump to a recorded day, or the side arrows to move between days. Each dial opens a breakdown. Swipe between Sleep, Recovery and Strain. Tap a bar in the weekly chart to inspect that date. Sleep includes bedtimes, wake times and stage totals when available. A saved workout opens its detail screen. The bottom link on the breakdown drills into the underlying trend, stages or zones. The plus menu starts or logs workouts, opens your journal and sets alarms. Daily Outlook links to the original advanced dashboard. The bar shows Home, Health, Community and More, with a separate Coach button. More opens the sleep planner, workouts, alarms, journal, insights, breathing exercises, profile, band check, score comparison and data settings. Community compares a daily result with friends by manual scorecard. Results you enter for friends are temporary. Only copy information you intend to share. Light mode and Vitals only keep the original home layout.

The base app supports Apple Health, data backup and import, journal correlations and workouts. Optional coach integrations may transmit data or cost money if enabled. See [privacy details](PRIVACY.md) before enabling any integrations. Use a local model or leave Coach unconfigured if you want to avoid API charges. The new dashboard and band check add no network requests.

### Compare real days

Go to **More → Compare with WHOOP** or open **Band check** from the Home battery icon and tap **Compare with WHOOP**. Choose a WHOOP data ZIP or daily CSVs. This read-only comparison runs on the phone. It pairs eight metrics by past date, excludes imported or unknown-source days from local results and shows equality at dashboard precision plus mean absolute differences. Tap a row to inspect dates. Overlapping measurements are required. A WHOOP export alone contains no independent Rhythm scores.

**Score agreement** has three views.

- **Band scores** compares local predictions against the export. For each dial, tap to see the error on the same dates for the original and open models. Check how often Recovery falls in the same color band and look for red-to-green reversals.
- **Export formulas** tests published formulas using WHOOP’s own processed inputs. No local history is needed. The standalone [offline checker](docs/rhythm/Rhythm-Score-Check.html) also runs this check for an English physiological_cycles.csv. Open the downloaded HTML locally in a browser with JavaScript enabled.
- **Diagnostics** compares sleep schedule, sleep need, HRV weighting and cardiovascular effort. Include workouts.csv alongside the daily files or select the original ZIP to compare workouts on WHOOP’s time intervals.

**Review summary** previews aggregate errors. It omits dates and individual scores. Nothing goes on the clipboard until you tap **Copy summary**.

**Open scoring models** is off by default. It works without an export. Enable it for labeled alternative estimates on Home as history becomes available. Sleep uses four nights and a prior target. Recovery needs 30 prior HRV readings. Strain needs 28 resting heart rates, adequate minute-level coverage and a completed sleep-to-sleep cycle. Missing inputs leave the original dial in place. Today's live Strain and all saved values keep the standard calculations.

**Apply validated models** appears for a dial only if at least 90 independently scored dates are available and the personal fit passes a chronological test. A fit affects dates after its evaluation period. Use **Clear fitted models** to delete fits or switch off **Open scoring models** to pause them. See the [validation method and limitations](docs/rhythm/REVIEW.md#how-the-open-models-are-tested).

**Optional personal estimates** are a simpler option when open scoring is off. They require at least 28 distinct usable past dates per dial. Rhythm tests a median correction on later dates excluded from fitting. It only offers an adjustment if the average absolute difference falls by more than 10%, at least two thirds of those dates improve and the worst miss does not increase. Review the error before and after. Tap **Use personal estimates** to enable it, or **Remove personal calibration** to go back. The change affects later local dashboard values only. Strain adjusts after the day ends. The detail shows the original score. The history chart, scorecards, Coach, exports, notifications and training targets continue using the original values. Performance on future nights may differ.

To keep the historical values in the app, use the separate data import flow. Reimport the source archive for days imported before this update. The importer preserves locally measured days and labels imported scores on the Rhythm dials.

## How the standard scores work

The app keeps the existing [protocol package](https://github.com/OpenStrap/protocol/tree/32b5604cba7295aecb643c2d1105d50f0f89b8a6) and [analytics package](https://github.com/OpenStrap/analytics/tree/4011a04b7d94e563f3143d8c5adf99896443f4e9) pinned by commit. The derivation pipeline in lib/compute/onehz_pipeline.dart uses local, versioned results. These estimates are not validated equivalents of WHOOP's proprietary scores.

| Display | Meaning |
| --- | --- |
| Sleep | Imported days use exported Sleep Performance when supplied. Local scores show time asleep divided by learned sleep need. The ring stops at one full turn. Without a target the number shows hours and minutes. WHOOP's [multi-factor Sleep Performance](https://support.whoop.com/s/article/WHOOP-Sleep?language=en_US) also considers consistency, efficiency and sleep stress. |
| Recovery | OpenStrap's 0–100 readiness composite. Eligible inputs include log RMSSD, overnight resting heart rate, respiration and settled temperature. The pinned model requires a 14-night baseline per qualifying signal, at least two inputs and sufficient combined weight. The Rhythm dial uses WHOOP’s published color bands. Upstream notifications and full analytics screens keep their original thresholds. |
| Strain | Accumulated training impulse above quiet baseline, logarithmically mapped onto 0–21. Day strain accumulates nonlinearly. Strength minutes reflect overlapping logged strength workouts counted once. They do not reproduce muscular load. |
| Health monitor | Shows HRV, resting heart rate, respiration, blood oxygen percentage and skin temperature when available. The count describes coverage. A temperature change is labeled separately from an exported absolute reading. |
| Stress monitor | The 0–3 estimate uses five-minute windows of beat intervals and OpenStrap’s Baevsky index mapping. Open the monitor to load retained intervals, scrub through a day, zoom to three hours or start a breathing session. Live readings need several minutes of clean RR intervals in the foreground. Some firmware may supply only heart rate. The separate overnight index remains on its 0–100 scale. |

The new screens cover the daily dashboard, three dial breakdowns, monitor summaries, day navigation and band check. Additional screens are inherited from OpenStrap. This does not include WHOOP's subscription services, social network, lab services or a matching Healthspan model. Wrist estimates are for fitness use only.

## Development

```sh
flutter pub get
bash tool/verify_rhythm.sh
bash tool/preview.sh
python3 -m http.server 3000 --directory build/rhythm_demo/build/web
```

For the Linux checks below, the single-isolate SQLite driver is opt-in. It avoids an intermittent crash in the Cloud runner’s SQLite worker during the database migration test and the synthetic record replay. It changes neither the app driver nor the expected outputs. The 5.0 replay matched the unchanged UTC fixture. The test harness also logged unavailable automatic nap logging. It explicitly confirms its test nap. This check does not establish real-device sync, automatic nap logging or agreement with WHOOP.

```sh
TZ=UTC RHYTHM_SQLITE_INLINE=1 bash tool/verify_rhythm.sh
TZ=UTC RHYTHM_SQLITE_INLINE=1 flutter test --timeout 12m test/whoop_freeze_golden_test.dart --plain-name 'gen5 freeze'
```

The demo runs in a separate package with a fictional week and a 70-day example under More → Compare with WHOOP. It cannot connect to a band or read exports. Journal notes live in memory until reload. Native-only controls show explanations. For upstream developer notes see [UPSTREAM.md](UPSTREAM.md). Upstream documentation, support links, download badges and release automation refer to the original project.

Rhythm changes are licensed under the [GNU AGPL v3](LICENSE). See [NOTICE](NOTICE), [NOTICE.md](NOTICE.md) and [TRADEMARKS.md](TRADEMARKS.md). Preserve notices and provide corresponding source when distributing as required by the license.
