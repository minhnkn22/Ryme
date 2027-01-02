// Locked English user-facing strings and formatters for the WHOOP Developer
// API connection panel (Slice E2 -> consumed verbatim by U1).
//
// Plain English only: always "Recovery" (never internal score names), no
// statistical or physiological jargon.

class WhoopCopy {
  WhoopCopy._();

  // ── Screen header & overview ──────────────────────────────────────────────
  static const screenTitle = 'Connect WHOOP';
  static const screenSubtitle =
      'Download your WHOOP Recovery, sleep, strain and workouts directly onto '
      'this phone using your own WHOOP developer app.';
  static const privacyNote =
      'Ryme never uploads your health data to WHOOP or to any Ryme server. '
      'Your credentials and sign-in tokens stay in this device’s secure '
      'storage and are left out of backups.';

  // ── Connection status badges & descriptions ───────────────────────────────
  static const statusNotConfigured = 'Not set up';
  static const statusConfigured = 'Ready to connect';
  static const statusConnected = 'Connected';
  static const statusReconnectNeeded = 'Reconnect needed';
  static const statusSyncing = 'Syncing';

  static const connectedSummary =
      'New WHOOP history syncs automatically at most once every 6 hours while '
      'Ryme is open. Your band’s own recorded days always stay untouched.';
  static const reconnectBannerTitle = 'WHOOP connection expired';
  static const reconnectBannerBody =
      'Automatic sync is paused until you reconnect. History already imported '
      'stays on this device.';

  // ── Setup instructions (bring-your-own developer app) ─────────────────────
  static const setupHeading = 'Setup steps';
  static const setupStep1Title = '1. Create a personal WHOOP app';
  static const setupStep1Body =
      'Open the WHOOP Developer Dashboard and register an app for your own '
      'account.';
  static const setupStep2Title = '2. Add the exact callback URL';
  static const setupStep2Body =
      'Paste this local callback URL into your WHOOP app’s Redirect URLs '
      'field.';
  static const setupStep3Title = '3. Enter your Client ID and Secret';
  static const setupStep3Body =
      'Copy both values from the dashboard into the fields below. They stay '
      'in secure storage on this device.';
  static const setupStep4Title = '4. Sign in with WHOOP';
  static const setupStep4Body =
      'Tap Connect WHOOP to approve read-only access in the in-app browser.';

  static const openDeveloperDashboard = 'Open WHOOP Developer Dashboard';
  static const developerDashboardUrl = 'https://developer-dashboard.whoop.com';

  // ── Credential & callback form ────────────────────────────────────────────
  static const callbackUrlLabel = 'Callback URL';
  static const copyCallbackAction = 'Copy';
  static const callbackCopied = 'Callback URL copied.';
  static const customCallbackToggle = 'Use a custom local callback URL';
  static const customCallbackLabel = 'Custom local callback URL';
  static const customCallbackHint = 'http://localhost:8719/whoop/callback';
  static const customCallbackHelp =
      'Must use http://localhost or http://127.0.0.1 with an explicit port '
      '(1–65535) and path. Remote addresses are not allowed.';
  static const resetCallbackAction = 'Use default URL';

  static const clientIdLabel = 'Client ID';
  static const clientIdHint = 'Paste your WHOOP Client ID';
  static const clientSecretLabel = 'Client Secret';
  static const clientSecretHint = 'Paste your WHOOP Client Secret';
  static const showSecretLabel = 'Show secret';
  static const hideSecretLabel = 'Hide secret';
  static const saveCredentialsAction = 'Save app details';
  static const editCredentialsAction = 'Edit app details';
  static const credentialsSaved = 'App details saved in secure storage.';

  // ── Actions ───────────────────────────────────────────────────────────────
  static const connectAction = 'Connect WHOOP';
  static const reconnectAction = 'Reconnect WHOOP';
  static const cancelSignInAction = 'Cancel sign-in';
  static const waitingForBrowser = 'Waiting for WHOOP sign-in in browser…';

  static const syncNowAction = 'Sync now';
  static const importOlderAction = 'Import older history (180 days)';
  static const importZipFallbackAction = 'Import WHOOP ZIP export instead';
  static const importZipFallbackNote =
      'Prefer not to register an app? You can always import a WHOOP "My Data" '
      'ZIP export offline.';

  static const disconnectAction = 'Disconnect WHOOP';
  static const disconnectDialogTitle = 'Disconnect WHOOP?';
  static const disconnectDialogBody =
      'Ryme will ask WHOOP to revoke access and remove your saved credentials '
      'and tokens from this device. Days and workouts already imported will '
      'stay on your phone.';
  static const disconnectConfirmAction = 'Disconnect';
  static const disconnectCancelAction = 'Keep connected';
  static const disconnectedMessage =
      'Disconnected from WHOOP. Already-imported history was kept.';

  // ── Recovery seed toggle shown on the WHOOP connection screen ─────────────
  static const seedToggleTitle = 'Use WHOOP history for early Recovery';
  static const seedToggleSubtitle =
      'Shows a labelled Recovery estimate during your first 14 recorded nights '
      'until your band has enough nights of its own.';

  // ── Scopes & transparency ─────────────────────────────────────────────────
  static const scopesHeading = 'Permissions requested';
  static const scopesBody =
      'Read Recovery, cycles, sleep and workouts, plus offline refresh access. '
      'Write access is never requested.';

  // ── Error messages ────────────────────────────────────────────────────────
  static const errSaveClient =
      'Could not save your WHOOP credentials on this device. Try again.';
  static const errSyncFailed =
      'Could not finish syncing your WHOOP history. Try again.';
  static const errImportFailed =
      'Could not import your WHOOP export. Check the file and try again.';
  static const errIncompletePage =
      'WHOOP returned incomplete history. Try syncing again.';
  static const errMissingClient =
      'Enter both your WHOOP Client ID and Client Secret first.';
  static const errNotConfigured =
      'Save your WHOOP Client ID and Client Secret before connecting.';
  static const errNotConnected = 'Connect your WHOOP account before syncing.';
  static const errInvalidRedirectUri =
      'Callback URL must be http://localhost:<port>/<path> or '
      'http://127.0.0.1:<port>/<path> with a port from 1 to 65535 and no '
      'query or fragment.';
  static const errSignInCancelled = 'WHOOP sign-in was cancelled.';
  static const errSignInTimedOut = 'WHOOP sign-in timed out. Try again.';
  static const errBrowserFailed = 'Could not open the in-app browser.';
  static const errTokenExchangeFailed =
      'WHOOP did not complete sign-in. Check your Client ID, Client Secret '
      'and callback URL, then try again.';
  static const errAuthExpired =
      'Your WHOOP connection expired. Reconnect to resume syncing — already-'
      'imported history is still saved.';
  static const errRateLimited =
      'WHOOP rate limit reached. Wait a moment and try again.';
  static const errNetworkTimeout =
      'WHOOP did not answer in time. Check your connection and try again.';
  static const errRepeatingPagination =
      'WHOOP returned a repeating page while syncing. Try again in a moment.';
  static const errMultipleAccounts =
      'WHOOP returned records for more than one account. Sync stopped to '
      'avoid mixing histories.';
  static const errAccountMismatch =
      'This WHOOP account does not match the history already synced on this '
      'device. Reset app data before connecting a different WHOOP account.';
  static const errDisconnectedMidSync =
      'WHOOP was disconnected before sync finished.';
  static const errResetMidSync =
      'Sync stopped because app data was reset.';
  static const errStoreChangedMidSync =
      'Sync stopped because local app data changed.';
  static const errRevokeFailed =
      'Signed out on this device, but WHOOP could not be reached to revoke '
      'access. You can revoke the app from your WHOOP account settings.';
  static const errLocalClearFailed =
      'Signed out of the active session, but secure storage could not remove '
      'the saved WHOOP credentials. Try disconnecting again.';
  static const errFinalizePartial =
      'WHOOP data was saved, but finishing the summary refresh failed. Your '
      'next sync will retry.';
  static const errNoOlderCursor =
      'Sync recent history once before importing older 180-day windows.';

  static const neverSynced = 'Never synced';

  // ── Formatters ────────────────────────────────────────────────────────────

  /// Formats [lastSync] relative to [now] (or `DateTime.now()`).
  static String lastSyncText(DateTime? lastSync, {DateTime? now}) {
    if (lastSync == null) return neverSynced;
    final ref = now ?? DateTime.now();
    final diff = ref.difference(lastSync);
    if (diff.isNegative || diff.inMinutes < 1) {
      return 'Last synced just now';
    }
    if (diff.inHours < 1) {
      return 'Last synced ${diff.inMinutes}m ago';
    }
    if (diff.inHours < 24) {
      return 'Last synced ${diff.inHours}h ago';
    }
    final local = lastSync.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'Last synced ${local.year.toString().padLeft(4, '0')}-'
        '${two(local.month)}-${two(local.day)}';
  }

  /// Plain-English summary of a finished WHOOP sync batch.
  static String syncResultText({
    required int days,
    required int workouts,
    int skippedExistingDays = 0,
  }) {
    if (days == 0 && workouts == 0 && skippedExistingDays == 0) {
      return 'Already up to date.';
    }
    final parts = <String>[];
    if (days > 0) parts.add('$days ${days == 1 ? 'day' : 'days'}');
    if (workouts > 0) {
      parts.add('$workouts ${workouts == 1 ? 'workout' : 'workouts'}');
    }
    final imported = parts.isEmpty ? 'No new rows added' : 'Imported ${parts.join(' and ')}';
    if (skippedExistingDays <= 0) return '$imported.';
    final keptWord = skippedExistingDays == 1 ? 'day' : 'days';
    return '$imported. Kept $skippedExistingDays recorded $keptWord unchanged.';
  }

  /// Live progress line while days are being written.
  static String syncProgressText(int daysDone) =>
      'Importing WHOOP history ($daysDone ${daysDone == 1 ? 'day' : 'days'})…';

  /// Error when the configured loopback port is already bound.
  static String portBusyError(int port) =>
      'Local callback port $port is already in use. Close the app using it or '
      'pick a different port.';

  /// Generic non-2xx HTTP error message without leaking response bodies.
  static String httpError(int statusCode) =>
      'WHOOP returned an error (HTTP $statusCode). Try again in a moment.';

  /// All static copy constants, exposed so jargon-guard tests can audit them.
  static const List<String> allStrings = <String>[
    screenTitle,
    screenSubtitle,
    privacyNote,
    statusNotConfigured,
    statusConfigured,
    statusConnected,
    statusReconnectNeeded,
    statusSyncing,
    connectedSummary,
    reconnectBannerTitle,
    reconnectBannerBody,
    setupHeading,
    setupStep1Title,
    setupStep1Body,
    setupStep2Title,
    setupStep2Body,
    setupStep3Title,
    setupStep3Body,
    setupStep4Title,
    setupStep4Body,
    openDeveloperDashboard,
    callbackUrlLabel,
    copyCallbackAction,
    callbackCopied,
    customCallbackToggle,
    customCallbackLabel,
    customCallbackHint,
    customCallbackHelp,
    resetCallbackAction,
    clientIdLabel,
    clientIdHint,
    clientSecretLabel,
    clientSecretHint,
    showSecretLabel,
    hideSecretLabel,
    saveCredentialsAction,
    editCredentialsAction,
    credentialsSaved,
    connectAction,
    reconnectAction,
    cancelSignInAction,
    waitingForBrowser,
    syncNowAction,
    importOlderAction,
    importZipFallbackAction,
    importZipFallbackNote,
    disconnectAction,
    disconnectDialogTitle,
    disconnectDialogBody,
    disconnectConfirmAction,
    disconnectCancelAction,
    disconnectedMessage,
    seedToggleTitle,
    seedToggleSubtitle,
    scopesHeading,
    scopesBody,
    errSaveClient,
    errSyncFailed,
    errImportFailed,
    errIncompletePage,
    errMissingClient,
    errNotConfigured,
    errNotConnected,
    errInvalidRedirectUri,
    errSignInCancelled,
    errSignInTimedOut,
    errBrowserFailed,
    errTokenExchangeFailed,
    errAuthExpired,
    errRateLimited,
    errNetworkTimeout,
    errRepeatingPagination,
    errMultipleAccounts,
    errAccountMismatch,
    errDisconnectedMidSync,
    errResetMidSync,
    errStoreChangedMidSync,
    errRevokeFailed,
    errLocalClearFailed,
    errFinalizePartial,
    errNoOlderCursor,
    neverSynced,
  ];
}
