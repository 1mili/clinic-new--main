// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// The outcome of a patient group-chat creation attempt.
class PatientGroupChatResult {
  const PatientGroupChatResult({
    this.roomId,
    this.warning,
  });

  /// The room ID that was created, or `null` if creation failed completely.
  final String? roomId;

  /// A warning describing a degraded result (e.g. some invites failed), or
  /// `null` when everything succeeded normally.
  final String? warning;

  bool get succeeded => roomId != null;
}

/// Builds the canonical room title for a patient from a free-text input,
/// e.g. "1024" becomes "Patient #1024".
String patientRoomNameFor(String input) {
  final trimmed = input.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.toLowerCase().startsWith('patient')) return trimmed;
  if (trimmed.startsWith('@')) {
    return 'Patient #${trimmed.substring(1).split(':').first}';
  }
  if (trimmed.startsWith('#')) return 'Patient $trimmed';
  return 'Patient #$trimmed';
}

/// Finds an existing joined room named [roomName], or creates a new patient
/// room with that name (with encryption enabled). Returns the room ID to
/// navigate to, or a warning when creation failed.
Future<PatientGroupChatResult> openOrCreatePatientRoom(
  Client client, {
  required String roomName,
}) async {
  for (final room in client.rooms) {
    if (room.membership == Membership.join && room.name == roomName) {
      return PatientGroupChatResult(roomId: room.id);
    }
  }
  final result = await createPatientGroupChat(
    client,
    roomName: roomName,
    inviteIds: const [],
  );
  final room = result.roomId == null ? null : client.getRoomById(result.roomId!);
  if (room != null) {
    try {
      await room.enableEncryption();
    } catch (e, s) {
      debugPrint('openOrCreatePatientRoom enableEncryption failed:\n$e\n$s');
    }
  }
  return result;
}

/// Creates a private patient group chat named [roomName] and invites
/// [inviteIds]. Errors are never rethrown: the exact error is logged with
/// [debugPrint] and returned in [PatientGroupChatResult.warning].
///
/// First tries to create the room with all invites in one request. If that
/// fails (e.g. one selected user is not reachable yet), it creates the room
/// without invites and invites each user individually, so the chat is always
/// available even when some members cannot be invited yet.
Future<PatientGroupChatResult> createPatientGroupChat(
  Client client, {
  required String roomName,
  required List<String> inviteIds,
}) async {
  final invites = inviteIds.where((id) => id != client.userID).toList();

  // Preferred path: create the room with all invites at once.
  try {
    final roomId = await client.createRoom(
      preset: CreateRoomPreset.privateChat,
      isDirect: false,
      name: roomName,
      invite: invites,
      creationContent: {'m.federate': false},
      powerLevelContentOverride: {'events_default': 0},
    );
    return PatientGroupChatResult(roomId: roomId);
  } catch (e, s) {
    debugPrint(
      'createPatientGroupChat (with invites) failed for $roomName:\n$e\n$s',
    );
  }

  // Fallback: create the room anyway, then invite each user individually.
  try {
    final roomId = await client.createRoom(
      preset: CreateRoomPreset.privateChat,
      isDirect: false,
      name: roomName,
      creationContent: {'m.federate': false},
      powerLevelContentOverride: {'events_default': 0},
    );
    final room = client.getRoomById(roomId);
    final failedInvites = <String>[];
    if (room != null) {
      for (final userId in invites) {
        try {
          await room.invite(userId);
        } catch (e, s) {
          failedInvites.add(userId);
          debugPrint(
            'createPatientGroupChat: invite failed for $userId:\n$e\n$s',
          );
        }
      }
    }
    return PatientGroupChatResult(
      roomId: roomId,
      warning: failedInvites.isEmpty
          ? null
          : 'Could not invite: ${failedInvites.join(', ')}',
    );
  } catch (e, s) {
    debugPrint('createPatientGroupChat failed for $roomName:\n$e\n$s');
    return PatientGroupChatResult(warning: e.toString());
  }
}
