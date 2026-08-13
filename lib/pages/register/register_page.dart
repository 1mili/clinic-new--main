// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:coclinic/config/app_config.dart';
import 'package:coclinic/l10n/l10n.dart';
import 'package:coclinic/utils/access_control.dart';
import 'package:coclinic/utils/client_manager.dart';
import 'package:coclinic/utils/init_with_restore.dart';
import 'package:coclinic/utils/local_lan_server.dart';
import 'package:coclinic/utils/matrix_sdk_extensions/offline_mode.dart';
import 'package:coclinic/utils/platform_infos.dart';
import 'package:coclinic/widgets/layouts/login_scaffold.dart';
import 'package:coclinic/widgets/matrix.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

class RegisterPage extends StatefulWidget {
  const RegisterPage({super.key});

  @override
  State<RegisterPage> createState() => _RegisterPageState();
}

class _RegisterPageState extends State<RegisterPage> {
  final _usernameController = TextEditingController();
  final _displayNameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  String? _nameError; // Combined error for username/display name

  String? _emailError;
  String? _passwordError;
  String? _confirmPasswordError;
  bool _loading = false;
  bool _showPassword = false;

  @override
  void dispose() {
    _usernameController.dispose();
    _displayNameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _register() async {
    final l10n = L10n.of(context);
    setState(() {
      _nameError = null;
      _emailError = null;
      _passwordError = null;
      _confirmPasswordError = null;
    });

    final username = _usernameController.text.trim();
    final displayName = _displayNameController.text.trim();
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    final confirmPassword = _confirmPasswordController.text;

    var hasError = false;

    // Require either username or display name (one of them must be filled)
    if (username.isEmpty && displayName.isEmpty) {
      setState(() => _nameError = 'Please enter a username or display name');
      hasError = true;
    }
    if (email.isEmpty || !email.contains('@') || !email.contains('.')) {
      setState(() => _emailError = 'Please enter a valid email address');
      hasError = true;
    }
    if (password.isEmpty) {
      setState(() => _passwordError = l10n.pleaseEnterYourPassword);
      hasError = true;
    }
    if (password != confirmPassword) {
      setState(() => _confirmPasswordError = 'Passwords do not match');
      hasError = true;
    }
    if (hasError) return;

    setState(() => _loading = true);

    final matrix = Matrix.of(context);
    
    // Use display name as username if username is empty, and vice versa
    final effectiveUsername = username.isEmpty ? displayName.toLowerCase().replaceAll(' ', '') : username;
    final effectiveDisplayName = displayName.isEmpty ? username : displayName;
    
    final userId = '@$effectiveUsername:${AppConfig.localHomeserverDomain}';
    final isAdmin = AppConfig.isAdminUser(userId);

    try {
      final client = await matrix.getLoginClient(suppressNavigation: true);
      client.homeserver =
          AppConfig.resolveHomeserverUri(AppConfig.localHomeserverUrl);

      print('REGISTERING VIA LAN: ${client.homeserver}');
      // Generous timeout so registration can complete on the real server
      // (Synapse hashes the password with bcrypt, which is slow). A too-short
      // timeout would silently fall back to the local mock path below and
      // create a phantom account that can never log in.
      await client.register(
        username: effectiveUsername,
        password: password,
        initialDeviceDisplayName: PlatformInfos.appDisplayName,
      ).timeout(const Duration(seconds: 30));

      if (effectiveDisplayName.isNotEmpty && client.userID != null) {
        try {
          await client.setProfileField(
            client.userID!,
            'displayname',
            {'displayname': effectiveDisplayName},
          );
        } catch (_) {}
      }

      if (!mounted) return;

      if (isAdmin) {
        await AccessControl.setUserStatus(userId, AccessStatus.approved);
        await AccessControl.setUserEmail(userId, email);
        // Set approval status in Matrix account data for persistence
        if (mounted) {
          await AccessControl.setUserAccountDataStatus(
            client,
            userId,
            AccessStatus.approved,
          );
        }
        if (mounted) context.go('/rooms/settings/admin');
      } else {
        // Store in unified pending-users queue.
        await AccessControl.addPendingUser(
          userId: userId,
          displayName: effectiveDisplayName,
          email: email,
        );
        if (mounted) context.go('/access-pending', extra: true);
      }
    } catch (e) {
      Logs().w('[Register] Registration failed', e);

      // Matrix-level rejection (e.g. username taken, weak password) that
      // is NOT a network error — show the server message to the user.
      if (e is MatrixException && !_isNetworkError(e)) {
        if (mounted) {
          setState(() {
            _loading = false;
            _nameError = e.errorMessage;
          });
        }
        return;
      }

      // Everything else (network errors, timeouts, unknown failures) →
      // fall back to local mock registration so the user is never stuck.
      await _mockRegister(userId, email, effectiveDisplayName);
    }
  }

  /// Creates a local mock client and stores the user as pending — no server
  /// needed. Always completes within a bounded time so the UI never hangs.
  Future<void> _mockRegister(
    String userId,
    String email,
    String displayName,
  ) async {
    if (!mounted) return;

    final matrix = Matrix.of(context);

    final client = await ClientManager.createClient(
      'mock-${DateTime.now().millisecondsSinceEpoch}',
      matrix.store,
    );
    client.accessToken = kOfflineAccessToken;
    client.setUserId(userId);
    client.homeserver =
        AppConfig.resolveHomeserverUri(AppConfig.localHomeserverUrl);
    // Persist the offline session so it survives a web page refresh.
    await client.writeSessionBackup();

    // Ensure the login-state listener is set before we trigger it.
    final completer = Completer<void>();
    final sub = client.onLoginStateChanged.stream.listen((state) {
      if (state == LoginState.loggedIn && !completer.isCompleted) {
        completer.complete();
      }
    });

    if (!matrix.widget.clients.contains(client)) {
      matrix.widget.clients.add(client);
    }
    ClientManager.addClientNameToStore(client.clientName, matrix.store);
    matrix.setActiveClient(client);

    client.onLoginStateChanged.add(LoginState.loggedIn);
    await completer.future.timeout(
      const Duration(seconds: 2),
      onTimeout: () {},
    );
    await sub.cancel();

    // Store in unified pending-users queue.
    await AccessControl.addPendingUser(
      userId: userId,
      displayName: displayName,
      email: email,
    );

    // Fire-and-forget: notify admin panel over LAN. Never blocks the UI.
    _notifyLanAdmin(userId, displayName, email);

    if (!mounted) return;
    setState(() => _loading = false);

    // Warn clearly: this account exists only on this device. It was NOT
    // created on the server, so it can never be used to log in.
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        showCloseIcon: true,
        duration: const Duration(seconds: 8),
        content: Text(
          'Could not reach the server, so this account was created only '
          'on this device and cannot be used to log in yet. Connect to '
          'the clinic network and register again to create a real account.',
        ),
      ),
    );

    context.go('/access-pending', extra: true);
  }

  /// Fire-and-forget HTTP POST to the admin panel's LAN server.
  /// Completely non-blocking — errors are silently logged.
  ///
  /// Uses the platform-aware base URL (see [LocalLanServer.lanApiBase]):
  /// HTTPS on the LAN server port on mobile/native, HTTP on the LAN
  /// HTTP port on web — so the request never hits a Mixed-Content /
  /// self-signed-TLS block.
  void _notifyLanAdmin(String userId, String displayName, String email) {
    final uri = Uri.parse('${LocalLanServer.lanApiBase}/api/register');
    final body = jsonEncode({
      'userId': userId,
      'displayName': displayName,
      'email': email,
      'timestamp': DateTime.now().toIso8601String(),
    });

    print('REGISTERING VIA LAN: $uri');
    Logs().i('[Register] Notifying LAN admin at $uri');
    LocalLanServer.lanHttpClient
        .post(uri, headers: {'Content-Type': 'application/json'}, body: body)
        .timeout(const Duration(seconds: 3))
        .then(
      (response) {
        Logs().i(
          '[Register] LAN admin notified — ${response.statusCode}',
        );
      },
      onError: (e) {
        Logs().w('[Register] LAN admin notify failed (expected if offline)', e);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);

    return LoginScaffold(
      appBar: AppBar(
        leading: _loading ? null : const Center(child: BackButton()),
        automaticallyImplyLeading: !_loading,
        titleSpacing: !_loading ? 0 : null,
        centerTitle: true,
        title: Text(l10n.createNewAccount),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        children: [
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Image.asset(
              'assets/logo/img/logo_standalone.png',
              height: 96,
              fit: BoxFit.contain,
            ),
          ),
          const SizedBox(height: 24),
          Text(
            'Create your CoClinic account',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            l10n.signUpGreeting,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 24),
          TextField(
            readOnly: _loading,
            autocorrect: false,
            autofocus: true,
            controller: _usernameController,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.person_outlined),
              errorText: _nameError,
              errorStyle: const TextStyle(color: Colors.orange),
              hintText: 'e.g. doctor',
              labelText: 'Username (optional)',
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'OR',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            readOnly: _loading,
            autocorrect: false,
            controller: _displayNameController,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.badge_outlined),
              errorText: _nameError,
              errorStyle: const TextStyle(color: Colors.orange),
              hintText: 'e.g. Dr. Smith',
              labelText: 'Display Name (optional)',
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Enter either username or display name',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontStyle: FontStyle.italic,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            readOnly: _loading,
            autocorrect: false,
            keyboardType: TextInputType.emailAddress,
            controller: _emailController,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.email_outlined),
              errorText: _emailError,
              errorStyle: const TextStyle(color: Colors.orange),
              hintText: 'e.g. doctor@clinic.com',
              labelText: 'Email Address',
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            readOnly: _loading,
            autocorrect: false,
            obscureText: !_showPassword,
            controller: _passwordController,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.lock_outlined),
              errorText: _passwordError,
              errorStyle: const TextStyle(color: Colors.orange),
              suffixIcon: IconButton(
                onPressed: _loading
                    ? null
                    : () => setState(() => _showPassword = !_showPassword),
                icon: Icon(
                  _showPassword
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                ),
              ),
              hintText: '******',
              labelText: l10n.password,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            readOnly: _loading,
            autocorrect: false,
            obscureText: !_showPassword,
            controller: _confirmPasswordController,
            textInputAction: TextInputAction.go,
            onSubmitted: (_) => _register(),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.lock_outlined),
              errorText: _confirmPasswordError,
              errorStyle: const TextStyle(color: Colors.orange),
              hintText: '******',
              labelText: 'Confirm Password',
            ),
          ),
          const SizedBox(height: 24),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: theme.colorScheme.primary,
              foregroundColor: theme.colorScheme.onPrimary,
              padding: const EdgeInsets.symmetric(vertical: 16),
            ),
            onPressed: _loading ? null : _register,
            child: _loading
                ? const LinearProgressIndicator()
                : Text(l10n.createNewAccount),
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}

bool _isNetworkError(Object error) {
  final type = error.runtimeType.toString();
  if (type == 'SocketException' ||
      type == 'ClientException' ||
      type.contains('ClientException')) {
    return true;
  }

  if (error is MatrixException) {
    final msg = error.errorMessage.toLowerCase();
    if (msg.contains('network') ||
        msg.contains('connection') ||
        msg.contains('timeout') ||
        msg.contains('unreachable') ||
        msg.contains('fetch') ||
        msg.contains('socket')) {
      return true;
    }
  }

  final message = error.toString().toLowerCase();
  return message.contains('socketexception') ||
      message.contains('clientexception') ||
      message.contains('failed to fetch') ||
      message.contains('failed host lookup') ||
      message.contains('connection refused') ||
      message.contains('connection reset') ||
      message.contains('connection timed out') ||
      message.contains('network is unreachable') ||
      message.contains('no route to host');
}
