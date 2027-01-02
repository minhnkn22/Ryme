#!/usr/bin/env bash
# Run after flutter pub get. These checks do not require a physical band.
set -euo pipefail
cd "$(dirname "$0")/.."
dart analyze \
  lib/rhythm lib/import/whoop_import.dart lib/main.dart \
  lib/compute/stress_windows.dart \
  lib/compute/derivation_engine.dart \
  lib/state/app_state.dart \
  lib/data/local_repository_impl.dart \
  lib/ui2/screens/home_screen.dart \
  lib/ui2/screens/workout_screen.dart \
  lib/ui2/app_shell.dart \
  lib/app.dart \
  lib/data/db.dart \
  lib/data/db_ryme.dart \
  lib/data/backup_extras.dart \
  lib/integrations/whoop_api.dart \
  lib/integrations/oauth_loopback.dart \
  lib/state/derive_coordinator.dart \
  lib/state/prefs.dart \
  lib/ui2/activity/strength_log_rows.dart \
  lib/ui2/activity/summary.dart \
  tool/demo.dart \
  test/rhythm_*_test.dart \
  test/rhythm_test.dart \
  test/ryme_store_test.dart \
  test/whoop_api_test.dart \
  test/whoop_api_import_test.dart \
  test/whoop_import_journal_zones_test.dart \
  test/oauth_loopback_port_test.dart \
  test/readiness_baseline_pollution_test.dart \
  test/band_firmware_display_test.dart
flutter --no-version-check test --no-pub -j 3 --reporter expanded \
  test/rhythm_*_test.dart \
  test/rhythm_test.dart \
  test/ryme_store_test.dart \
  test/whoop_api_test.dart \
  test/whoop_api_import_test.dart \
  test/whoop_import_journal_zones_test.dart \
  test/oauth_loopback_port_test.dart \
  test/readiness_baseline_pollution_test.dart \
  test/gen5_decoded_onehz_persistence_test.dart \
  test/gen5_sample_fields_test.dart \
  test/gen5_pairing_filter_test.dart \
  test/gen5_wiring_test.dart \
  test/gen5_sample_mapping_test.dart \
  test/readiness_freeze_test.dart \
  test/readiness_saturation_test.dart \
  test/readiness_flash_test.dart \
  test/sleep_ring_model_test.dart \
  test/live_strain_convergence_test.dart \
  test/whoop_import_zip_test.dart \
  test/ui2_contrast_test.dart \
  test/whoop_firmware_warning_test.dart \
  test/whoop_import_rawdays_fail_test.dart \
  test/whoop_import_timezone_test.dart \
  test/whoop_reimport_edits_test.dart \
  test/home_sleep_ring_widget_test.dart \
  test/reconnect_supervisor_test.dart \
  test/app_state_sync_reconnect_test.dart \
  test/band_firmware_display_test.dart \
  test/app_shell_back_test.dart \
  test/live_stream_controller_test.dart \
  test/stress_score_floor_test.dart \
  test/live_hr_view_owner_test.dart \
  test/ui2_workout_first_load_test.dart \
  test/ui2_workout_history_layout_test.dart
