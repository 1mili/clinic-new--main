// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io' show SocketException;

import 'package:coclinic/config/app_config.dart';
import 'package:coclinic/l10n/l10n.dart';
import 'package:coclinic/utils/access_control.dart';
import 'package:coclinic/utils/client_manager.dart';
import 'package:coclinic/utils/init_with_restore.dart';
import 'package:coclinic/utils/localized_exception_extension.dart';
import 'package:coclinic/utils/matrix_sdk_extensions/offline_mode.dart';
import 'package:coclinic/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:coclinic/widgets/adaptive_dialogs/show_text_input_dialog.dart';
import 'package:coclinic/widgets/future_loading_dialog.dart';
import 'package:coclinic/widgets/matrix.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import '../../utils/platform_infos.dart';
import 'login_view.dart';

class Login extends StatefulWidget {
  final Client client;
  final String? prefillUsername;
  const Login({required this.client, this.prefillUsername, super.key});

  @override
  LoginController createState() => LoginController();
}

class LoginController extends State<Login> {
  final TextEditingController usernameController = TextEditingController();
  final TextEditingController passwordController = TextEditingController();
  String? usernameError;
  String? passwordError;
  bool loading = false;
  bool showPassword = false;

  @override
  void initState() {
    super.initState();
    final prefill = widget.prefillUsername;
    if (prefill != null && prefill.isNotEmpty) {
      usernameController.text = prefill;
    }
  }

  void toggleShowPassword() =>
      setState(() => showPassword = !loading && !showPassword);

  Future<void> login() async {
    final matrix = Matrix.of(context);
    if (usernameController.text.isEmpty) {
      setState(() => usernameError = L10n.of(context).pleaseEnterYourUsername);
    } else {
      setState(() => usernameError = null);
    }
    if (passwordController.text.isEmpty) {
      setState(() => passwordError = L10n.of(context).pleaseEnterYourPassword);
    } else {
      setState(() => passwordError = null);
    }

    if (usernameController.text.isEmpty || passwordController.text.isEmpty) {
      return;
    }

    setState(() => loading = true);

    _coolDown?.cancel();

    try {
      final username = usernameController.text;
      AuthenticationIdentifier identifier;
      if (username.isEmail) {
        identifier = AuthenticationThirdPartyIdentifier(
          medium: 'email',
          address: username,
        );
      } else if (username.isPhoneNumber) {
        identifier = AuthenticationThirdPartyIdentifier(
          medium: 'msisdn',
          address: username,
        );
      } else {
        identifier = AuthenticationUserIdentifier(user: username);
      }
      final client = await matrix.getLoginClient(suppressNavigation: true);

      await client.login(
        LoginType.mLoginPassword,
        identifier: identifier,
        // To stay compatible with older server versions
        // ignore: deprecated_member_use
        user: identifier.type == AuthenticationIdentifierTypes.userId
            ? username
            : null,
        password: passwordController.text,
        initialDeviceDisplayName: PlatformInfos.appDisplayName,
      );
      if (!mounted) return;

      // Wait for account data to be available after login — but never hang
      // the login UI if the server is slow or the network stalls.
      if (client.accountDataLoading != null) {
        try {
          await client.accountDataLoading!.timeout(
            const Duration(seconds: 15),
          );
        } catch (_) {}
      }
      if (client.prevBatch == null) {
        try {
          await client.onSync.stream.first.timeout(const Duration(seconds: 15));
        } catch (_) {}
      }
      if (!mounted) return;

      final accessStatus = await AccessControl.checkApprovalStatus(client);
      if (!mounted) return;

      if (AppConfig.isAdminUser(client.userID)) {
        await AccessControl.setUserStatus(
          client.userID!,
          AccessStatus.approved,
        );
        // Set approval status in Matrix account data for persistence
        await AccessControl.setUserAccountDataStatus(
          client,
          client.userID!,
          AccessStatus.approved,
        );
        if (mounted) context.go('/rooms/settings/admin');
      } else if (accessStatus == AccessStatus.approved) {
        AccessControl.autoJoinDefaultRoom(client);
        context.go('/backup');
      } else if (AccessControl.isRevoked(accessStatus)) {
        await AccessControl.performLocalDataWipe(
          clientName: client.clientName,
          store: matrix.store,
          client: client,
        );
        if (mounted) context.go('/access-revoked');
      } else {
        // pending or unknown — block login
        await AccessControl.setNewUserPending(client.userID!);
        if (mounted) context.go('/access-pending');
      }
    } on MatrixException catch (exception) {
      Logs().w('[Login] MatrixException', exception);

      // Even a MatrixException may wrap a network error — fall through to
      // mock mode if the user is admin.
      final username = usernameController.text;
      final userId =
          username.contains(':')
              ? username
              : '@$username:${AppConfig.localHomeserverDomain}';
      final password = passwordController.text;

      if (AppConfig.isAdminUser(userId) &&
          password == AppConfig.adminPassword) {
        await _createMockLoginClient(matrix, userId);
        if (mounted) context.go('/rooms/settings/admin');
        return setState(() => loading = false);
      }

      setState(() => passwordError = exception.errorMessage);
      return setState(() => loading = false);
    } catch (exception) {
      Logs().w('[Login] Login failed', exception);

      // Fallback: server unreachable — use local/mock mode.
      if (_isNetworkError(exception)) {
        final username = usernameController.text;
        final userId =
            username.contains(':')
                ? username
                : '@$username:${AppConfig.localHomeserverDomain}';
        final password = passwordController.text;

        if (AppConfig.isAdminUser(userId) &&
            password == AppConfig.adminPassword) {
          // Admin: store locally as approved and go to admin panel.
          await _createMockLoginClient(matrix, userId);
          if (mounted) context.go('/rooms/settings/admin');
          return setState(() => loading = false);
        }

        // If already approved locally, don't force back to pending.
        final localStatus = AccessControl.getUserLocalStatus(userId);
        if (localStatus == AccessStatus.approved) {
          await _createMockLoginClient(matrix, userId);
          if (mounted) context.go('/rooms');
          return setState(() => loading = false);
        }

        // Regular user: store locally as pending.
        await AccessControl.setNewUserPending(userId);
        if (mounted) context.go('/access-pending');
        return setState(() => loading = false);
      }

      setState(
        () => passwordError = 'Cannot reach the server. '
            'Please check the server address and try again.',
      );
      return setState(() => loading = false);
    }

    if (mounted) setState(() => loading = false);
  }

  Timer? _coolDown;

  void checkWellKnownWithCoolDown(String userId) {
    _coolDown?.cancel();
    _coolDown = Timer(
      const Duration(seconds: 1),
      () => _checkWellKnown(userId),
    );
  }

  Future<void> _checkWellKnown(String userId) async {
    if (mounted) setState(() => usernameError = null);
    if (!userId.isValidMatrixId) return;
    final oldHomeserver = widget.client.homeserver;
    try {
      var newDomain = AppConfig.resolveHomeserverUri(userId.domain!);

      // Local LAN homeservers are reached directly through the LAN server,
      // which reverse-proxies /_matrix/*. Well-known discovery cannot work
      // here: the SDK queries the bare host on port 443 (dropping the
      // configured :8080), where no server listens — so every attempt only
      // logs a spurious "Failed to fetch /.well-known/matrix/client".
      if (AppConfig.isLocalHomeserver(newDomain)) {
        widget.client.homeserver = newDomain;
        usernameError = null;
        if (mounted) setState(() {});
        return;
      }

      widget.client.homeserver = newDomain;
      DiscoveryInformation? wellKnownInformation;
      try {
        wellKnownInformation = await widget.client.getWellknown();
        if (wellKnownInformation.mHomeserver.baseUrl.toString().isNotEmpty) {
          newDomain = AppConfig.resolveHomeserverUri(
            wellKnownInformation.mHomeserver.baseUrl.toString(),
          );
        }
      } catch (_) {
        // do nothing, newDomain is already set to a reasonable fallback
      }
      if (newDomain != oldHomeserver) {
        await widget.client.checkHomeserver(newDomain);

        if (widget.client.homeserver == null) {
          widget.client.homeserver = oldHomeserver;
          // okay, the server we checked does not appear to be a matrix server
          Logs().v(
            '$newDomain is not running a homeserver, asking to use $oldHomeserver',
          );
          if (!mounted) return;
          final l10n = L10n.of(context);
          final dialogResult = await showOkCancelAlertDialog(
            context: context,
            useRootNavigator: false,
            title: l10n.noMatrixServer(
              newDomain.toString(),
              oldHomeserver.toString(),
            ),
            okLabel: l10n.ok,
            cancelLabel: l10n.cancel,
          );
          if (!mounted) return;
          if (dialogResult == OkCancelResult.ok) {
            if (mounted) setState(() => usernameError = null);
          } else {
            Navigator.of(context, rootNavigator: false).pop();
            return;
          }
        }
        usernameError = null;
        if (mounted) setState(() {});
      } else {
        widget.client.homeserver = oldHomeserver;
        if (mounted) {
          setState(() {});
        }
      }
    } catch (e) {
      widget.client.homeserver = oldHomeserver;
      if (!mounted) return;
      usernameError = e.toLocalizedString(context);
      if (mounted) setState(() {});
    }
  }

  Future<void> passwordForgotten() async {
    final l10n = L10n.of(context);
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    final input = await showTextInputDialog(
      useRootNavigator: false,
      context: context,
      title: l10n.passwordForgotten,
      message: l10n.enterAnEmailAddress,
      okLabel: l10n.ok,
      cancelLabel: l10n.cancel,
      initialText: usernameController.text.isEmail
          ? usernameController.text
          : '',
      hintText: l10n.enterAnEmailAddress,
      keyboardType: TextInputType.emailAddress,
    );
    if (input == null) return;
    if (!mounted) return;
    final clientSecret = DateTime.now().millisecondsSinceEpoch.toString();
    final response = await showFutureLoadingDialog(
      context: context,
      future: () => widget.client.requestTokenToResetPasswordEmail(
        clientSecret,
        input,
        sendAttempt++,
      ),
    );
    if (response.error != null) return;
    if (!mounted) return;
    final password = await showTextInputDialog(
      useRootNavigator: false,
      context: context,
      title: l10n.passwordForgotten,
      message: l10n.chooseAStrongPassword,
      okLabel: l10n.ok,
      cancelLabel: l10n.cancel,
      hintText: '******',
      obscureText: true,
      minLines: 1,
      maxLines: 1,
    );
    if (password == null) return;
    if (!mounted) return;
    final ok = await showOkAlertDialog(
      useRootNavigator: false,
      context: context,
      title: l10n.weSentYouAnEmail,
      message: l10n.pleaseClickOnLink,
      okLabel: l10n.iHaveClickedOnLink,
    );
    if (ok != OkCancelResult.ok) return;
    if (!mounted) return;
    final data = <String, dynamic>{
      'new_password': password,
      'logout_devices': false,
      'auth': AuthenticationThreePidCreds(
        type: AuthenticationTypes.emailIdentity,
        threepidCreds: ThreepidCreds(
          sid: response.result!.sid,
          clientSecret: clientSecret,
        ),
      ).toJson(),
    };
    final success = await showFutureLoadingDialog(
      context: context,
      future: () => widget.client.request(
        RequestType.POST,
        '/client/v3/account/password',
        data: data,
      ),
    );
    if (!mounted) return;
    if (success.error == null) {
      scaffoldMessenger.showSnackBar(
        SnackBar(content: Text(l10n.passwordHasBeenChanged)),
      );
      usernameController.text = input;
      passwordController.text = password;
      login();
    }
  }

  static int sendAttempt = 0;

  @override
  Widget build(BuildContext context) => LoginView(this);

  /// Creates a mock client that appears logged in without any server.
  Future<Client> _createMockLoginClient(
    MatrixState matrix,
    String userId,
  ) async {
    final client = await ClientManager.createClient(
      'mock-${DateTime.now().millisecondsSinceEpoch}',
      matrix.store,
    );
    client.accessToken = kOfflineAccessToken;
    client.setUserId(userId);
    client.homeserver = AppConfig.resolveHomeserverUri(AppConfig.localHomeserverUrl);
    // Persist the offline session so it survives a web page refresh.
    await client.writeSessionBackup();

    // Ensure the listener is set up before we trigger the state change.
    final completer = Completer<void>();
    final sub = client.onLoginStateChanged.stream.listen((state) {
      if (state == LoginState.loggedIn && !completer.isCompleted) {
        completer.complete();
      }
    });

    // Register + add client so the rest of the app can use it.
    if (!matrix.widget.clients.contains(client)) {
      matrix.widget.clients.add(client);
    }
    ClientManager.addClientNameToStore(client.clientName, matrix.store);
    matrix.setActiveClient(client);

    // Trigger logged-in state — the .then() callback in getLoginClient will
    // also fire and set things up.  Since suppressNavigation is true it
    // won't navigate on its own.
    client.onLoginStateChanged.add(LoginState.loggedIn);

    // Give the .then() callback a moment to finish.
    await completer.future.timeout(
      const Duration(seconds: 2),
      onTimeout: () {},
    );
    await sub.cancel();

    // Store approved status for admin so the rest of the app knows.
    if (AppConfig.isAdminUser(userId)) {
      await AccessControl.setUserStatus(userId, AccessStatus.approved);
      // Set approval status in Matrix account data for persistence
      await AccessControl.setUserAccountDataStatus(
        client,
        userId,
        AccessStatus.approved,
      );
    }

    Logs().i('[Login] Mock login: $userId');
    return client;
  }
}

bool _isNetworkError(Object error) {
  if (error is SocketException) return true;
  final type = error.runtimeType.toString();
  if (type == 'ClientException' || type.contains('ClientException')) {
    return true;
  }
  // TLS / certificate errors from self-signed HTTPS servers.
  if (type == 'HandshakeException' ||
      type == 'TlsException' ||
      type.contains('HandshakeException') ||
      type.contains('TlsException')) {
    return true;
  }
  final message = error.toString().toLowerCase();
  return message.contains('clientexception') ||
      message.contains('failed to fetch') ||
      message.contains('failed host lookup') ||
      message.contains('connection refused') ||
      message.contains('connection reset') ||
      message.contains('connection timed out') ||
      message.contains('network is unreachable') ||
      message.contains('no route to host');
}

extension on String {
  static final RegExp _phoneRegex = RegExp(
    r'^[+]*[(]{0,1}[0-9]{1,4}[)]{0,1}[-\s\./0-9]*$',
  );
  static final RegExp _emailRegex = RegExp(r'(.+)@(.+)\.(.+)');

  bool get isEmail => _emailRegex.hasMatch(this);

  bool get isPhoneNumber => _phoneRegex.hasMatch(this);
}
