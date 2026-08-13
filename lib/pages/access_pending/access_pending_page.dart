// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:coclinic/config/app_config.dart';
import 'package:coclinic/l10n/l10n.dart';
import 'package:coclinic/utils/access_control.dart';
import 'package:coclinic/utils/local_lan_server.dart';
import 'package:coclinic/widgets/layouts/login_scaffold.dart';
import 'package:coclinic/widgets/matrix.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

class AccessPendingPage extends StatefulWidget {
  final bool justRegistered;

  const AccessPendingPage({this.justRegistered = false, super.key});

  @override
  State<AccessPendingPage> createState() => _AccessPendingPageState();
}

class _AccessPendingPageState extends State<AccessPendingPage> {
  bool _loggingOut = false;
  bool _checking = false;
  Timer? _statusTimer;

  @override
  void initState() {
    super.initState();
    _startPeriodicCheck();
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    super.dispose();
  }

  void _startPeriodicCheck() {
    _statusTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted && !_loggingOut) {
        _checkStatus(silent: true);
      }
    });
  }

  String? _getUserId() {
    try {
      final matrix = Matrix.of(context);
      return matrix.client.userID;
    } catch (_) {
      return null;
    }
  }

  Future<void> _checkStatus({bool silent = false}) async {
    if (_checking || _loggingOut || !mounted) return;
    setState(() => _checking = true);

    try {
      final userId = _getUserId();
      if (userId == null) {
        if (!silent && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              showCloseIcon: true,
              content: Text(L10n.of(context).checkStatusFailed),
            ),
          );
        }
        if (mounted) setState(() => _checking = false);
        return;
      }

      final status = AccessControl.getUserLocalStatus(userId);

      if (!mounted) return;

      if (status == AccessStatus.approved) {
        _approveAndJoin(userId);
        return;
      }

      if (AccessControl.isRevoked(status)) {
        _statusTimer?.cancel();
        context.go('/access-revoked');
        return;
      }

      // Cross-device fallback: when the user registered offline (mock
      // mode), the approval lives on the PC's SharedPreferences.  Poll
      // the LAN server to detect it.
      if (status == AccessStatus.pending) {
        try {
          final lanStatus = await LocalLanServer.fetchUserStatus(userId);
          if (!mounted) return;
          if (lanStatus == AccessStatus.approved) {
            await AccessControl.setUserStatus(userId, AccessStatus.approved);
            // Set approval status in Matrix account data for persistence
            if (mounted) {
              try {
                final matrix = Matrix.of(context);
                await AccessControl.setUserAccountDataStatus(
                  matrix.client,
                  userId,
                  AccessStatus.approved,
                );
              } catch (e) {
                Logs().w(
                  '[AccessPending] Failed to set account data status for $userId',
                  e,
                );
              }
            }
            _approveAndJoin(userId);
            return;
          }
          if (AccessControl.isRevoked(lanStatus)) {
            await AccessControl.setUserStatus(userId, lanStatus);
            _statusTimer?.cancel();
            if (mounted) context.go('/access-revoked');
            return;
          }
        } catch (_) {}
      }

      // Also check for a room invitation as an approval signal.
      // When the admin approves, they invite the user to the default
      // room; this detects that specific invitation and treats it as
      // approval.  Any other room invite must NOT grant access.
      try {
        final client = Matrix.of(context).client;
        final hasAdminInviteToDefaultRoom = client.rooms.any((room) {
          if (room.membership != Membership.invite) return false;
          final isDefaultRoom =
              room.canonicalAlias == AppConfig.defaultRoomAlias ||
              room.name == AppConfig.defaultRoomName;
          if (!isDefaultRoom) return false;
          final inviteEvent = room.getState(
            EventTypes.RoomMember,
            userId,
          );
          return inviteEvent != null &&
              inviteEvent.senderId == AppConfig.adminUserId;
        });
        if (hasAdminInviteToDefaultRoom) {
          await AccessControl.setUserStatus(userId, AccessStatus.approved);
          // Set approval status in Matrix account data for persistence
          if (mounted) {
            try {
              final matrix = Matrix.of(context);
              await AccessControl.setUserAccountDataStatus(
                matrix.client,
                userId,
                AccessStatus.approved,
              );
            } catch (e) {
              Logs().w(
                '[AccessPending] Failed to set account data status for $userId',
                e,
              );
            }
          }
          _approveAndJoin(userId);
          return;
        }
      } catch (_) {}

      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            showCloseIcon: true,
            content: Text(L10n.of(context).stillPending),
          ),
        );
      }
    } catch (e) {
      Logs().w('[AccessPending] Status check failed', e);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  void _approveAndJoin(String userId) {
    _statusTimer?.cancel();

    // Auto-join the default common room in the background.
    try {
      final client = Matrix.of(context).client;
      AccessControl.autoJoinDefaultRoom(client);
    } catch (_) {}

    // Navigate directly to the main app — no intermediate approved screen.
    if (mounted) {
      context.go('/rooms');
    }
  }

  Future<void> _logoutAndClose() async {
    if (_loggingOut) return;
    setState(() => _loggingOut = true);
    _statusTimer?.cancel();

    final matrix = Matrix.of(context);

    await matrix.logoutActiveClient();

    matrix.clearLoginClientCandidate();

    if (mounted) context.go('/');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);

    return LoginScaffold(
      appBar: AppBar(
        title: Text(l10n.loginPendingApproval),
        centerTitle: true,
        automaticallyImplyLeading: false,
        actions: [
          IconButton(
            icon: _checking
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
            tooltip: l10n.checkStatus,
            onPressed: _checking ? null : _checkStatus,
          ),
        ],
      ),
      body: _buildPendingView(context),
    );
  }

  Widget _buildPendingView(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);

    final title = widget.justRegistered
        ? l10n.registrationSubmitted
        : l10n.loginPendingApproval;
    final description = widget.justRegistered
        ? l10n.registrationSubmittedDescription
        : l10n.loginPendingApprovalDescription;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.hourglass_top_rounded,
              size: 80,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 24),
            Text(
              title,
              style: theme.textTheme.headlineMedium?.copyWith(
                color: theme.colorScheme.onSurface,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            Text(
              description,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            Text(
              l10n.autoCheckEnabled,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
                fontStyle: FontStyle.italic,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 32),
            Icon(
              Icons.admin_panel_settings_outlined,
              size: 48,
              color: theme.colorScheme.outline,
            ),
            const SizedBox(height: 8),
            Text(
              l10n.contactAdministrator,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.outline,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 32),
            FilledButton.icon(
              onPressed: _checking ? null : _checkStatus,
              icon: _checking
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.sync),
              label: Text(l10n.checkStatus),
            ),
            const SizedBox(height: 12),
            _loggingOut
                ? const CircularProgressIndicator.adaptive()
                : OutlinedButton.icon(
                    onPressed: _logoutAndClose,
                    icon: const Icon(Icons.arrow_back),
                    label: Text(l10n.close),
                  ),
          ],
        ),
      ),
    );
  }
}
