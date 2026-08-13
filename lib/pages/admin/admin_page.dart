// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:coclinic/config/app_config.dart';
import 'package:coclinic/l10n/l10n.dart';
import 'package:coclinic/utils/access_control.dart';
import 'package:coclinic/utils/admin_seeder.dart';
import 'package:coclinic/utils/email_notifier.dart';
import 'package:coclinic/utils/local_lan_server.dart';
import 'package:coclinic/widgets/matrix.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

class AdminPage extends StatefulWidget {
  const AdminPage({super.key});

  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  final _bannerKey = GlobalKey<_LanInfoBannerState>();
  List<PendingUser> _pendingUsers = [];
  List<MapEntry<String, AccessStatus>> _allStatuses = [];
  bool _loading = true;
  bool _seeding = false;
  bool _refreshing = false;
  Timer? _refreshTimer;
  String? _approvingUserId;

  @override
  void initState() {
    super.initState();
    LocalLanServer.start();
    _refresh();

    // Poll every 3 seconds: HTTP fetch from LAN server (works on web)
    // or in-memory merge (works on desktop where server is in-process).
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _refresh(),
    );
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    LocalLanServer.stop();
    super.dispose();
  }

  void _loadData() {
    setState(() {
      _pendingUsers = LocalLanServer.mergedPending();
      _allStatuses = AccessControl.getAllUserStatuses();
      _loading = false;
    });
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      if (mounted) {
        try {
          final matrix = Matrix.of(context);
          await AccessControl.syncPendingFromServer(matrix.client);
        } catch (_) {}
      }

      // On web the in-process server is not running, so poll the LAN
      // server's HTTP endpoint for pending users instead of reading
      // the in-memory queue.
      if (!LocalLanServer.isRunning) {
        final lanPending = await LocalLanServer.fetchPendingFromLan();
        // Merge fetched results into the local pending queue so
        // _loadData → mergedPending picks them up. Never re-add users
        // that were already approved/revoked locally.
        for (final user in lanPending) {
          final status = AccessControl.getUserLocalStatus(user.userId);
          if (status != AccessStatus.pending) continue;
          final existing = LocalLanServer.pendingQueue.indexWhere(
            (u) => u.userId == user.userId,
          );
          if (existing >= 0) {
            LocalLanServer.pendingQueue[existing] = user;
          } else {
            LocalLanServer.pendingQueue.add(user);
          }
        }
      }

      if (mounted) _loadData();

      // Re-probe LAN server health so the banner turns green immediately
      // on Refresh without requiring a full page reload.
      if (kIsWeb && mounted) {
        _bannerKey.currentState?._probeServer();
      }
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _seedAdmin() async {
    setState(() => _seeding = true);
    try {
      final homeserver = AppConfig.resolveHomeserverUri('coclinic.com');
      final success = await AdminSeeder.seedAdmin(homeserver: homeserver);
      if (!mounted) return;
      setState(() => _seeding = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          showCloseIcon: true,
          content: Text(
            success
                ? L10n.of(context).seedAdminSuccess
                : L10n.of(context).seedAdminFailure,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _seeding = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          showCloseIcon: true,
          duration: const Duration(seconds: 6),
          content: Text(L10n.of(context).seedAdminNetworkError),
        ),
      );
    }
  }

  Future<void> _approveUser(PendingUser user) async {
    setState(() => _approvingUserId = user.userId);

    // 1. Remove from in-memory LAN queue.
    LocalLanServer.pendingQueue.removeWhere((u) => u.userId == user.userId);

    // 2. Update master status map + SharedPreferences queue.
    await AccessControl.updatePendingUserStatus(
      user.userId,
      AccessStatus.approved,
    );

    // 3. Set approval status in the user's Matrix account data
    //    so it persists across devices and local data clearing.
    if (mounted) {
      try {
        final matrix = Matrix.of(context);
        await AccessControl.setUserAccountDataStatus(
          matrix.client,
          user.userId,
          AccessStatus.approved,
        );
      } catch (e) {
        Logs().w(
          '[Admin] Failed to set account data status for ${user.userId}',
          e,
        );
      }
    }

    // 4. Also notify the standalone LAN server (critical on web where
    //    the in-process server is not running).
    final lanApproved = await LocalLanServer.approveUserLan(user.userId);
    if (!lanApproved) {
      Logs().w(
        '[Admin] Approve POST to LAN server failed for ${user.userId}; '
        'the user may still be reported as pending by the LAN server.',
      );
    }

    _loadData();

    final userName = user.displayName.isNotEmpty
        ? user.displayName
        : (user.userId.startsWith('@')
              ? user.userId.substring(1).split(':').first
              : user.userId);

    if (!mounted) return;

    // 3. Invite the user to the default room on the Matrix server.
    try {
      final matrix = Matrix.of(context);
      await AccessControl.inviteToDefaultRoom(matrix.client, user.userId);
    } catch (e) {
      Logs().w('[Admin] Failed to invite ${user.userId} to default room', e);
    }

    // 4. Send approval email via EmailJS.
    if (user.email.isNotEmpty) {
      final error = await EmailNotifier.sendApprovalEmail(
        userId: user.userId,
        email: user.email,
        userName: userName,
      );
      if (!mounted) return;
      setState(() => _approvingUserId = null);
      if (error == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            showCloseIcon: true,
            content: Text(
              L10n.of(context).approvalEmailSentSuccess(user.email),
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            showCloseIcon: true,
            duration: const Duration(seconds: 8),
            content: Text(L10n.of(context).emailDeliveryFailed),
          ),
        );
      }
    } else {
      if (!mounted) return;
      setState(() => _approvingUserId = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          showCloseIcon: true,
          content: Text(L10n.of(context).userApproved),
        ),
      );
    }
  }

  Future<void> _rejectUser(PendingUser user) async {
    // 1. Remove from in-memory LAN queue.
    LocalLanServer.pendingQueue.removeWhere((u) => u.userId == user.userId);

    // 2. Update master status map + SharedPreferences queue.
    await AccessControl.updatePendingUserStatus(
      user.userId,
      AccessStatus.revoked,
    );

    // 3. Also notify the standalone LAN server.
    LocalLanServer.rejectUserLan(user.userId);

    _loadData();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          showCloseIcon: true,
          content: Text(L10n.of(context).userRejected),
        ),
      );
    }
  }

  Future<void> _revokeUser(String userId) async {
    await AccessControl.setUserStatus(userId, AccessStatus.revoked);
    
    // Set revocation status in the user's Matrix account data
    if (mounted) {
      try {
        final matrix = Matrix.of(context);
        await AccessControl.setUserAccountDataStatus(
          matrix.client,
          userId,
          AccessStatus.revoked,
        );
      } catch (e) {
        Logs().w(
          '[Admin] Failed to set account data status for $userId',
          e,
        );
      }
    }
    
    LocalLanServer.rejectUserLan(userId);
    _loadData();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          showCloseIcon: true,
          content: Text(L10n.of(context).accessRevoked),
        ),
      );
    }
  }

  Future<void> _reactivateUser(String userId) async {
    await AccessControl.setUserStatus(userId, AccessStatus.approved);
    
    // Set approval status in the user's Matrix account data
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
          '[Admin] Failed to set account data status for $userId',
          e,
        );
      }
    }
    
    LocalLanServer.approveUserLan(userId);
    _loadData();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          showCloseIcon: true,
          content: Text(L10n.of(context).userApproved),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final activeUsers = _allStatuses
        .where((u) => u.value == AccessStatus.approved)
        .toList();
    final revokedUsers = _allStatuses
        .where(
          (u) =>
              u.value == AccessStatus.revoked ||
              u.value == AccessStatus.discharged,
        )
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(L10n.of(context).adminPanel),
        leading: Center(
          child: BackButton(onPressed: () => context.go('/rooms/settings')),
        ),
        actions: [
          IconButton(
            icon: _refreshing
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
            tooltip: L10n.of(context).refresh,
            onPressed: _refreshing ? null : _refresh,
          ),
        ],
      ),
      body:
          _loading
              ? const Center(child: CircularProgressIndicator())
              : (_pendingUsers.isEmpty &&
                    activeUsers.isEmpty &&
                    revokedUsers.isEmpty)
              ? _buildEmptyState(theme)
              : RefreshIndicator(
                onRefresh: _refresh,
                child: ListView(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  children: [
                    _LanInfoBanner(key: _bannerKey),
                    _buildActionButtons(context),
                    if (_pendingUsers.isNotEmpty) ...[
                      _SectionHeader(
                        title: L10n.of(context).pendingUsers,
                        count: _pendingUsers.length,
                        color: Colors.orange,
                      ),
                      ..._pendingUsers.map(
                        (user) => _PendingUserTile(
                          user: user,
                          approving: _approvingUserId == user.userId,
                          onApprove: () => _approveUser(user),
                          onReject: () => _rejectUser(user),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (activeUsers.isNotEmpty) ...[
                      _SectionHeader(
                        title: L10n.of(context).approvedUsers,
                        count: activeUsers.length,
                        color: Colors.green,
                      ),
                      ...activeUsers.map(
                        (entry) => _UserTile(
                          userId: entry.key,
                          status: entry.value,
                          onRevoke: () => _revokeUser(entry.key),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (revokedUsers.isNotEmpty) ...[
                      _SectionHeader(
                        title: L10n.of(context).revokedUsers,
                        count: revokedUsers.length,
                        color: Colors.red,
                      ),
                      ...revokedUsers.map(
                        (entry) => _UserTile(
                          userId: entry.key,
                          status: entry.value,
                          onReactivate: () => _reactivateUser(entry.key),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
    );
  }

  Widget _buildEmptyState(ThemeData theme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.admin_panel_settings_outlined,
              size: 64,
              color: theme.colorScheme.outline,
            ),
            const SizedBox(height: 16),
            Text(
              L10n.of(context).noUsersRegistered,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.outline,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _seeding ? null : _seedAdmin,
              icon: _seeding
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.person_add_alt_1),
              label: Text(L10n.of(context).seedAdminAccount),
            ),
            const SizedBox(height: 8),
            Text(
              L10n.of(context).seedAdminAccountDescription,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionButtons(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: OutlinedButton.icon(
        onPressed: _seeding ? null : _seedAdmin,
        icon: _seeding
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.person_add_alt_1, size: 18),
        label: Text(L10n.of(context).seedAdminAccount),
      ),
    );
  }
}

// ── Section header ────────────────────────────────────────────────────────

class _SectionHeader extends StatelessWidget {
  final String title;
  final int count;
  final Color color;

  const _SectionHeader({
    required this.title,
    required this.count,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Text(
            '$title ($count)',
            style: theme.textTheme.titleSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Pending user tile (from merged queue) ─────────────────────────────────

class _PendingUserTile extends StatelessWidget {
  final PendingUser user;
  final bool approving;
  final VoidCallback onApprove;
  final VoidCallback onReject;

  const _PendingUserTile({
    required this.user,
    this.approving = false,
    required this.onApprove,
    required this.onReject,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final localpart = user.userId.startsWith('@')
        ? user.userId.substring(1).split(':').first
        : user.userId;
    final displayName = user.displayName.isNotEmpty
        ? user.displayName
        : localpart;

    return ListTile(
      leading: CircleAvatar(
        backgroundColor: theme.colorScheme.surfaceContainerHigh,
        child: Text(
          displayName.isNotEmpty ? displayName[0].toUpperCase() : '?',
          style: TextStyle(
            color: theme.colorScheme.onSurface,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      title: Text(
        displayName,
        style: const TextStyle(fontWeight: FontWeight.w500),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            user.userId,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
            overflow: TextOverflow.ellipsis,
          ),
          if (user.email.isNotEmpty)
            Text(
              user.email,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.primary,
              ),
              overflow: TextOverflow.ellipsis,
            ),
        ],
      ),
      isThreeLine: user.email.isNotEmpty,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: approving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.green,
                    ),
                  )
                : const Icon(Icons.check_circle_outline),
            color: Colors.green,
            tooltip: L10n.of(context).approve,
            onPressed: approving ? null : onApprove,
          ),
          IconButton(
            icon: const Icon(Icons.cancel_outlined),
            color: Colors.red,
            tooltip: L10n.of(context).reject,
            onPressed: onReject,
          ),
        ],
      ),
    );
  }
}

// ── Generic user tile (approved / revoked) ────────────────────────────────

class _UserTile extends StatelessWidget {
  final String userId;
  final AccessStatus status;
  final VoidCallback? onRevoke;
  final VoidCallback? onReactivate;

  const _UserTile({
    required this.userId,
    required this.status,
    this.onRevoke,
    this.onReactivate,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final localpart = userId.localpart ?? userId;

    return ListTile(
      leading: CircleAvatar(
        backgroundColor: theme.colorScheme.surfaceContainerHigh,
        child: Text(
          localpart.isNotEmpty ? localpart[0].toUpperCase() : '?',
          style: TextStyle(
            color: theme.colorScheme.onSurface,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      title: Text(
        localpart,
        style: const TextStyle(fontWeight: FontWeight.w500),
      ),
      subtitle: Text(
        userId,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.outline,
        ),
        overflow: TextOverflow.ellipsis,
      ),
      trailing: _buildActions(context),
    );
  }

  Widget? _buildActions(BuildContext context) {
    if (status == AccessStatus.approved) {
      return IconButton(
        icon: const Icon(Icons.block_outlined),
        color: Colors.red,
        tooltip: L10n.of(context).revokeAccess,
        onPressed: onRevoke,
      );
    }

    if (status == AccessStatus.revoked || status == AccessStatus.discharged) {
      return IconButton(
        icon: const Icon(Icons.replay_outlined),
        color: Colors.green,
        tooltip: L10n.of(context).reactivate,
        onPressed: onReactivate,
      );
    }

    return null;
  }
}

// ── LAN info banner ───────────────────────────────────────────────────────

class _LanInfoBanner extends StatefulWidget {
  const _LanInfoBanner({super.key});

  @override
  State<_LanInfoBanner> createState() => _LanInfoBannerState();
}

class _LanInfoBannerState extends State<_LanInfoBanner> {
  bool? _standaloneReachable;
  bool _probing = false;

  @override
  void initState() {
    super.initState();
    if (kIsWeb) _probeServer();
  }

  /// Probes the LAN server via GET /health, retrying up to 3 times
  /// with 1-second delays for the server to finish starting up.
  Future<void> _probeServer() async {
    if (_probing) return;
    setState(() => _probing = true);
    try {
      for (var attempt = 0; attempt < 3; attempt++) {
        final ok = await LocalLanServer.checkHealth();
        if (ok) {
          if (mounted) setState(() => _standaloneReachable = true);
          return;
        }
        if (attempt < 2) await Future.delayed(const Duration(seconds: 1));
      }
      if (mounted) setState(() => _standaloneReachable = false);
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  /// Opens a dialog to view / update the active LAN server IP, then
  /// re-probes so the banner reflects the new address immediately.
  Future<void> _editServerHost() async {
    final controller = TextEditingController(
      text: AppConfig.getLanServerHost(),
    );
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('LAN Server IP'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'The PC that runs `scripts/lan_server.dart`. '
              'Change this when it gets a new IP (e.g. after switching '
              'Wi-Fi networks).',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: controller,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'LAN Server IP or Hostname',
                hintText: 'e.g. 192.168.1.10 or clinic.local',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              controller.dispose();
              Navigator.of(context).pop(false);
            },
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(context).pop(true);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (saved == true) {
      await AppConfig.setLanServerHost(controller.text);
      if (mounted) setState(() {});
      await _probeServer();
    }
    controller.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lanUrl = AppConfig.lanAdminApiBase;

    // ── Web: probe the standalone server ──────────────────────────────
    if (kIsWeb) {
      final ok = _standaloneReachable == true;
      final unknown = _standaloneReachable == null;
      final bgColor = ok
          ? theme.colorScheme.primaryContainer
          : unknown
              ? theme.colorScheme.surfaceContainerHighest
              : theme.colorScheme.errorContainer;
      final fgColor = ok
          ? theme.colorScheme.onPrimaryContainer
          : unknown
              ? theme.colorScheme.onSurface
              : theme.colorScheme.onErrorContainer;

      return GestureDetector(
        onTap: _probeServer,
        child: Container(
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(
                ok ? Icons.wifi_find : Icons.info_outline,
                size: 20,
                color: fgColor,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ok
                          ? 'LAN Server connected'
                          : _probing
                              ? 'Probing LAN server…'
                              : 'LAN Server setup',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: fgColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      ok
                          ? 'Mobile users: set server to $lanUrl  (tap to refresh)'
                          : 'Run the server so mobile devices can register:\n'
                              'cd scripts && dart run lan_server.dart\n'
                              '(tap to refresh)',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: fgColor,
                      ),
                    ),
                  ],
                ),
              ),
              if (ok)
                IconButton(
                  icon: const Icon(Icons.copy, size: 16),
                  tooltip: 'Copy server URL',
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: lanUrl));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        showCloseIcon: true,
                        content: Text('Copied: $lanUrl'),
                      ),
                    );
                  },
                ),
              IconButton(
                icon: const Icon(Icons.edit_outlined, size: 16),
                tooltip: 'Edit LAN server IP',
                onPressed: _editServerHost,
              ),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: ok
                      ? Colors.green
                      : (unknown
                          ? Colors.grey
                          : (_probing ? Colors.orange : Colors.red)),
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
        ),
      );
    }

    // ── Desktop: embedded server ──────────────────────────────────────
    final serverRunning = LocalLanServer.isRunning;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: serverRunning
            ? theme.colorScheme.primaryContainer
            : theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            serverRunning ? Icons.wifi_find : Icons.error_outline,
            size: 20,
            color: serverRunning
                ? theme.colorScheme.onPrimaryContainer
                : theme.colorScheme.onErrorContainer,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  serverRunning ? 'LAN Server Running' : 'LAN Server offline',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: serverRunning
                        ? theme.colorScheme.onPrimaryContainer
                        : theme.colorScheme.onErrorContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  serverRunning
                      ? 'Mobile users: set server to $lanUrl'
                      : 'Port 8080 may be in use. '
                          'Check firewall / port settings.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: serverRunning
                        ? theme.colorScheme.onPrimaryContainer
                        : theme.colorScheme.onErrorContainer,
                  ),
                ),
              ],
            ),
          ),
          if (serverRunning)
            IconButton(
              icon: const Icon(Icons.copy, size: 16),
              tooltip: 'Copy server URL',
              onPressed: () {
                Clipboard.setData(ClipboardData(text: lanUrl));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    showCloseIcon: true,
                    content: Text('Copied: $lanUrl'),
                  ),
                );
              },
            ),
          IconButton(
            icon: const Icon(Icons.edit_outlined, size: 16),
            tooltip: 'Edit LAN server IP',
            onPressed: _editServerHost,
          ),
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: serverRunning ? Colors.green : Colors.red,
              shape: BoxShape.circle,
            ),
          ),
        ],
      ),
    );
  }
}
