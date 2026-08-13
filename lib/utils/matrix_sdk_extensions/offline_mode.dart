// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart';

/// Access token assigned to locally-created "offline" clients that are
/// logged in without a reachable Matrix server (mock mode).
const String kOfflineAccessToken = 'mock_offline_token';

extension OfflineModeExtension on Client {
  /// True when this client is an offline/mock client — no real server is
  /// connected, so sync status will never complete and network-backed
  /// features are unavailable.
  bool get isOfflineMode => accessToken == kOfflineAccessToken;
}
