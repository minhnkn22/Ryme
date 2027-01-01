# Ryme WHOOP Parity — Programme Backlog

Owner request (2027-01-01): *"i basically want to get to parity with Whoop. And is it possible to automatically import history too or do I still need to wear the band for another 14 nights to caliberate?"* → *"all"* + *"UI UX too - if needed, drive my phone and use my Whoop app on it to map out exactly 1:1 the UI UX, page structure, control etc."*

> States: `not started` · `planning` · `in progress` · `built-not-live` · `partly built` · `live` · `parked` · `declined`
> A row closes ONLY when verified **live** on the installed iPhone app with evidence, or explicitly declined with reason.

| ID | Outcome / Slice | Priority | State | Waits On | Evidence / Notes |
|---|---|---|---|---|---|
| P0-PLAN | Full WHOOP parity architecture & reuse plan (Fable → Astra 1-pass review-and-fix) | P0 | `built-not-live` | Ship of outcomes | Plan approved (`VERDICT: PLAN READY`) at gitignored `docs/internal/whoop-parity-plan.md` |
| P0-UX-MAP | 1:1 UI/UX parity audit & visual map from live WHOOP 5.84.0 iPhone app | P0 | `partly built` | Wave 2a/2b Opus UI builds | Live captures + `UX_BLUEPRINT.md` complete in gitignored `docs/internal/whoop-ux-audit/`; feeds U1–U5 and W |
| P0-E0 | Wave 0 storage/state seams (`db_ryme.dart`, `RymeWriteGuard`, `app_state.dart`, `prefs.dart`, `parity_copy.dart`) | P0 | `in progress` | E0 Neon worktree | Unblocks E1–E4 |
| P1-SEED | Day-1 Recovery calibration via provisional baseline seeding from WHOOP export (`RMSSD`/`RHR`/`Resp`, smoothly replaced over 14 native nights, badged transparently) | P0 | `not started` | P0-E0 | Wave 1 (`E1`) + Wave 2a (`U1`) + Wave 2b (`W`) |
| P1-OAUTH | Automatic WHOOP history import via WHOOP Developer API v2 (`cycles`/`recovery`/`sleep`/`workouts`), reusing `oauth_loopback.dart` + `PRIVACY.md` disclosure | P0 | `not started` | P0-E0 | Wave 1 (`E2`, fixture-verified) + Wave 2a (`U1`); live device OAuth sign-in verified in Wave 3 with owner app credentials |
| P2-HEALTHSPAN | Healthspan / Longevity tab: Physiological Age + 30-day Pace of Aging (**`-1.0x` to `3.0x`** ruler matching WHOOP 5.84.0) + 9-pillar breakdown (`Sleep`/`Strain`/`Fitness`) with honest abstention & verified citations | P0 | `not started` | P0-E0 | Wave 1 (`E3`) + Wave 2a (`U2`) + Wave 2b (`W`) |
| P2-STRESS | Automatic foreground Stress Monitor (`0–3` 5-min slot cache on sync/open, workout & motion masking, Low/Med/High durations & scrubbing; headless catch-up deferred) | P1 | `not started` | P0-E0 | Wave 1 (`E4`) + Wave 2a (`U3`) + Wave 2b (`W`) |
| P2-SLEEP-JOURNAL | Ryme Sleep breakdown (5 WHOOP sections + Sleep Coach) & Journal Impact cards (`+X% Recovery`, `-Y% Sleep`) backed by BH-corrected `getJournalInsights` | P1 | `in progress` | E5 Neon worktree | Wave 1 (`E5`) running in parallel with E0; Wave 2a (`U4`) + Wave 2b (`W`) |
| P2-STRENGTH | Strength Trainer muscular load model blended into Day Strain in load space (reusing `lib/ui2/activity/` strength logger, `strength_set`, routines & 185 SVGs) | P1 | `in progress` | E6 Neon worktree | Wave 1 (`E6`) running in parallel with E0; Wave 2a (`U5`) + Wave 2b (`W`) |
| P3-SHIP | Batched Astra 1-pass cross-family review-and-fix, full verification (`verify_rhythm.sh`, freeze golden), signed Ad Hoc IPA & live on-device verification on NM iPhone 16 Pro | P0 | `not started` | Waves 0–2b | Moves rows to `live` only after verified on-device evidence |
