// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

import 'on_soft_logout.dart';

/// The outcome of a direct-chat creation attempt.
class StartDirectChatResult {
  const StartDirectChatResult({
    this.roomId,
    this.warning,
  });

  /// The room ID that was opened, or `null` if creation failed completely.
  final String? roomId;

  /// A warning describing a degraded result (failed invite, token refresh,
  /// etc.), or `null` when everything succeeded normally.
  final String? warning;

  bool get succeeded => roomId != null;
}

/// Creates or reuses a direct chat with [userId], degrading gracefully:
///
/// 1. [Client.startDirectChat] (preferred; reuses existing DMs, sets up
///    encryption and the `m.direct` mapping). The SDK waits for the new room
///    to appear in the sync by default; we pass `waitForSync: false` and do
///    our own bounded wait instead so this can never hang forever.
/// 2. A standard private room inviting [userId].
/// 3. An empty private room (no invite) so the caller can still open a chat
///    screen when the user is not reachable yet (e.g. no first login).
///
/// The client must be logged in; if the access token is missing it is
/// refreshed once before room creation is attempted. Errors are never
/// rethrown: the exact error (Matrix errcode, network, ...) is logged with
/// [debugPrint] and returned in [StartDirectChatResult.warning].
Future<StartDirectChatResult> startDirectChatWithFallback(
  Client client,
  String userId, {
  Duration directChatTimeout = _directChatTimeout,
  Duration roomSyncWait = _roomSyncWait,
}) async {
  // Ensure the client has valid credentials before invoking createRoom.
  if (client.accessToken == null || !client.isLogged()) {
    try {
      await onSoftLogout(client);
    } catch (e, s) {
      debugPrint('startDirectChatWithFallback: token refresh failed:\n$e\n$s');
      return StartDirectChatResult(warning: _describeError(e));
    }
    if (client.accessToken == null || !client.isLogged()) {
      return const StartDirectChatResult(
        warning: 'No valid access token. Please log in again.',
      );
    }
  }

  // Preferred path: full direct-chat setup (existing DM reuse, encryption,
  // m.direct mapping, invite).
  try {
    final roomId = await client
        .startDirectChat(userId, waitForSync: false)
        .timeout(directChatTimeout);
    await _waitForRoomIfNeeded(client, roomId, timeout: roomSyncWait);
    return StartDirectChatResult(roomId: roomId);
  } catch (e, s) {
    debugPrint('startDirectChat failed for $userId:\n$e\n$s');
  }

  // Fallback 1: a standard private room with the user invited.
  try {
    final roomId = await client.createRoom(
      preset: CreateRoomPreset.privateChat,
      isDirect: true,
      invite: [userId],
    );
    await _waitForRoomIfNeeded(client, roomId, timeout: roomSyncWait);
    await _markAsDirectChatIfPossible(client, roomId, userId);
    return StartDirectChatResult(roomId: roomId);
  } catch (e, s) {
    debugPrint('createRoom with invite failed for $userId:\n$e\n$s');
  }

  // Fallback 2: an empty private room so the caller can still open a chat.
  try {
    final roomId = await client.createRoom(
      preset: CreateRoomPreset.privateChat,
      isDirect: true,
    );
    await _waitForRoomIfNeeded(client, roomId, timeout: roomSyncWait);
    await _markAsDirectChatIfPossible(client, roomId, userId);
    return StartDirectChatResult(
      roomId: roomId,
      warning: 'Could not invite $userId to the chat. '
          'They can be invited once they are available.',
    );
  } catch (e, s) {
    final error = _describeError(e);
    debugPrint('createRoom (empty) failed for $userId:\n$e\n$s');
    return StartDirectChatResult(warning: error);
  }
}

/// Waits for [roomId] to appear in the next sync if it is not known locally
/// yet, so the chat page can resolve it immediately after navigation.
/// Bounded by [timeout]; never throws.
Future<void> _waitForRoomIfNeeded(
  Client client,
  String roomId, {
  required Duration timeout,
}) async {
  if (client.getRoomById(roomId) != null) return;
  try {
    await client.waitForRoomInSync(roomId, join: true).timeout(timeout);
  } on TimeoutException {
    debugPrint('Timed out waiting for room $roomId to appear in sync.');
  } catch (e, s) {
    debugPrint('Waiting for room $roomId in sync failed:\n$e\n$s');
  }
}

/// Marks [roomId] as a direct chat with [userId]. Failure is non-fatal: the
/// room is still usable, it just won't be tagged as a direct chat yet.
Future<void> _markAsDirectChatIfPossible(
  Client client,
  String roomId,
  String userId,
) async {
  try {
    await Room(id: roomId, client: client).addToDirectChat(userId);
  } catch (e, s) {
    debugPrint('addToDirectChat failed for $roomId ($userId):\n$e\n$s');
  }
}

/// Produces a readable description of [error], preferring the Matrix errcode.
String _describeError(Object error) {
  if (error is MatrixException) {
    return '${error.errcode}: ${error.errorMessage}';
  }
  if (error is TimeoutException) {
    return 'Network error: timeout';
  }
  return error.toString();
}

/// Upper bound for a single [Client.startDirectChat] attempt so the loading
/// dialog can never be stuck forever (e.g. when the homeserver never delivers
/// the room through the sync loop).
const Duration _directChatTimeout = Duration(seconds: 30);

/// How long to wait for a freshly created room to show up in the local sync
/// before navigating anyway (the chat page itself waits for the room too).
const Duration _roomSyncWait = Duration(seconds: 10);
