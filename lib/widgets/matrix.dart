// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:coclinic/config/app_config.dart';
import 'package:coclinic/l10n/l10n.dart';
import 'package:coclinic/utils/access_control.dart';
import 'package:coclinic/utils/client_manager.dart';
import 'package:coclinic/utils/init_with_restore.dart';
import 'package:coclinic/utils/matrix_sdk_extensions/matrix_file_extension.dart';
import 'package:coclinic/utils/matrix_sdk_extensions/offline_mode.dart';
import 'package:coclinic/utils/notification_background_handler.dart';
import 'package:coclinic/utils/platform_infos.dart';
import 'package:coclinic/utils/uia_request_manager.dart';
import 'package:coclinic/utils/voip_plugin.dart';
import 'package:coclinic/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:coclinic/widgets/fluffy_chat_app.dart';
import 'package:coclinic/widgets/future_loading_dialog.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:just_audio/just_audio.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_html/html.dart' as html;
import 'package:url_launcher/url_launcher_string.dart';

import '../config/setting_keys.dart';
import '../pages/key_verification/key_verification_dialog.dart';
import '../utils/account_bundles.dart';
import '../utils/background_push.dart';
import 'local_notifications_extension.dart';

class Matrix extends StatefulWidget {
  final Widget? child;

  final List<Client> clients;

  final Map<String, String>? queryParameters;

  final SharedPreferences store;

  const Matrix({
    this.child,
    required this.clients,
    required this.store,
    this.queryParameters,
    super.key,
  });

  @override
  MatrixState createState() => MatrixState();

  /// Returns the (nearest) Client instance of your application.
  static MatrixState of(BuildContext context) =>
      Provider.of<MatrixState>(context, listen: false);
}

class MatrixState extends State<Matrix> with WidgetsBindingObserver {
  int _activeClient = -1;
  String? activeBundle;

  SharedPreferences get store => widget.store;

  XFile? loginAvatar;
  String? loginUsername;
  bool? loginRegistrationSupported;

  BackgroundPush? backgroundPush;

  Client get client {
    if (_activeClient < 0 || _activeClient >= widget.clients.length) {
      return currentBundle!.first!;
    }
    return widget.clients[_activeClient];
  }

  VoipPlugin? voipPlugin;

  bool get isMultiAccount => widget.clients.length > 1;

  int getClientIndexByMatrixId(String matrixId) =>
      widget.clients.indexWhere((client) => client.userID == matrixId);

  late String currentClientSecret;
  RequestTokenResponse? currentThreepidCreds;

  void setActiveClient(Client? cl) {
    final i = widget.clients.indexWhere((c) => c == cl);
    if (i != -1) {
      _activeClient = i;
      // TODO: Multi-client VoiP support
      createVoipPlugin();
    } else {
      Logs().w('Tried to set an unknown client ${cl!.userID} as active');
    }
  }

  List<Client?>? get currentBundle {
    if (!hasComplexBundles) {
      return List.from(widget.clients);
    }
    final bundles = accountBundles;
    if (bundles.containsKey(activeBundle)) {
      return bundles[activeBundle];
    }
    return bundles.values.first;
  }

  Map<String?, List<Client?>> get accountBundles {
    final resBundles = <String?, List<_AccountBundleWithClient>>{};
    for (var i = 0; i < widget.clients.length; i++) {
      final bundles = widget.clients[i].accountBundles;
      for (final bundle in bundles) {
        if (bundle.name == null) {
          continue;
        }
        resBundles[bundle.name] ??= [];
        resBundles[bundle.name]!.add(
          _AccountBundleWithClient(client: widget.clients[i], bundle: bundle),
        );
      }
    }
    for (final b in resBundles.values) {
      b.sort(
        (a, b) => a.bundle!.priority == null
            ? 1
            : b.bundle!.priority == null
            ? -1
            : a.bundle!.priority!.compareTo(b.bundle!.priority!),
      );
    }
    return resBundles.map(
      (k, v) => MapEntry(k, v.map((vv) => vv.client).toList()),
    );
  }

  bool get hasComplexBundles => accountBundles.values.any((v) => v.length > 1);

  Client? _loginClientCandidate;
  bool _suppressLoginClientNavigation = false;

  AudioPlayer? audioPlayer;
  final ValueNotifier<String?> voiceMessageEventId = ValueNotifier(null);

  Future<Client> getLoginClient({bool suppressNavigation = false}) async {
    _suppressLoginClientNavigation = suppressNavigation;
    if (widget.clients.isNotEmpty && !client.isLogged()) {
      return client;
    }
    final candidate = _loginClientCandidate ??=
        await ClientManager.createClient(
            '${AppSettings.applicationName.value}-${DateTime.now().millisecondsSinceEpoch}',
            store,
          )
          ..onLoginStateChanged.stream
              .where((l) => l == LoginState.loggedIn)
              .first
              .then((_) async {
                final userId = _loginClientCandidate!.userID;

                if (AppConfig.isAdminUser(userId)) {
                  if (!widget.clients.contains(_loginClientCandidate)) {
                    widget.clients.add(_loginClientCandidate!);
                  }
                  ClientManager.addClientNameToStore(
                    _loginClientCandidate!.clientName,
                    store,
                  );
                  _registerSubs(_loginClientCandidate!.clientName);
                  setActiveClient(_loginClientCandidate);
                  // Ensure admin status is always approved locally.
                  await AccessControl.setUserStatus(
                    userId!,
                    AccessStatus.approved,
                  );
                  // Set approval status in Matrix account data for persistence
                  await AccessControl.setUserAccountDataStatus(
                    _loginClientCandidate!,
                    userId!,
                    AccessStatus.approved,
                  );
                  if (!_suppressLoginClientNavigation) {
                    _loginClientCandidate = null;
                    CoClinicApp.router.go('/rooms/settings/admin');
                  } else {
                    _loginClientCandidate = null;
                  }
                  return;
                }

                final status = await AccessControl.checkApprovalStatus(
                  _loginClientCandidate!,
                );

                if (status == AccessStatus.pending) {
                  await AccessControl.setNewUserPending(
                    _loginClientCandidate!.userID!,
                  );
                  if (!widget.clients.contains(_loginClientCandidate)) {
                    widget.clients.add(_loginClientCandidate!);
                  }
                  _loginClientCandidate = null;
                  CoClinicApp.router.go('/access-pending');
                  return;
                }

                if (AccessControl.isRevoked(status)) {
                  if (!widget.clients.contains(_loginClientCandidate)) {
                    widget.clients.add(_loginClientCandidate!);
                  }
                  await AccessControl.performLocalDataWipe(
                    clientName: _loginClientCandidate!.clientName,
                    store: store,
                    client: _loginClientCandidate!,
                  );
                  _loginClientCandidate = null;
                  CoClinicApp.router.go('/access-revoked');
                  return;
                }

                if (!widget.clients.contains(_loginClientCandidate)) {
                  widget.clients.add(_loginClientCandidate!);
                }
                ClientManager.addClientNameToStore(
                  _loginClientCandidate!.clientName,
                  store,
                );
                _registerSubs(_loginClientCandidate!.clientName);
                setActiveClient(_loginClientCandidate);
                // Auto-join the default common room in the background.
                AccessControl.autoJoinDefaultRoom(_loginClientCandidate!);
                if (!_suppressLoginClientNavigation) {
                  _loginClientCandidate = null;
                  CoClinicApp.router.go('/backup');
                } else {
                  _loginClientCandidate = null;
                }
              });
    if (widget.clients.isEmpty) widget.clients.add(candidate);
    return candidate;
  }

  Client? getClientByName(String name) =>
      widget.clients.firstWhereOrNull((c) => c.clientName == name);

  void clearLoginClientCandidate() {
    _loginClientCandidate = null;
  }

  /// Logs the active client out. For offline/mock clients — and whenever the
  /// homeserver is unreachable — the server-side logout request would throw,
  /// so this always falls back to clearing the local session (client list,
  /// stored client name and session backup), which is all an offline session
  /// needs to disappear.
  Future<void> logoutActiveClient() async {
    final client = this.client;
    if (!client.isOfflineMode) {
      try {
        await client.logout();
      } catch (e, s) {
        Logs().w('Logout failed — clearing local session', e, s);
      }
    }
    _cancelSubs(client.clientName);
    widget.clients.remove(client);
    await ClientManager.removeClientNameFromStore(client.clientName, store);
    await InitWithRestoreExtension.deleteSessionBackup(client.clientName);
  }

  final onRoomKeyRequestSub = <String, StreamSubscription>{};
  final onKeyVerificationRequestSub = <String, StreamSubscription>{};
  final onNotification = <String, StreamSubscription>{};
  final onLogoutSub = <String, StreamSubscription<LoginState>>{};
  final onUiaRequest = <String, StreamSubscription<UiaRequest>>{};
  final onAccessCheckSub = <String, StreamSubscription>{};

  String? _cachedPassword;
  Timer? _cachedPasswordClearTimer;

  String? get cachedPassword => _cachedPassword;

  set cachedPassword(String? p) {
    Logs().d('Password cached');
    _cachedPasswordClearTimer?.cancel();
    _cachedPassword = p;
    _cachedPasswordClearTimer = Timer(const Duration(minutes: 10), () {
      _cachedPassword = null;
      Logs().d('Cached Password cleared');
    });
  }

  String? get activeRoomId {
    final route = CoClinicApp.router.routeInformationProvider.value.uri.path;
    if (!route.startsWith('/rooms/')) return null;
    return route.split('/')[2];
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    initMatrix();
  }

  void _registerSubs(String name) {
    final c = getClientByName(name);
    if (c == null) {
      Logs().w(
        'Attempted to register subscriptions for non-existing client $name',
      );
      return;
    }
    onRoomKeyRequestSub[name] ??= c.onRoomKeyRequest.stream.listen((
      RoomKeyRequest request,
    ) async {
      if (widget.clients.any(
        ((cl) =>
            cl.userID == request.requestingDevice.userId &&
            cl.identityKey == request.requestingDevice.curve25519Key),
      )) {
        Logs().i(
          '[Key Request] Request is from one of our own clients, forwarding the key...',
        );
        await request.forwardKey();
      }
    });
    onKeyVerificationRequestSub[name] ??= c.onKeyVerificationRequest.stream
        .listen((KeyVerification request) async {
          var hidPopup = false;
          request.onUpdate = () {
            if (!hidPopup &&
                {
                  KeyVerificationState.done,
                  KeyVerificationState.error,
                }.contains(request.state)) {
              CoClinicApp.router.pop('dialog');
            }
            hidPopup = true;
          };
          request.onUpdate = null;
          hidPopup = true;
          await KeyVerificationDialog(request: request).show(
            CoClinicApp.router.routerDelegate.navigatorKey.currentContext ??
                context,
          );
        });
    onLogoutSub[name] ??= c.onLoginStateChanged.stream
        .where((state) => state == LoginState.loggedOut)
        .listen((_) {
          final loggedInWithMultipleClients = widget.clients.length > 1;

          _cancelSubs(c.clientName);
          widget.clients.remove(c);
          ClientManager.removeClientNameFromStore(c.clientName, store);
          InitWithRestoreExtension.deleteSessionBackup(name);

          if (loggedInWithMultipleClients) {
            final snackbarContext =
                CoClinicApp
                    .router
                    .routerDelegate
                    .navigatorKey
                    .currentContext ??
                context;

            if (!snackbarContext.mounted) return;
            final l10n = L10n.of(snackbarContext);
            ScaffoldMessenger.of(
              snackbarContext,
            ).showSnackBar(SnackBar(content: Text(l10n.oneClientLoggedOut)));
            return;
          }
          CoClinicApp.router.go('/');
        });
    onUiaRequest[name] ??= c.onUiaRequest.stream.listen(uiaRequestHandler);

    // Access control: check on every sync for revocation
    onAccessCheckSub[name] ??= c.onSync.stream.listen((_) async {
      final status = await AccessControl.checkApprovalStatus(c);
      if (AccessControl.isRevoked(status)) {
        if (!mounted) return;
        _cancelSubs(c.clientName);
        await AccessControl.performLocalDataWipe(
          clientName: c.clientName,
          store: store,
          client: c,
        );
        widget.clients.remove(c);
        if (mounted) CoClinicApp.router.go('/access-revoked');
      }
    });

    if (PlatformInfos.isWeb || PlatformInfos.isLinux) {
      FlutterLocalNotificationsPlugin().initialize(
        settings: InitializationSettings(
          linux: LinuxInitializationSettings(
            defaultActionName: CoClinicNotificationActions.open.name,
          ),
        ),
        onDidReceiveNotificationResponse: (response) => notificationTap(
          response,
          clients: widget.clients,
          router: CoClinicApp.router,
          l10n: null,
        ),
      );
      c.onSync.stream.first.then((s) {
        html.Notification.requestPermission();
        onNotification[name] ??= c.onNotification.stream.listen(
          showLocalNotification,
        );
      });
    }
  }

  void _cancelSubs(String name) {
    onRoomKeyRequestSub[name]?.cancel();
    onRoomKeyRequestSub.remove(name);
    onKeyVerificationRequestSub[name]?.cancel();
    onKeyVerificationRequestSub.remove(name);
    onLogoutSub[name]?.cancel();
    onLogoutSub.remove(name);
    onNotification[name]?.cancel();
    onNotification.remove(name);
    onAccessCheckSub[name]?.cancel();
    onAccessCheckSub.remove(name);
  }

  void initMatrix() {
    for (final c in widget.clients) {
      _registerSubs(c.clientName);
    }

    if (PlatformInfos.isMobile) {
      backgroundPush = BackgroundPush(
        this,
        onFcmError: (errorMsg, {Uri? link}) async {
          final context =
              CoClinicApp.router.routerDelegate.navigatorKey.currentContext ??
              this.context;
          if (!context.mounted) return;
          final result = await showOkCancelAlertDialog(
            context: context,
            title: L10n.of(context).pushNotificationsNotAvailable,
            message: errorMsg,
            okLabel: link == null
                ? L10n.of(context).ok
                : L10n.of(context).learnMore,
            cancelLabel: L10n.of(context).doNotShowAgain,
          );
          if (result == OkCancelResult.ok && link != null) {
            launchUrlString(
              link.toString(),
              mode: LaunchMode.externalApplication,
            );
          }
          if (result == OkCancelResult.cancel) {
            await AppSettings.showNoGoogle.setItem(true);
          }
        },
      );
    }

    createVoipPlugin();
  }

  Future<void> createVoipPlugin() async {
    final previousContext = voipPlugin?.context;
    voipPlugin = VoipPlugin(this);
    voipPlugin!.context =
        previousContext ??
        CoClinicApp.router.routerDelegate.navigatorKey.currentContext;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground =
        state != AppLifecycleState.inactive &&
        state != AppLifecycleState.paused;
    for (final client in widget.clients) {
      client.syncPresence = state == AppLifecycleState.resumed
          ? null
          : PresenceType.unavailable;
      if (PlatformInfos.isMobile) {
        client.backgroundSync = foreground;
        client.requestHistoryOnLimitedTimeline = !foreground;
        Logs().v('Set background sync to', foreground);
      }

      // Check access status on app resume (catch revocation that happened
      // while the app was backgrounded)
      if (state == AppLifecycleState.resumed && client.isLogged()) {
        AccessControl.checkApprovalStatus(client).then((status) async {
          if (AccessControl.isRevoked(status)) {
            Logs().w(
              '[AccessControl] Revocation detected on app resume for ${client.userID}',
            );
            _cancelSubs(client.clientName);
            await AccessControl.performLocalDataWipe(
              clientName: client.clientName,
              store: store,
              client: client,
            );
            widget.clients.remove(client);
            if (mounted) CoClinicApp.router.go('/access-revoked');
          }
        });
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);

    for (final s in onRoomKeyRequestSub.values) {
      s.cancel();
    }
    for (final s in onKeyVerificationRequestSub.values) {
      s.cancel();
    }
    for (final s in onLogoutSub.values) {
      s.cancel();
    }
    for (final s in onNotification.values) {
      s.cancel();
    }

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Provider(create: (_) => this, child: widget.child);
  }

  Future<void> dehydrateAction(BuildContext context) async {
    final l10n = L10n.of(context);
    final response = await showOkCancelAlertDialog(
      context: context,
      isDestructive: true,
      title: l10n.dehydrate,
      message: l10n.dehydrateWarning,
    );
    if (response != OkCancelResult.ok) {
      return;
    }
    if (!context.mounted) return;
    final result = await showFutureLoadingDialog(
      context: context,
      future: client.exportDump,
    );
    final export = result.result;
    if (export == null) return;

    final exportBytes = Uint8List.fromList(const Utf8Codec().encode(export));

    final exportFileName =
        'CoClinic-export-${DateFormat(DateFormat.YEAR_MONTH_DAY).format(DateTime.now())}.fluffybackup';

    final file = MatrixFile(bytes: exportBytes, name: exportFileName);
    if (!context.mounted) return;
    file.save(context);
  }
}

class _AccountBundleWithClient {
  final Client? client;
  final AccountBundle? bundle;

  _AccountBundleWithClient({this.client, this.bundle});
}

