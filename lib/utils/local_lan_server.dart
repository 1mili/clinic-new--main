// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:coclinic/config/app_config.dart';
import 'package:coclinic/utils/access_control.dart';
import 'package:coclinic/utils/lan_http.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

/// Cross-platform LAN communication layer.
///
/// **Desktop** (`flutter run -d windows`):
///   Embeds an `HttpServer` on port 8080 inside the same Dart isolate.
///   [isRunning] is `true`; reads are served from the in-memory queue.
///
/// **Web** (`flutter run -d chrome`):
///   `dart:io HttpServer` is unavailable, so [isRunning] is always
///   `false`.  The admin panel instead polls the *standalone* server
///   (`scripts/lan_server.dart`) via the static HTTP-client methods
///   below.  Mobile devices POST to the same standalone server.
///
///   On web the client uses plain HTTP (port 8081) because browsers
///   reject self-signed TLS certificates from JavaScript.  On native
///   the client uses HTTPS (port 8080) with badCertificateCallback.
///
/// Both paths converge on the same JSON API contract:
///   GET  /health                – health check (returns {"status":"ok"})
///   POST /api/register          – mobile registration
///   GET  /api/pending           – pending users list
///   GET  /api/status/{userId}   – single user status
///   POST /api/approve/{userId}  – approve user
///   POST /api/reject/{userId}   – reject / revoke user
///   GET  /api/server-info       – IP / port discovery
class LocalLanServer {
  static const int port = 8080;

  // ── Embedded server (desktop only) ────────────────────────────────

  static HttpServer? _server;
  static bool get isRunning => _server != null;

  /// In-memory pending queue (populated by embedded server or by HTTP
  /// polling on web).
  static final List<PendingUser> pendingQueue = [];
  static final StreamController<List<PendingUser>> _queueController =
      StreamController<List<PendingUser>>.broadcast();

  static Stream<List<PendingUser>> get onQueueChanged =>
      _queueController.stream;

  static void _enqueue(PendingUser user) {
    final existing = pendingQueue.indexWhere((u) => u.userId == user.userId);
    if (existing >= 0) {
      pendingQueue[existing] = user;
    } else {
      pendingQueue.add(user);
    }
    _queueController.add(List.unmodifiable(pendingQueue));
  }

  static List<PendingUser> mergedPending() {
    // Only ever surface users whose master status is still pending.
    // Users approved/revoked elsewhere (e.g. another device) must not
    // reappear as pending even if a stale LAN fetch still lists them.
    final sp = AccessControl.getPendingUsers();
    final byId = <String, PendingUser>{};
    for (final u in sp) {
      if (AccessControl.getUserLocalStatus(u.userId) != AccessStatus.pending) {
        continue;
      }
      byId[u.userId] = u;
    }
    for (final u in pendingQueue) {
      if (AccessControl.getUserLocalStatus(u.userId) != AccessStatus.pending) {
        continue;
      }
      byId[u.userId] = u;
    }
    return byId.values.toList();
  }

  /// Starts the embedded HTTP(S) server.
  ///
  /// Tries to load a self-signed certificate from
  /// `{data-dir}/cert.pem` / `key.pem` (the same path the standalone
  /// `scripts/lan_server.dart` uses).  If available, serves HTTPS via
  /// [HttpServer.bindSecure]; otherwise falls back to plain HTTP with a
  /// warning.
  ///
  /// On web this is a no-op because `dart:io HttpServer.bind` is
  /// unavailable in the browser sandbox.
  static Future<void> start() async {
    if (_server != null) return;
    if (kIsWeb) return; // Cannot bind ports in a browser.

    try {
      // Attempt to load a certificate for HTTPS.
      final dataDir = Directory(
        Platform.environment['APPDATA'] ??
            '${Platform.environment['HOME'] ?? '.'}/.coclinic',
      );
      final certFile = File('${dataDir.path}/cert.pem');
      final keyFile = File('${dataDir.path}/key.pem');
      SecurityContext? securityContext;
      if (certFile.existsSync() && keyFile.existsSync()) {
        try {
          securityContext = SecurityContext()
            ..useCertificateChain(certFile.path)
            ..usePrivateKey(keyFile.path);
        } catch (e) {
          Logs().w('[LocalLanServer] Failed to load certificate', e);
        }
      }

      if (securityContext != null) {
        _server = await HttpServer.bindSecure(
          InternetAddress.anyIPv4,
          port,
          securityContext,
        );
        Logs().i('[LocalLanServer] Embedded HTTPS server on port $port');
      } else {
        Logs().w(
          '[LocalLanServer] No certificate found — falling back to HTTP. '
          'Run scripts/lan_server.dart for HTTPS.',
        );
        _server = await HttpServer.bind(InternetAddress.anyIPv4, port);
        Logs().i('[LocalLanServer] Embedded HTTP server on port $port');
      }

      _server!.listen((request) async {
        request.response.headers
          ..add('Access-Control-Allow-Origin', '*')
          ..add('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
          ..add(
            'Access-Control-Allow-Headers',
            'Content-Type, Authorization',
          );

        if (request.method == 'OPTIONS') {
          request.response.statusCode = 204;
          await request.response.close();
          return;
        }

        try {
          final path = request.uri.path;

          if (request.method == 'GET' && path == '/health') {
            request.response.statusCode = 200;
            request.response.headers.contentType = ContentType.json;
            request.response.write(jsonEncode({'status': 'ok'}));
            await request.response.close();
          } else if (request.method == 'POST' && path == '/api/register') {
            await _handleRegister(request);
          } else if (request.method == 'GET' && path == '/api/pending') {
            await _handlePending(request);
          } else if (request.method == 'GET' &&
              path.startsWith('/api/status/')) {
            await _handleUserStatus(request);
          } else if (request.method == 'GET' &&
              path == '/api/server-info') {
            await _handleServerInfo(request);
          } else if (request.method == 'POST' &&
              path.startsWith('/api/approve/')) {
            await _handleApprove(request);
          } else if (request.method == 'POST' &&
              path.startsWith('/api/reject/')) {
            await _handleReject(request);
          } else {
            request.response.statusCode = 404;
            request.response.headers.contentType = ContentType.json;
            await request.response.close();
          }
        } catch (e, s) {
          Logs().w('[LocalLanServer] Handler error', e, s);
          request.response.statusCode = 500;
          request.response.headers.contentType = ContentType.json;
          await request.response.close();
        }
      });
    } catch (e, s) {
      Logs().w('[LocalLanServer] Failed to bind port $port', e, s);
      _server = null;
    }
  }

  static Future<void> stop() async {
    final server = _server;
    if (server == null) return;
    _server = null;
    await server.close(force: true);
    Logs().i('[LocalLanServer] Stopped');
  }

  // ── Embedded server handlers ──────────────────────────────────────

  static Future<void> _handleRegister(HttpRequest request) async {
    final body = await utf8.decoder.bind(request).join();
    final data = jsonDecode(body) as Map<String, dynamic>;
    final userId = data['userId'] as String?;
    if (userId == null || userId.isEmpty) {
      request.response.statusCode = 400;
      request.response.headers.contentType = ContentType.json;
      await request.response.close();
      return;
    }
    _enqueue(PendingUser(
      userId: userId,
      displayName: data['displayName'] as String? ?? '',
      email: data['email'] as String? ?? '',
    ));
    await AccessControl.addPendingUser(
      userId: userId,
      displayName: data['displayName'] as String? ?? '',
      email: data['email'] as String? ?? '',
    );
    Logs().i('[LocalLanServer] Registered: $userId');
    request.response.statusCode = 200;
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode({'status': 'ok', 'userId': userId}));
    await request.response.close();
  }

  static Future<void> _handlePending(HttpRequest request) async {
    final pending = mergedPending().map((u) => u.toJson()).toList();
    request.response.statusCode = 200;
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode({'pending': pending}));
    await request.response.close();
  }

  static Future<void> _handleUserStatus(HttpRequest request) async {
    final userId = request.uri.pathSegments.last;
    final status = AccessControl.getUserLocalStatus(userId);
    request.response.statusCode = 200;
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode({'status': status.name}));
    await request.response.close();
  }

  static Future<void> _handleApprove(HttpRequest request) async {
    final userId = request.uri.pathSegments.last;
    await AccessControl.updatePendingUserStatus(
      userId,
      AccessStatus.approved,
    );
    pendingQueue.removeWhere((u) => u.userId == userId);
    _queueController.add(List.unmodifiable(pendingQueue));
    request.response.statusCode = 200;
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode({'status': 'approved', 'userId': userId}));
    await request.response.close();
  }

  static Future<void> _handleReject(HttpRequest request) async {
    final userId = request.uri.pathSegments.last;
    await AccessControl.updatePendingUserStatus(
      userId,
      AccessStatus.revoked,
    );
    pendingQueue.removeWhere((u) => u.userId == userId);
    _queueController.add(List.unmodifiable(pendingQueue));
    request.response.statusCode = 200;
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode({'status': 'revoked', 'userId': userId}));
    await request.response.close();
  }

  static Future<void> _handleServerInfo(HttpRequest request) async {
    request.response.statusCode = 200;
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode({
      'ip': AppConfig.resolvedLanHost,
      'port': port,
      'lanApiBase': AppConfig.lanAdminApiBase,
    }));
    await request.response.close();
  }

  // ── HTTP client methods (all platforms) ────────────────────────────
  //
  // These talk to either the embedded server (desktop) or the
  // standalone `scripts/lan_server.dart` process (web / cross-device).

  /// Lazily-created HTTP client.
  ///
  /// On native platforms the underlying [HttpClient] is configured with
  /// `badCertificateCallback` so that our self-signed certificate is
  /// accepted and the TLS tunnel is still fully encrypted.
  ///
  /// On web the default browser client is returned — users connect via
  /// plain HTTP (port 8081) instead, since browsers reject self-signed
  /// TLS certificates from JavaScript.
  static http.Client? _cachedClient;

  /// Publicly exposed HTTP client configured to accept the CoClinic
  /// self-signed LAN certificate on native platforms.
  static http.Client get lanHttpClient => _httpClient();

  static http.Client _httpClient() {
    if (_cachedClient != null) return _cachedClient!;
    _cachedClient = createLanHttpClient();
    return _cachedClient!;
  }

  /// Circuit-breaker: when the LAN server is unreachable, remember that
  /// and skip all calls for [offlineCooldown] so the app does not spam a
  /// dead server with 3-second timeouts on every poll cycle (common in
  /// offline / mock mode).
  static DateTime? _offlineSince;
  static const Duration offlineCooldown = Duration(seconds: 30);

  static bool get _serverIsOffline =>
      _offlineSince != null &&
      DateTime.now().difference(_offlineSince!) < offlineCooldown;

  static void _markServerReachable() {
    if (_offlineSince != null) {
      Logs().i('[LocalLanServer] LAN server reachable again');
    }
    _offlineSince = null;
  }

  static void _markServerUnreachable() {
    if (_offlineSince == null) {
      Logs().w('[LocalLanServer] LAN server unreachable — '
          'pausing polls for ${offlineCooldown.inSeconds}s');
    }
    _offlineSince ??= DateTime.now();
  }

  static Future<T> _guardedCall<T>(
    T offlineResult,
    Future<T> Function() call,
  ) async {
    if (_serverIsOffline) return offlineResult;
    try {
      final result = await call();
      _markServerReachable();
      return result;
    } catch (e, s) {
      Logs().w('[LocalLanServer] API call failed: $e', e, s);
      _markServerUnreachable();
      return offlineResult;
    }
  }

  /// Platform-aware base URL for the LAN server.
  ///
  /// On web uses plain HTTP (port [AppConfig.lanHttpPort]) because
  /// browsers reject self-signed certs. On native uses HTTPS
  /// (port [AppConfig.lanServerPort]) with badCertificateCallback.
  static String get lanApiBase => kIsWeb
      ? AppConfig.lanAdminApiBaseHttp
      : AppConfig.lanAdminApiBase;

  /// Probes the LAN server health endpoint.
  /// Returns `true` if the server responds with HTTP 200.
  static Future<bool> checkHealth() => _guardedCall(false, () async {
    final uri = Uri.parse('$lanApiBase/health');
    final response =
        await _httpClient().get(uri).timeout(const Duration(seconds: 3));
    return response.statusCode == 200;
  });

  static Future<List<PendingUser>> fetchPendingFromLan() =>
      _guardedCall(const <PendingUser>[], () async {
    final uri = Uri.parse('$lanApiBase/api/pending');
    final response =
        await _httpClient().get(uri).timeout(const Duration(seconds: 3));
    if (response.statusCode != 200) return const <PendingUser>[];
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final list = body['pending'] as List? ?? [];
    return list
        .map((e) => PendingUser.fromJson(e as Map<String, dynamic>))
        .toList();
  });

  static Future<AccessStatus> fetchUserStatus(String userId) =>
      _guardedCall(AccessStatus.unknown, () async {
    final encoded = Uri.encodeComponent(userId);
    final uri = Uri.parse('$lanApiBase/api/status/$encoded');
    final response =
        await _httpClient().get(uri).timeout(const Duration(seconds: 3));
    if (response.statusCode != 200) return AccessStatus.unknown;
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    switch (body['status'] as String?) {
      case 'approved':
        return AccessStatus.approved;
      case 'revoked':
        return AccessStatus.revoked;
      case 'pending':
        return AccessStatus.pending;
      default:
        return AccessStatus.unknown;
    }
  });

  static Future<Map<String, dynamic>?> fetchServerInfo() =>
      _guardedCall<Map<String, dynamic>?>(null, () async {
    final uri = Uri.parse('$lanApiBase/api/server-info');
    final response =
        await _httpClient().get(uri).timeout(const Duration(seconds: 3));
    if (response.statusCode != 200) return null;
    return jsonDecode(response.body) as Map<String, dynamic>;
  });

  static Future<bool> approveUserLan(String userId) =>
      _guardedCall(false, () async {
    final encoded = Uri.encodeComponent(userId);
    final uri = Uri.parse('$lanApiBase/api/approve/$encoded');
    final response =
        await _httpClient().post(uri).timeout(const Duration(seconds: 3));
    return response.statusCode == 200;
  });

  static Future<bool> rejectUserLan(String userId) =>
      _guardedCall(false, () async {
    final encoded = Uri.encodeComponent(userId);
    final uri = Uri.parse('$lanApiBase/api/reject/$encoded');
    final response =
        await _httpClient().post(uri).timeout(const Duration(seconds: 3));
    return response.statusCode == 200;
  });
}
