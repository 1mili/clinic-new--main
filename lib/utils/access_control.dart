// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:coclinic/config/app_config.dart';
import 'package:coclinic/config/setting_keys.dart';
import 'package:coclinic/utils/client_manager.dart';
import 'package:coclinic/utils/init_with_restore.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String kAccessStatusEventType = 'com.coclinic.access_status';

enum AccessStatus {
  unknown,
  pending,
  approved,
  revoked,
  discharged,
}

/// Lightweight registration record stored in the unified pending users queue.
class PendingUser {
  final String userId;
  final String displayName;
  final String email;
  final String timestamp;

  const PendingUser({
    required this.userId,
    this.displayName = '',
    this.email = '',
    String? timestamp,
  }) : timestamp = timestamp ?? '';

  Map<String, dynamic> toJson() => {
    'userId': userId,
    'displayName': displayName,
    'email': email,
    'timestamp': timestamp,
  };

  factory PendingUser.fromJson(Map<String, dynamic> json) => PendingUser(
    userId: json['userId'] as String? ?? '',
    displayName: json['displayName'] as String? ?? '',
    email: json['email'] as String? ?? '',
    timestamp: json['timestamp'] as String? ?? '',
  );
}

abstract class AccessControl {
  static const String _userStatusesKey = 'coclinic_user_statuses';
  static const String _userEmailsKey = 'coclinic_user_emails';
  static const String _pendingUsersKey = 'pending_users_list';
  static const String _approvedUsersKey = 'approved_users_list';

  // ── User statuses (master access-control map) ──────────────────────────

  static Map<String, String> _getUserStatuses() {
    try {
      final store = AppSettings.store;
      final json = store.getString(_userStatusesKey);
      if (json == null || json.isEmpty) return {};
      final decoded = jsonDecode(json);
      return Map<String, String>.from(decoded as Map);
    } catch (_) {
      return {};
    }
  }

  static Future<void> _setUserStatuses(
    Map<String, String> statuses,
  ) async {
    try {
      final store = AppSettings.store;
      final json = jsonEncode(statuses);
      await store.setString(_userStatusesKey, json);
      Logs().i(
        '[AccessControl] Persisted ${statuses.length} user statuses',
      );
    } catch (e, s) {
      Logs().e('[AccessControl] Failed to persist user statuses', e, s);
    }
  }

  static Future<void> setUserStatus(
    String userId,
    AccessStatus status,
  ) async {
    final statuses = _getUserStatuses();
    statuses[userId] = status.name;
    await _setUserStatuses(statuses);

    // Keep the explicit approved_users_list in sync.
    if (status == AccessStatus.approved) {
      await _addToApprovedUsers(userId);
    } else {
      await _removeFromApprovedUsers(userId);
    }

    Logs().i(
      '[AccessControl] Set status for $userId to ${status.name}',
    );
  }

  static AccessStatus getUserLocalStatus(String userId) {
    // Fast path: explicit approved list (maintained by setUserStatus).
    if (_getApprovedUsers().contains(userId)) {
      return AccessStatus.approved;
    }
    final statuses = _getUserStatuses();
    final status = statuses[userId];
    return _parseStatus(status);
  }

  static List<MapEntry<String, AccessStatus>> getAllUserStatuses() {
    final statuses = _getUserStatuses();
    Logs().i(
      '[AccessControl] getAllUserStatuses: ${statuses.length} users — '
      '${statuses.entries.map((e) => '${e.key}=${e.value}').join(', ')}',
    );
    return statuses.entries
        .map((e) => MapEntry(e.key, _parseStatus(e.value)))
        .toList()
      ..sort((a, b) => a.value.index.compareTo(b.value.index));
  }

  static AccessStatus _parseStatus(String? status) {
    switch (status) {
      case 'approved':
      case 'active':
        return AccessStatus.approved;
      case 'revoked':
        return AccessStatus.revoked;
      case 'discharged':
        return AccessStatus.discharged;
      case 'pending':
        return AccessStatus.pending;
      default:
        return AccessStatus.pending;
    }
  }

  // ── Unified pending-users queue ────────────────────────────────────────
  //
  // A JSON array in SharedPreferences keyed by [_pendingUsersKey].
  // Every registration (PC or mobile, online or offline) appends here.
  // The Admin Panel reads from this list for instant visibility.

  static List<PendingUser> _getPendingUsers() {
    try {
      final store = AppSettings.store;
      final json = store.getString(_pendingUsersKey);
      if (json == null || json.isEmpty) return [];
      final list = jsonDecode(json) as List;
      return list
          .map((e) => PendingUser.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _setPendingUsers(List<PendingUser> users) async {
    try {
      final store = AppSettings.store;
      final json = jsonEncode(users.map((u) => u.toJson()).toList());
      await store.setString(_pendingUsersKey, json);
      Logs().i(
        '[AccessControl] Persisted ${users.length} pending users',
      );
    } catch (e, s) {
      Logs().e('[AccessControl] Failed to persist pending users', e, s);
    }
  }

  // ── Approved users list (explicit fast-path store) ─────────────────────
  //
  // A JSON array of user IDs in SharedPreferences keyed by
  // [_approvedUsersKey].  Maintained alongside the master status map
  // so that status checks never accidentally fall through to pending.

  static List<String> _getApprovedUsers() {
    try {
      final store = AppSettings.store;
      final json = store.getString(_approvedUsersKey);
      if (json == null || json.isEmpty) return [];
      final list = jsonDecode(json);
      return List<String>.from(list as List);
    } catch (_) {
      return [];
    }
  }

  static Future<void> _setApprovedUsers(List<String> userIds) async {
    try {
      final store = AppSettings.store;
      await store.setString(_approvedUsersKey, jsonEncode(userIds));
    } catch (e, s) {
      Logs().e('[AccessControl] Failed to persist approved users list', e, s);
    }
  }

  static Future<void> _addToApprovedUsers(String userId) async {
    final approved = _getApprovedUsers();
    if (!approved.contains(userId)) {
      approved.add(userId);
      await _setApprovedUsers(approved);
    }
  }

  static Future<void> _removeFromApprovedUsers(String userId) async {
    final approved = _getApprovedUsers();
    if (approved.remove(userId)) {
      await _setApprovedUsers(approved);
    }
  }

  /// Appends a new registration to the unified pending-users queue.
  /// Also sets the user's status to `pending` in the master map and
  /// stores their email. Safe to call from any device.
  static Future<void> addPendingUser({
    required String userId,
    String displayName = '',
    String email = '',
  }) async {
    try {
      // 1. Add to master status map.
      final statuses = _getUserStatuses();
      if (!statuses.containsKey(userId)) {
        statuses[userId] = AccessStatus.pending.name;
        await _setUserStatuses(statuses);
      }

      // 2. Store email if provided.
      if (email.isNotEmpty) {
        await setUserEmail(userId, email);
      }

      // 3. Append to the unified pending-users queue (deduplicate by userId).
      final pending = _getPendingUsers();
      final alreadyQueued = pending.any((u) => u.userId == userId);
      if (!alreadyQueued) {
        pending.add(
          PendingUser(
            userId: userId,
            displayName: displayName,
            email: email,
            timestamp: DateTime.now().toIso8601String(),
          ),
        );
        await _setPendingUsers(pending);
      }

      Logs().i(
        '[AccessControl] addPendingUser($userId) — '
        'displayName=$displayName, email=$email',
      );
    } catch (e, s) {
      Logs().e('[AccessControl] Failed to add pending user', e, s);
    }
  }

  /// Returns the full unified pending-users list (newest last).
  static List<PendingUser> getPendingUsers() => _getPendingUsers();

  /// Updates the status of a user in the pending-users queue and
  /// the master status map. Removes from the pending queue if status
  /// is no longer `pending`.
  static Future<void> updatePendingUserStatus(
    String userId,
    AccessStatus status,
  ) async {
    await setUserStatus(userId, status);

    if (status != AccessStatus.pending) {
      final pending = _getPendingUsers();
      pending.removeWhere((u) => u.userId == userId);
      await _setPendingUsers(pending);
    }
  }

  /// Sets the approval status in the user's Matrix account data.
  /// This ensures the approval persists across devices and survives local data clearing.
  static Future<void> setUserAccountDataStatus(
    Client client,
    String userId,
    AccessStatus status,
  ) async {
    try {
      await client.setAccountData(
        userId,
        kAccessStatusEventType,
        {'status': status.name},
      );
      Logs().i(
        '[AccessControl] Set account data status for $userId to ${status.name}',
      );
    } catch (e, s) {
      Logs().e(
        '[AccessControl] Failed to set account data status for $userId',
        e,
        s,
      );
    }
  }

  static Future<void> setNewUserPending(String userId) async {
    try {
      final statuses = _getUserStatuses();
      Logs().i(
        '[AccessControl] setNewUserPending($userId) — '
        'current statuses: ${statuses.keys.toList()}',
      );
      if (!statuses.containsKey(userId)) {
        statuses[userId] = AccessStatus.pending.name;
        await _setUserStatuses(statuses);
        Logs().i(
          '[AccessControl] New user $userId set to pending',
        );
      } else {
        Logs().i(
          '[AccessControl] User $userId already in statuses, skipping',
        );
      }

      // Also ensure the user appears in the unified pending queue so the
      // Admin Panel shows them even when registered via login flow.
      final pending = _getPendingUsers();
      if (!pending.any((u) => u.userId == userId)) {
        pending.add(
          PendingUser(userId: userId, timestamp: DateTime.now().toIso8601String()),
        );
        await _setPendingUsers(pending);
      }
    } catch (e, s) {
      Logs().e(
        '[AccessControl] Failed to set pending for $userId',
        e,
        s,
      );
    }
  }

  // ── Email storage ──────────────────────────────────────────────────────

  static Future<void> setUserEmail(String userId, String email) async {
    try {
      final store = AppSettings.store;
      final json = store.getString(_userEmailsKey);
      final emails = json != null && json.isNotEmpty
          ? Map<String, String>.from(jsonDecode(json) as Map)
          : <String, String>{};
      emails[userId] = email;
      await store.setString(_userEmailsKey, jsonEncode(emails));
      Logs().i('[AccessControl] Stored email for $userId');
    } catch (e, s) {
      Logs().e('[AccessControl] Failed to store email for $userId', e, s);
    }
  }

  static String? getUserEmail(String userId) {
    try {
      final store = AppSettings.store;
      final json = store.getString(_userEmailsKey);
      if (json == null || json.isEmpty) return null;
      final emails = Map<String, String>.from(jsonDecode(json) as Map);
      return emails[userId];
    } catch (_) {
      return null;
    }
  }

  // ── Approval checks ────────────────────────────────────────────────────

  static Future<AccessStatus> checkApprovalStatus(Client client) async {
    try {
      final userId = client.userID;

      if (AppConfig.isAdminUser(userId)) {
        return AccessStatus.approved;
      }

      if (userId != null) {
        final localStatus = getUserLocalStatus(userId);
        if (localStatus != AccessStatus.unknown) {
          return localStatus;
        }
      }

      final event = client.accountData[kAccessStatusEventType];
      if (event == null) return AccessStatus.pending;

      final content = event.content;
      final status = content['status'] as String?;
      switch (status) {
        case 'approved':
        case 'active':
          return AccessStatus.approved;
        case 'revoked':
          return AccessStatus.revoked;
        case 'discharged':
          return AccessStatus.discharged;
        case 'pending':
          return AccessStatus.pending;
        default:
          return AccessStatus.pending;
      }
    } catch (e, s) {
      Logs().w('[AccessControl] Unable to check approval status', e, s);
      return AccessStatus.unknown;
    }
  }

  static bool isRevoked(AccessStatus status) =>
      status == AccessStatus.revoked || status == AccessStatus.discharged;

  // ── Approved user directory ────────────────────────────────────────────

  static List<String> getApprovedUserIds() {
    final approvedList = _getApprovedUsers();
    final statuses = _getUserStatuses();
    final fromMap = statuses.entries
        .where((e) => _parseStatus(e.value) == AccessStatus.approved)
        .map((e) => e.key)
        .toList();
    // Merge and deduplicate.
    final all = <String>{...approvedList, ...fromMap};
    return all.toList();
  }

  static List<Profile> getApprovedProfiles({String? currentUserId}) {
    final ids = getApprovedUserIds();
    return ids
        .where((id) => id != currentUserId)
        .map((id) => Profile(userId: id))
        .toList();
  }

  static List<Profile> searchLocalDirectory(
    String query, {
    String? currentUserId,
  }) {
    if (query.isEmpty) return [];
    final lower = query.toLowerCase();
    final ids = getApprovedUserIds();
    return ids
        .where((id) {
          if (id == currentUserId) return false;
          final localpart = id.startsWith('@') ? id.substring(1) : id;
          return localpart.toLowerCase().contains(lower) ||
              id.toLowerCase().contains(lower);
        })
        .map((id) => Profile(userId: id))
        .toList();
  }

  // ── Cross-device sync ──────────────────────────────────────────────────

  static Future<int> syncPendingFromServer(Client client) async {
    var added = 0;
    try {
      const domain = AppConfig.localHomeserverDomain;
      final response = await client.searchUserDirectory(
        domain,
        limit: 50,
      );

      final statuses = _getUserStatuses();
      for (final profile in response.results) {
        final userId = profile.userId;
        if (AppConfig.isAdminUser(userId)) continue;
        if (statuses.containsKey(userId)) continue;

        statuses[userId] = AccessStatus.pending.name;
        added++;
      }

      if (added > 0) {
        await _setUserStatuses(statuses);
        Logs().i(
          '[AccessControl] syncPendingFromServer: discovered $added new users',
        );
      }
    } catch (e, s) {
      Logs().w('[AccessControl] syncPendingFromServer failed', e, s);
    }
    return added;
  }

  // ── Room helpers ───────────────────────────────────────────────────────

  static Future<void> autoJoinDefaultRoom(Client client) async {
    try {
      final existingRoom = client.getRoomByAlias(
        AppConfig.defaultRoomAlias,
      );
      if (existingRoom != null) {
        Logs().i(
          '[AccessControl] Already in default room ${existingRoom.id}',
        );
        return;
      }
      final roomId = await client.joinRoom(
        AppConfig.defaultRoomAlias,
      );
      Logs().i('[AccessControl] Joined default room $roomId');
    } catch (e, s) {
      Logs().w(
        '[AccessControl] Could not join default room '
        '${AppConfig.defaultRoomAlias} (will retry later)',
        e,
        s,
      );
    }
  }

  static Future<bool> inviteToDefaultRoom(
    Client client,
    String userId,
  ) async {
    try {
      var room = client.getRoomByAlias(AppConfig.defaultRoomAlias);
      if (room == null) {
        final roomId = await client.joinRoom(
          AppConfig.defaultRoomAlias,
        );
        room = client.getRoomById(roomId);
      }
      if (room == null) {
        Logs().w(
          '[AccessControl] Could not find default room after joining',
        );
        return false;
      }

      final members = await room.requestParticipants();
      if (members.any((m) => m.id == userId)) {
        Logs().i(
          '[AccessControl] User $userId already in default room',
        );
        return true;
      }

      await room.invite(userId);
      Logs().i(
        '[AccessControl] Invited $userId to default room ${room.id}',
      );
      return true;
    } catch (e, s) {
      Logs().w(
        '[AccessControl] Failed to invite $userId to default room',
        e,
        s,
      );
      return false;
    }
  }

  // ── Data wipe ──────────────────────────────────────────────────────────

  static Future<void> performLocalDataWipe({
    required String clientName,
    required SharedPreferences store,
    required Client client,
  }) async {
    Logs().i(
      '[AccessControl] Performing local data wipe for $clientName...',
    );

    try {
      await client.logout();
    } catch (e, s) {
      Logs().w('[AccessControl] Server-side logout failed (proceeding)', e, s);
    }

    await InitWithRestoreExtension.deleteSessionBackup(clientName);

    if (!kIsWeb) {
      try {
        final appDir = await getApplicationSupportDirectory();
        final dbFile = File('${appDir.path}/$clientName.sqlite');
        if (await dbFile.exists()) {
          await dbFile.delete();
          Logs().i('[AccessControl] Deleted database file for $clientName');
        }
      } catch (e, s) {
        Logs().w('[AccessControl] Failed to delete database file', e, s);
      }
    }

    await ClientManager.removeClientNameFromStore(clientName, store);

    Logs().i('[AccessControl] Local data wipe complete for $clientName');
  }
}
