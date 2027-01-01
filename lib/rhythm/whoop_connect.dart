// WHOOP Developer API connection screen and reusable status panel (Slice U1).
//
// Standalone: W routes to [WhoopConnectScreen] from More and may mount
// [WhoopConnectionPanel] wherever a compact connection status is needed. The
// layout follows the Ryme dark shell used by the captured WHOOP 5.84.0 More
// and Recovery screens (centered micro header, slate cards, pill buttons).
// There is no capture of a WHOOP developer-connection screen, so the form
// itself follows the adjacent card/pill patterns (recorded evidence gap).
//
// Every user-facing string comes verbatim from `whoop_copy.dart` (E2) or
// `seed_copy.dart` (E1). The API, in-app browser opener, sync runner, ZIP
// importer and seed writer are all injected so tests need no network,
// credentials or platform channels. The secret is obscured by default, never
// prefilled and cleared from memory after a successful save.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../import/whoop_import.dart'
    show WhoopImportResult, WhoopPartialImportException;
import '../integrations/whoop_api.dart';
import '../state/app_state.dart';
import 'day.dart' show amber, green, ice, red;
import 'face.dart' show body, curve, micro, sheet, sky, subtle, tile, white;
import 'seed.dart' show SeedStore;
import 'seed_copy.dart' show kSeedToggleSaveFailed;
import 'seed_view.dart' show SeedToggle;
import 'whoop_copy.dart';

/// Opens a URL (the WHOOP sign-in page or the developer dashboard). Must
/// resolve `true` once the page is showing. Defaults to the in-app browser.
typedef WhoopUrlOpener = Future<bool> Function(Uri uri);

/// Runs one WHOOP sync. [onProgress] may be called with the number of days
/// written so far. Defaults to `WhoopApi.sync(context.read<AppState>())`.
typedef WhoopSyncRunner =
    Future<WhoopImportResult> Function({
      required bool older,
      void Function(int days)? onProgress,
    });

// ── Local palette (Ryme dark, UX_BLUEPRINT §0) ──────────────────────────────
const _card = Color(0xff181e24);
const _hairline = Color(0xff263038);
const _field = Color(0xff11171b);
const _soft = Color(0xffe0e5e9);
const _mono = TextStyle(
  fontFamily: 'monospace',
  fontFamilyFallback: ['Menlo', 'Courier'],
  fontSize: 13.5,
  height: 1.35,
  color: _soft,
);

enum _SyncKind { recent, older }

/// Status label for [api] from the locked E2 badge strings.
String whoopStatusLabel(WhoopApi api, {bool syncing = false}) {
  if (api.authFailed) return WhoopCopy.statusReconnectNeeded;
  if (api.syncing || syncing) return WhoopCopy.statusSyncing;
  if (api.connected) return WhoopCopy.statusConnected;
  if (api.configured) return WhoopCopy.statusConfigured;
  return WhoopCopy.statusNotConfigured;
}

Color _statusColor(WhoopApi api, {bool syncing = false}) {
  if (api.authFailed) return amber;
  if (api.syncing || syncing) return ice;
  if (api.connected) return green;
  if (api.configured) return ice;
  return subtle;
}

/// Compact dark card summarising the WHOOP connection (status pill and last
/// sync). Tapping it calls [onOpen], typically pushing [WhoopConnectScreen].
class WhoopConnectionPanel extends StatelessWidget {
  final WhoopApi? api;
  final VoidCallback? onOpen;
  final DateTime Function()? now;

  const WhoopConnectionPanel({super.key, this.api, this.onOpen, this.now});

  @override
  Widget build(BuildContext context) {
    final a = api ?? WhoopApi.instance;
    return ListenableBuilder(
      listenable: a,
      builder: (context, _) => Material(
        color: _card,
        shape: const RoundedRectangleBorder(
          borderRadius: curve,
          side: BorderSide(color: _hairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
            child: Row(
              children: [
                const Icon(LucideIcons.link2, color: _soft, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        WhoopCopy.screenTitle,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: white,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _StatusPill(
                            label: whoopStatusLabel(a),
                            color: _statusColor(a),
                          ),
                          if (a.connected)
                            Text(
                              WhoopCopy.lastSyncText(
                                a.lastSync,
                                now: now?.call(),
                              ),
                              style: const TextStyle(
                                fontSize: 13,
                                color: subtle,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (onOpen != null)
                  const Icon(LucideIcons.chevronRight, color: subtle),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Full-screen WHOOP Developer API connection flow: bring-your-own app setup,
/// exact callback URL (copyable, with an optional validated loopback
/// override), Client ID and obscured Client Secret, connect / cancel sign-in,
/// sync progress, last sync, older-history import, reconnect banner, seeded
/// Recovery switch and a confirmed disconnect.
class WhoopConnectScreen extends StatefulWidget {
  final WhoopApi? api;
  final WhoopUrlOpener? openUrl;
  final WhoopSyncRunner? onSync;
  final Future<void> Function()? onImportZip;

  /// Initial seeded-Recovery switch state. `null` reads [SeedStore.enabled].
  final bool? seedEnabled;

  /// Seeded-Recovery writer. `null` uses [SeedStore.setEnabled].
  final SeedToggle? onSeedToggle;

  /// Called after the seeded-Recovery switch was saved successfully.
  final ValueChanged<bool>? onSeedChanged;

  /// Hides the seeded-Recovery switch (for hosts that show it elsewhere).
  final bool showSeedToggle;

  /// Reads saved WHOOP state from secure storage when the screen opens.
  final bool loadOnOpen;

  /// Starts the first sync right after a successful sign-in.
  final bool syncAfterConnect;

  final DateTime Function()? now;

  const WhoopConnectScreen({
    super.key,
    this.api,
    this.openUrl,
    this.onSync,
    this.onImportZip,
    this.seedEnabled,
    this.onSeedToggle,
    this.onSeedChanged,
    this.showSeedToggle = true,
    this.loadOnOpen = true,
    this.syncAfterConnect = true,
    this.now,
  });

  @override
  State<WhoopConnectScreen> createState() => _WhoopConnectScreenState();
}

class _WhoopConnectScreenState extends State<WhoopConnectScreen> {
  late final WhoopApi _api = widget.api ?? WhoopApi.instance;

  final _idCtl = TextEditingController();
  final _secretCtl = TextEditingController();
  final _customCtl = TextEditingController();

  bool _obscure = true;
  bool _customOn = false;
  bool _editing = false;
  String? _customError;
  String? _formError;

  bool _saving = false;
  bool _connecting = false;
  bool _cancelRequested = false;
  bool _disconnecting = false;
  bool _zipBusy = false;
  _SyncKind? _syncKind;
  int? _progress;

  String? _notice;
  bool _noticeIsError = false;

  late bool _seedOn = widget.seedEnabled ?? SeedStore.enabled;
  bool _seedSaving = false;
  bool _seedFailed = false;

  bool get _busy =>
      _saving ||
      _connecting ||
      _disconnecting ||
      _zipBusy ||
      _syncKind != null ||
      _api.syncing;

  @override
  void initState() {
    super.initState();
    _prefillFromApi();
    if (widget.loadOnOpen) _load();
  }

  Future<void> _load() async {
    await _api.load();
    if (!mounted) return;
    setState(_prefillFromApi);
  }

  void _prefillFromApi() {
    final id = _api.clientId;
    if (id != null && _idCtl.text.isEmpty) _idCtl.text = id;
    final redirect = _api.redirectUri;
    if (redirect != WhoopApi.defaultRedirectUri && _customCtl.text.isEmpty) {
      _customOn = true;
      _customCtl.text = redirect.toString();
    }
  }

  @override
  void dispose() {
    _idCtl.dispose();
    _secretCtl.dispose();
    _customCtl.dispose();
    super.dispose();
  }

  void _say(String? message, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _notice = message;
      _noticeIsError = error;
    });
  }

  /// The callback URL the form would save right now (or the saved one when
  /// the form is closed).
  Uri get _shownRedirect {
    final formOpen = _editing || !_api.configured;
    if (!formOpen) return _api.redirectUri;
    if (_customOn) {
      final parsed = Uri.tryParse(_customCtl.text.trim());
      if (parsed != null) {
        try {
          return WhoopApi.validateRedirectUri(parsed);
        } catch (_) {}
      }
    }
    return WhoopApi.defaultRedirectUri;
  }

  Future<bool> _open(Uri uri) {
    final opener = widget.openUrl;
    if (opener != null) return opener(uri);
    return launchUrl(uri, mode: LaunchMode.inAppBrowserView);
  }

  Future<void> _closeBrowser() async {
    if (widget.openUrl != null) return;
    try {
      if (await supportsCloseForLaunchMode(LaunchMode.inAppBrowserView)) {
        await closeInAppWebView();
      }
    } catch (_) {}
  }

  Future<void> _openDashboard() async {
    bool ok;
    try {
      ok = await _open(Uri.parse(WhoopCopy.developerDashboardUrl));
    } catch (_) {
      ok = false;
    }
    if (!ok) _say(WhoopCopy.errBrowserFailed, error: true);
  }

  Future<void> _copyCallback() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await Clipboard.setData(ClipboardData(text: _shownRedirect.toString()));
    if (!mounted) return;
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text(WhoopCopy.callbackCopied)));
  }

  String? _validateCustom() {
    if (!_customOn) return null;
    final parsed = Uri.tryParse(_customCtl.text.trim());
    if (parsed == null) return WhoopCopy.errInvalidRedirectUri;
    try {
      WhoopApi.validateRedirectUri(parsed);
      return null;
    } on WhoopApiException catch (e) {
      return e.message;
    }
  }

  void _setCustom(bool on) => setState(() {
    _customOn = on;
    _customError = null;
    if (on && _customCtl.text.isEmpty) {
      _customCtl.text = WhoopCopy.customCallbackHint;
    }
  });

  Future<void> _save() async {
    if (_busy) return;
    final customError = _validateCustom();
    final id = _idCtl.text.trim();
    final secret = _secretCtl.text.trim();
    final missing = id.isEmpty || secret.isEmpty;
    setState(() {
      _customError = customError;
      _formError = missing ? WhoopCopy.errMissingClient : null;
      _notice = null;
    });
    if (customError != null || missing) return;
    final redirect = _customOn
        ? WhoopApi.validateRedirectUri(Uri.parse(_customCtl.text.trim()))
        : WhoopApi.defaultRedirectUri;

    setState(() => _saving = true);
    String? error;
    try {
      await _api.saveClient(id, secret, redirectUri: redirect);
    } on WhoopApiException catch (e) {
      error = e.message;
    } catch (_) {
      error = WhoopCopy.errSaveClient;
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (error == null) {
        _secretCtl.clear();
        _obscure = true;
        _editing = false;
        _notice = WhoopCopy.credentialsSaved;
        _noticeIsError = false;
      } else {
        _formError = error;
      }
    });
  }

  String _signInError(String message) {
    if (_cancelRequested) return WhoopCopy.errSignInCancelled;
    final m = message.toLowerCase();
    if (m.contains('cancel')) return WhoopCopy.errSignInCancelled;
    if (m.contains('timed out')) return WhoopCopy.errSignInTimedOut;
    if (m.contains('open the browser')) return WhoopCopy.errBrowserFailed;
    return message;
  }

  Future<void> _connect() async {
    if (_busy) return;
    setState(() {
      _connecting = true;
      _cancelRequested = false;
      _notice = null;
    });
    String? error;
    try {
      await _api.connect(_open);
    } on WhoopApiException catch (e) {
      error = _signInError(e.message);
    } catch (_) {
      error = _cancelRequested
          ? WhoopCopy.errSignInCancelled
          : WhoopCopy.errTokenExchangeFailed;
    }
    await _closeBrowser();
    if (!mounted) return;
    setState(() {
      _connecting = false;
      _cancelRequested = false;
      _notice = error;
      _noticeIsError = error != null;
    });
    if (error == null && widget.syncAfterConnect && _api.lastSync == null) {
      await _sync(older: false);
    }
  }

  void _cancelSignIn() {
    if (!_connecting) return;
    setState(() => _cancelRequested = true);
    _api.cancelSignIn();
  }

  String _syncError(Object e) {
    if (e is WhoopApiException) return e.message;
    if (e is WhoopPartialImportException) {
      final cause = e.cause;
      if (cause is WhoopApiException) return cause.message;
      return WhoopCopy.errFinalizePartial;
    }
    return WhoopCopy.errSyncFailed;
  }

  Future<void> _sync({required bool older}) async {
    if (_busy) return;
    final runner = widget.onSync ?? _defaultSyncRunner();
    setState(() {
      _syncKind = older ? _SyncKind.older : _SyncKind.recent;
      _progress = null;
      _notice = null;
    });
    String message;
    bool error = false;
    try {
      final r = await runner(
        older: older,
        onProgress: (days) {
          if (mounted) setState(() => _progress = days);
        },
      );
      if (r.finalizeError != null) {
        message = WhoopCopy.errFinalizePartial;
        error = true;
      } else {
        message = WhoopCopy.syncResultText(
          days: r.days,
          workouts: r.workouts,
          skippedExistingDays: r.skippedExistingDays,
        );
      }
    } catch (e) {
      message = _syncError(e);
      error = true;
    }
    if (!mounted) return;
    setState(() {
      _syncKind = null;
      _progress = null;
      _notice = message;
      _noticeIsError = error;
    });
  }

  WhoopSyncRunner _defaultSyncRunner() {
    final app = context.read<AppState>();
    return ({required bool older, void Function(int days)? onProgress}) =>
        _api.sync(app, older: older);
  }

  Future<void> _importZip() async {
    final run = widget.onImportZip;
    if (run == null || _busy) return;
    setState(() {
      _zipBusy = true;
      _notice = null;
    });
    String? error;
    try {
      await run();
    } on WhoopPartialImportException {
      error = WhoopCopy.errFinalizePartial;
    } catch (_) {
      error = WhoopCopy.errImportFailed;
    }
    if (!mounted) return;
    setState(() {
      _zipBusy = false;
      if (error != null) {
        _notice = error;
        _noticeIsError = true;
      }
    });
  }

  Future<void> _toggleSeed(bool next) async {
    if (_seedSaving) return;
    setState(() {
      _seedSaving = true;
      _seedFailed = false;
    });
    bool ok;
    try {
      ok = await (widget.onSeedToggle ?? SeedStore.setEnabled)(next);
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() {
      _seedSaving = false;
      if (ok) {
        _seedOn = next;
      } else {
        _seedFailed = true;
      }
    });
    if (ok) widget.onSeedChanged?.call(next);
  }

  Future<void> _disconnect() async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: tile,
        shape: const RoundedRectangleBorder(borderRadius: curve),
        title: const Text(
          WhoopCopy.disconnectDialogTitle,
          style: TextStyle(
            color: white,
            fontSize: 19,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: SingleChildScrollView(
          child: Text(WhoopCopy.disconnectDialogBody, style: body),
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(foregroundColor: _soft),
            onPressed: () => Navigator.pop(c, false),
            child: const Text(WhoopCopy.disconnectCancelAction),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: red),
            onPressed: () => Navigator.pop(c, true),
            child: const Text(WhoopCopy.disconnectConfirmAction),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _disconnecting = true;
      _notice = null;
    });
    String message = WhoopCopy.disconnectedMessage;
    bool error = false;
    try {
      await _api.disconnect();
    } on WhoopApiException catch (e) {
      message = e.message;
      error = true;
    } catch (_) {
      message = WhoopCopy.errLocalClearFailed;
      error = true;
    }
    if (!mounted) return;
    setState(() {
      _disconnecting = false;
      _editing = false;
      _idCtl.clear();
      _secretCtl.clear();
      _customCtl.clear();
      _customOn = false;
      _obscure = true;
      _notice = message;
      _noticeIsError = error;
    });
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: sheet,
    body: DecoratedBox(
      decoration: sky,
      child: SafeArea(
        child: ListenableBuilder(
          listenable: _api,
          builder: (context, _) => _content(context),
        ),
      ),
    ),
  );

  Widget _content(BuildContext context) {
    final api = _api;
    final configured = api.configured;
    final connected = api.connected;
    final authFailed = api.authFailed;
    final showForm = !configured || _editing;
    final syncing = _syncKind != null || api.syncing;
    final canPop = Navigator.canPop(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 56,
            child: Row(
              children: [
                SizedBox(
                  width: 48,
                  child: canPop ? const BackButton(color: white) : null,
                ),
                Expanded(
                  child: Center(
                    child: Semantics(
                      header: true,
                      child: Text(
                        WhoopCopy.screenTitle.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: micro.copyWith(fontSize: 14, letterSpacing: 1.8),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 48),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(WhoopCopy.screenSubtitle, style: body),
          const SizedBox(height: 16),
          _statusCard(syncing: syncing),
          if (_notice != null) ...[
            const SizedBox(height: 12),
            _NoticeCard(_notice!, error: _noticeIsError),
          ],
          if (authFailed) ...[const SizedBox(height: 12), _reconnectBanner()],
          if (_connecting) ...[const SizedBox(height: 12), _waitingCard()],
          if (connected && !authFailed) ...[
            const SizedBox(height: 12),
            _syncCard(syncing: syncing),
          ],
          if (showForm) ...[
            const SizedBox(height: 20),
            _setupCard(),
          ] else if (!connected || authFailed) ...[
            const SizedBox(height: 12),
            _readyCard(connected: connected),
          ],
          const SizedBox(height: 12),
          _scopesCard(),
          if (widget.showSeedToggle) ...[
            const SizedBox(height: 12),
            _seedCard(),
          ],
          if (widget.onImportZip != null && !connected) ...[
            const SizedBox(height: 12),
            _zipCard(),
          ],
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: Icon(LucideIcons.shieldCheck, size: 16, color: subtle),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  WhoopCopy.privacyNote,
                  style: body.copyWith(fontSize: 13, color: subtle),
                ),
              ),
            ],
          ),
          if (configured) ...[
            const SizedBox(height: 20),
            _PillButton(
              label: WhoopCopy.disconnectAction,
              icon: LucideIcons.unplug,
              tone: _Tone.danger,
              onPressed: _busy ? null : _disconnect,
            ),
          ],
        ],
      ),
    );
  }

  Widget _statusCard({required bool syncing}) {
    final api = _api;
    final status = whoopStatusLabel(api, syncing: syncing);
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _StatusPill(
                label: status,
                color: _statusColor(api, syncing: syncing),
              ),
              if (api.connected)
                Text(
                  WhoopCopy.lastSyncText(api.lastSync, now: widget.now?.call()),
                  style: const TextStyle(fontSize: 13.5, color: subtle),
                ),
            ],
          ),
          if (api.connected && !api.authFailed) ...[
            const SizedBox(height: 10),
            Text(
              WhoopCopy.connectedSummary,
              style: body.copyWith(fontSize: 14, color: subtle),
            ),
          ],
        ],
      ),
    );
  }

  Widget _reconnectBanner() => DecoratedBox(
    decoration: BoxDecoration(
      color: amber.withValues(alpha: .10),
      borderRadius: curve,
      border: Border.all(color: amber.withValues(alpha: .55)),
    ),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 1),
                child: Icon(LucideIcons.triangleAlert, size: 18, color: amber),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  WhoopCopy.reconnectBannerTitle,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: white,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            WhoopCopy.reconnectBannerBody,
            style: body.copyWith(fontSize: 14),
          ),
          const SizedBox(height: 14),
          _PillButton(
            label: WhoopCopy.reconnectAction,
            icon: LucideIcons.refreshCw,
            tone: _Tone.primary,
            onPressed: _busy ? null : _connect,
          ),
        ],
      ),
    ),
  );

  Widget _waitingCard() => _Card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: Icon(LucideIcons.externalLink, size: 16, color: ice),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  WhoopCopy.waitingForBrowser,
                  style: body.copyWith(fontSize: 14.5),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _PillButton(
          label: WhoopCopy.cancelSignInAction,
          tone: _Tone.secondary,
          onPressed: _cancelRequested ? null : _cancelSignIn,
        ),
      ],
    ),
  );

  Widget _syncCard({required bool syncing}) {
    final progress = _progress;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (syncing) ...[
            Semantics(
              liveRegion: true,
              child: Row(
                children: [
                  const Icon(LucideIcons.refreshCw, size: 16, color: ice),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      progress != null
                          ? WhoopCopy.syncProgressText(progress)
                          : WhoopCopy.statusSyncing,
                      style: body.copyWith(fontSize: 14.5),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
          _PillButton(
            label: WhoopCopy.syncNowAction,
            icon: LucideIcons.refreshCw,
            tone: _Tone.primary,
            onPressed: _busy ? null : () => _sync(older: false),
          ),
          const SizedBox(height: 10),
          _PillButton(
            label: WhoopCopy.importOlderAction,
            icon: LucideIcons.history,
            tone: _Tone.secondary,
            onPressed: _busy ? null : () => _sync(older: true),
          ),
        ],
      ),
    );
  }

  Widget _readyCard({required bool connected}) => _Card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _LabelValue(
          label: WhoopCopy.clientIdLabel,
          value: _api.clientId ?? '—',
        ),
        const SizedBox(height: 14),
        _callbackBlock(editable: false),
        if (!connected) ...[
          const SizedBox(height: 16),
          _PillButton(
            label: WhoopCopy.connectAction,
            icon: LucideIcons.link2,
            tone: _Tone.primary,
            onPressed: _busy ? null : _connect,
          ),
        ],
        const SizedBox(height: 6),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            style: TextButton.styleFrom(foregroundColor: ice),
            onPressed: _busy
                ? null
                : () => setState(() {
                    _editing = true;
                    _formError = null;
                    _customError = null;
                  }),
            child: const Text(WhoopCopy.editCredentialsAction),
          ),
        ),
      ],
    ),
  );

  Widget _setupCard() => _Card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading(WhoopCopy.setupHeading),
        _Step(
          title: WhoopCopy.setupStep1Title,
          text: WhoopCopy.setupStep1Body,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: ice,
                padding: const EdgeInsets.symmetric(vertical: 8),
              ),
              onPressed: _openDashboard,
              icon: const Icon(LucideIcons.externalLink, size: 16),
              label: const Text(WhoopCopy.openDeveloperDashboard),
            ),
          ),
        ),
        _Step(
          title: WhoopCopy.setupStep2Title,
          text: WhoopCopy.setupStep2Body,
          child: _callbackBlock(editable: true),
        ),
        _Step(
          title: WhoopCopy.setupStep3Title,
          text: WhoopCopy.setupStep3Body,
          child: _credentialFields(),
        ),
        _Step(
          title: WhoopCopy.setupStep4Title,
          text: WhoopCopy.setupStep4Body,
          last: true,
        ),
      ],
    ),
  );

  Widget _callbackBlock({required bool editable}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        WhoopCopy.callbackUrlLabel.toUpperCase(),
        style: micro.copyWith(color: subtle, fontSize: 10.5),
      ),
      const SizedBox(height: 6),
      DecoratedBox(
        decoration: BoxDecoration(
          color: _field,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _hairline),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
          child: Row(
            children: [
              Expanded(
                child: SelectableText(
                  _shownRedirect.toString(),
                  key: const ValueKey('whoop-callback-url'),
                  style: _mono,
                ),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: ice),
                onPressed: _copyCallback,
                icon: const Icon(LucideIcons.copy, size: 15),
                label: const Text(WhoopCopy.copyCallbackAction),
              ),
            ],
          ),
        ),
      ),
      if (editable) ...[
        const SizedBox(height: 6),
        MergeSemantics(
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: _busy ? null : () => _setCustom(!_customOn),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    WhoopCopy.customCallbackToggle,
                    style: body.copyWith(fontSize: 14),
                  ),
                ),
                Switch(
                  key: const ValueKey('whoop-custom-switch'),
                  value: _customOn,
                  onChanged: _busy ? null : _setCustom,
                  activeThumbColor: white,
                  activeTrackColor: const Color(0xff16a34a),
                  inactiveThumbColor: subtle,
                  inactiveTrackColor: tile,
                ),
              ],
            ),
          ),
        ),
        if (_customOn) ...[
          const SizedBox(height: 6),
          TextField(
            key: const ValueKey('whoop-custom-callback'),
            controller: _customCtl,
            enabled: !_busy,
            keyboardType: TextInputType.url,
            autocorrect: false,
            enableSuggestions: false,
            style: _mono.copyWith(color: white),
            onChanged: (_) {
              if (_customError != null) {
                setState(() => _customError = _validateCustom());
              } else {
                setState(() {});
              }
            },
            decoration: _decoration(
              label: WhoopCopy.customCallbackLabel,
              hint: WhoopCopy.customCallbackHint,
              helper: WhoopCopy.customCallbackHelp,
              error: _customError,
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              style: TextButton.styleFrom(foregroundColor: ice),
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      _customOn = false;
                      _customError = null;
                      _customCtl.clear();
                    }),
              child: const Text(WhoopCopy.resetCallbackAction),
            ),
          ),
        ],
      ],
    ],
  );

  Widget _credentialFields() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        key: const ValueKey('whoop-client-id'),
        controller: _idCtl,
        enabled: !_busy,
        autocorrect: false,
        enableSuggestions: false,
        style: const TextStyle(color: white, fontSize: 15),
        decoration: _decoration(
          label: WhoopCopy.clientIdLabel,
          hint: WhoopCopy.clientIdHint,
        ),
      ),
      const SizedBox(height: 12),
      TextField(
        key: const ValueKey('whoop-client-secret'),
        controller: _secretCtl,
        enabled: !_busy,
        obscureText: _obscure,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        keyboardType: TextInputType.visiblePassword,
        style: const TextStyle(color: white, fontSize: 15),
        decoration: _decoration(
          label: WhoopCopy.clientSecretLabel,
          hint: WhoopCopy.clientSecretHint,
          suffix: IconButton(
            tooltip: _obscure
                ? WhoopCopy.showSecretLabel
                : WhoopCopy.hideSecretLabel,
            color: subtle,
            onPressed: () => setState(() => _obscure = !_obscure),
            icon: Icon(_obscure ? LucideIcons.eye : LucideIcons.eyeOff),
          ),
        ),
      ),
      if (_formError != null) ...[
        const SizedBox(height: 10),
        Semantics(
          liveRegion: true,
          child: Text(
            _formError!,
            style: body.copyWith(fontSize: 13.5, color: red),
          ),
        ),
      ],
      const SizedBox(height: 14),
      _PillButton(
        label: WhoopCopy.saveCredentialsAction,
        icon: LucideIcons.keyRound,
        tone: _Tone.primary,
        onPressed: _busy ? null : _save,
      ),
    ],
  );

  Widget _scopesCard() => _Card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Heading(WhoopCopy.scopesHeading),
        Text(
          WhoopCopy.scopesBody,
          style: body.copyWith(fontSize: 14, color: subtle),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final scope in WhoopApi.scopes.split(' '))
              DecoratedBox(
                decoration: BoxDecoration(
                  color: _field,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: _hairline),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Text(scope, style: _mono.copyWith(fontSize: 12.5)),
                ),
              ),
          ],
        ),
      ],
    ),
  );

  Widget _seedCard() => _Card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MergeSemantics(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      WhoopCopy.seedToggleTitle,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: white,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      WhoopCopy.seedToggleSubtitle,
                      style: body.copyWith(fontSize: 13.5, color: subtle),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch(
                key: const ValueKey('whoop-seed-switch'),
                value: _seedOn,
                onChanged: _seedSaving ? null : _toggleSeed,
                activeThumbColor: white,
                activeTrackColor: const Color(0xff16a34a),
                inactiveThumbColor: subtle,
                inactiveTrackColor: tile,
              ),
            ],
          ),
        ),
        if (_seedFailed) ...[
          const SizedBox(height: 8),
          Semantics(
            liveRegion: true,
            child: Text(
              kSeedToggleSaveFailed,
              style: body.copyWith(fontSize: 13.5, color: red),
            ),
          ),
        ],
      ],
    ),
  );

  Widget _zipCard() => _Card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          WhoopCopy.importZipFallbackNote,
          style: body.copyWith(fontSize: 14, color: subtle),
        ),
        const SizedBox(height: 12),
        _PillButton(
          label: WhoopCopy.importZipFallbackAction,
          icon: LucideIcons.fileArchive,
          tone: _Tone.secondary,
          onPressed: _busy ? null : _importZip,
        ),
      ],
    ),
  );

  InputDecoration _decoration({
    required String label,
    String? hint,
    String? helper,
    String? error,
    Widget? suffix,
  }) {
    OutlineInputBorder border(Color c) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: c),
    );
    return InputDecoration(
      labelText: label,
      hintText: hint,
      helperText: helper,
      helperMaxLines: 4,
      errorText: error,
      errorMaxLines: 5,
      filled: true,
      fillColor: _field,
      labelStyle: const TextStyle(color: subtle),
      floatingLabelStyle: const TextStyle(color: ice),
      hintStyle: const TextStyle(color: Color(0xff7d878e)),
      helperStyle: const TextStyle(color: subtle, fontSize: 12.5),
      errorStyle: const TextStyle(color: red, fontSize: 12.5),
      suffixIcon: suffix,
      border: border(_hairline),
      enabledBorder: border(_hairline),
      disabledBorder: border(_hairline),
      focusedBorder: border(ice),
      errorBorder: border(red),
      focusedErrorBorder: border(red),
    );
  }
}

// ── Small building blocks ───────────────────────────────────────────────────

class _Card extends StatelessWidget {
  final Widget child;
  const _Card({required this.child});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: _card,
      borderRadius: curve,
      border: Border.all(color: _hairline),
    ),
    child: Padding(padding: const EdgeInsets.all(16), child: child),
  );
}

class _Heading extends StatelessWidget {
  final String text;
  const _Heading(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Semantics(
      header: true,
      child: Text(
        text.toUpperCase(),
        style: micro.copyWith(letterSpacing: 1.4),
      ),
    ),
  );
}

class _Step extends StatelessWidget {
  final String title;
  final String text;
  final Widget? child;
  final bool last;
  const _Step({
    required this.title,
    required this.text,
    this.child,
    this.last = false,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: last ? 0 : 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: white,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          text,
          style: const TextStyle(fontSize: 14, height: 1.35, color: subtle),
        ),
        if (child != null) ...[const SizedBox(height: 10), child!],
      ],
    ),
  );
}

class _LabelValue extends StatelessWidget {
  final String label;
  final String value;
  const _LabelValue({required this.label, required this.value});

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label.toUpperCase(),
          style: micro.copyWith(color: subtle, fontSize: 10.5),
        ),
        const SizedBox(height: 4),
        Text(value, style: _mono.copyWith(color: white, fontSize: 14.5)),
      ],
    ),
  );
}

class _StatusPill extends StatelessWidget {
  final String label;
  final Color color;
  const _StatusPill({required this.label, required this.color});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(
      color: color.withValues(alpha: .12),
      shape: StadiumBorder(
        side: BorderSide(color: color.withValues(alpha: .5)),
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              label.toUpperCase(),
              style: micro.copyWith(
                fontSize: 11,
                letterSpacing: 1.1,
                color: color,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _NoticeCard extends StatelessWidget {
  final String text;
  final bool error;
  const _NoticeCard(this.text, {required this.error});

  @override
  Widget build(BuildContext context) {
    final tint = error ? red : green;
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tint.withValues(alpha: .08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: tint.withValues(alpha: .45)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  error ? LucideIcons.circleAlert : LucideIcons.circleCheck,
                  size: 17,
                  color: tint,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(text, style: body.copyWith(fontSize: 14))),
            ],
          ),
        ),
      ),
    );
  }
}

enum _Tone { primary, secondary, danger }

class _PillButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final _Tone tone;
  final VoidCallback? onPressed;
  const _PillButton({
    required this.label,
    required this.tone,
    required this.onPressed,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (tone) {
      _Tone.primary => (white, sheet),
      _Tone.secondary => (tile, white),
      _Tone.danger => (Colors.transparent, red),
    };
    final child = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 17), const SizedBox(width: 8)],
        Flexible(child: Text(label, textAlign: TextAlign.center)),
      ],
    );
    return FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: bg,
        foregroundColor: fg,
        disabledBackgroundColor: tone == _Tone.danger
            ? Colors.transparent
            : tile.withValues(alpha: .6),
        disabledForegroundColor: subtle.withValues(alpha: .7),
        minimumSize: const Size.fromHeight(50),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        shape: StadiumBorder(
          side: tone == _Tone.danger
              ? BorderSide(color: red.withValues(alpha: .5))
              : BorderSide.none,
        ),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
      ),
      onPressed: onPressed,
      child: child,
    );
  }
}
