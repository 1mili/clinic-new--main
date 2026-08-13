// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:coclinic/config/app_config.dart';
import 'package:coclinic/utils/access_control.dart';
import 'package:matrix/matrix.dart';

/// Returns the approved users that should appear as contacts for [client].
///
/// Primary source is the shared "default room": the admin invites every
/// approved user there on approval, so the member list stays in sync across
/// all devices via Matrix sync and new approvals appear automatically.
/// Locally known approved users (admin panel preferences) are merged in as a
/// fallback for devices whose sync data is not complete yet.
List<Profile> getApprovedContacts(Client client) {
  final self = client.userID;
  final byId = <String, Profile>{};

  final defaultRoom = client.getRoomByAlias(AppConfig.defaultRoomAlias);
  if (defaultRoom != null && defaultRoom.membership == Membership.join) {
    for (final user in defaultRoom.getParticipants()) {
      final id = user.id;
      if (id == self) continue;
      if (AppConfig.isAdminUser(id)) continue;
      byId[id] = Profile(
        userId: id,
        displayName: user.displayName?.isNotEmpty == true
            ? user.displayName
            : null,
        avatarUrl: user.avatarUrl,
      );
    }
  }

  for (final profile in AccessControl.getApprovedProfiles(
    currentUserId: self,
  )) {
    if (AppConfig.isAdminUser(profile.userId)) continue;
    byId[profile.userId] = profile;
  }

  final contacts = byId.values.toList()
    ..sort(
      (a, b) => (a.displayName ?? a.userId)
          .toLowerCase()
          .compareTo((b.displayName ?? b.userId).toLowerCase()),
    );
  return contacts;
}

/// Returns every user of the app's homeserver as a contact: the shared
/// default-room members plus the full server user directory, deduplicated.
///
/// This is the "everyone is friends with everyone" list — every registered
/// user of the clinic appears here and can be messaged directly.
Future<List<Profile>> getAllAppContacts(Client client) async {
  final self = client.userID;
  final byId = <String, Profile>{};

  void add(Profile profile) {
    if (profile.userId == self) return;
    if (AppConfig.isAdminUser(profile.userId)) return;
    final existing = byId[profile.userId];
    if (existing == null) {
      byId[profile.userId] = profile;
    } else {
      // Prefer the profile that carries a display name / avatar.
      byId[profile.userId] = Profile(
        userId: profile.userId,
        displayName: existing.displayName ?? profile.displayName,
        avatarUrl: existing.avatarUrl ?? profile.avatarUrl,
      );
    }
  }

  for (final profile in getApprovedContacts(client)) {
    add(profile);
  }

  try {
    final response = await client.searchUserDirectory(
      AppConfig.localHomeserverDomain,
      limit: 100,
    );
    for (final profile in response.results) {
      add(profile);
    }
  } catch (e, s) {
    Logs().w('[getAllAppContacts] user directory search failed', e, s);
  }

  final contacts = byId.values.toList()
    ..sort(
      (a, b) => (a.displayName ?? a.userId)
          .toLowerCase()
          .compareTo((b.displayName ?? b.userId).toLowerCase()),
    );
  return contacts;
}
