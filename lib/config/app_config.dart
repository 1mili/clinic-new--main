// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:ui';

import 'package:coclinic/config/lan_config.dart';
import 'package:coclinic/config/setting_keys.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix_api_lite/utils/logs.dart';

abstract class AppConfig {
  static const String localHomeserverDomain = 'coclinic.com';
  static const int localHomeserverPort = 8008;

  /// Default active LAN server IP. See [LanConfig.defaultHost].
  static const String defaultLanServerHost = LanConfig.defaultHost;
  static const String lanServerPort = LanConfig.port;

  /// HTTP port for the standalone server — always [lanServerPort] + 1.
  /// Web browsers use plain HTTP because they reject self-signed TLS
  /// certificates from JavaScript.
  static const String lanHttpPort = LanConfig.httpPort;

  /// The user-configured active LAN server host, persisted in
  /// SharedPreferences (falls back to [defaultLanServerHost] when empty).
  /// Changing this at runtime updates every `/api/*` call, so switching
  /// Wi-Fi networks does not require recompiling.
  static String getLanServerHost() {
    final stored = AppSettings.lanServerHost.value.trim();
    return stored.isEmpty ? defaultLanServerHost : stored;
  }

  /// Persists a new LAN server host. Empty input resets to the default.
  static Future<void> setLanServerHost(String host) async {
    final trimmed = host.trim();
    String resolved = trimmed.isEmpty ? defaultLanServerHost : trimmed;

    if (resolved != defaultLanServerHost) {
      // Strip scheme if present
      if (resolved.contains('://')) {
        final parsed = Uri.tryParse(resolved);
        if (parsed != null && parsed.host.isNotEmpty) {
          resolved = parsed.host;
        }
      } else {
        // Strip trailing slash
        resolved = resolved.replaceAll(RegExp(r'/+$'), '');
        // Strip port if present
        final match = _hostPortPattern.firstMatch(resolved);
        if (match != null) {
          resolved = match.group(1)!;
        }
      }
    }

    if (resolved.isEmpty) {
      resolved = defaultLanServerHost;
    }

    await AppSettings.lanServerHost.setItem(resolved);
    Logs().i('[AppConfig] LAN server host set to $resolved');
  }

  /// Resolved LAN IP of THIS device — populated by [resolveLanIp] at
  /// startup.  On a PC this is the machine's own LAN IP (used for the
  /// embedded server).  On a mobile device this is the phone's IP and
  /// is NOT used for reaching the remote admin server.
  static String _resolvedLanHost = defaultLanServerHost;

  /// The detected LAN IP of this machine (e.g. "192.168.1.42").
  /// Populated once at startup by [resolveLanIp].
  static String get resolvedLanHost => _resolvedLanHost;

  /// HTTPS base URL for the standalone server — used by native / mobile
  /// clients (badCertificateCallback accepts the self-signed cert).
  /// Always points at the remote LAN server, NOT the local device IP.
  static String get lanAdminApiBase =>
      'https://${getLanServerHost()}:$lanServerPort';

  /// HTTP base URL for the standalone server — used by web / browser
  /// clients (JavaScript cannot accept self-signed certs).
  static String get lanAdminApiBaseHttp =>
      'http://${getLanServerHost()}:$lanHttpPort';

  /// The default homeserver URL shown in the server dialog.
  /// Uses the configured LAN server so it follows the active LAN
  /// server IP (even after the user changes it via settings).
  static String get defaultServerUrl => '${getLanServerHost()}:$lanServerPort';

  /// The user-configurable homeserver URL, persisted in SharedPreferences.
  /// Defaults to [defaultServerUrl]. Mobile devices on the same LAN use this
  /// to reach the Matrix homeserver.
  static String get localHomeserverUrl =>
      AppSettings.defaultHomeserver.value;

  static Future<void> setLocalHomeserverUrl(String url) =>
      AppSettings.defaultHomeserver.setItem(url);

  static bool get _isAndroid =>
      !kIsWeb && Platform.isAndroid;

  /// Scheme used to reach local (LAN / localhost) hosts.
  /// Web browsers reject self-signed certificates, so they must use plain
  /// HTTP; native clients accept them via badCertificateCallback.
  static String get _localScheme => kIsWeb ? 'http' : 'https';

  /// Port used to reach local (LAN / localhost) hosts. Web browsers use
  /// plain HTTP on [lanHttpPort]; native clients use HTTPS on
  /// [lanServerPort].
  static String get _localPort => kIsWeb ? lanHttpPort : lanServerPort;

  /// Matches a schemeless `host[:port]` input, e.g. `clinic.local:8080`,
  /// `192.168.1.5:8008` or `localhost`.
  static final RegExp _hostPortPattern = RegExp(
    r'^([^:/\s]+)(?::(\d{1,5}))?$',
  );

  /// Resolves a homeserver input string to a concrete URI.
  /// - "coclinic.com" → [lanAdminApiBase]
  /// - "[defaultLanServerHost]:[lanServerPort]" or "localhost:8008" → [lanAdminApiBase]
  /// - Any other domain without a scheme → HTTPS
  static Uri resolveHomeserverUri(String input) {
    final trimmed = input.trim();

    // Fast-path: bare domain matching coclinic.com
    if (trimmed == localHomeserverDomain ||
        trimmed == 'http://$localHomeserverDomain' ||
        trimmed == 'https://$localHomeserverDomain') {
      return _localUri;
    }

    final parsed = Uri.tryParse(trimmed);
    final hasScheme = trimmed.contains('://');

    // Uri.parse("clinic.local:8080") treats "clinic.local" as the URI scheme
    // and "8080" as the path, yielding a URI with no host (and IPs can't even
    // start a scheme, so "192.168.1.5:8008" fails to parse at all). Recover
    // the real host and port for such schemeless "host[:port]" inputs so the
    // default LAN server URL resolves to a valid URI.
    String host;
    int port;
    if (parsed != null && parsed.host.isNotEmpty) {
      host = parsed.host;
      port = parsed.port;
    } else {
      final match = _hostPortPattern.firstMatch(trimmed);
      if (match != null) {
        host = match.group(1)!;
        port = int.tryParse(match.group(2) ?? '') ?? 0;
      } else {
        host = parsed?.scheme.isNotEmpty == true ? parsed!.scheme : parsed?.path ?? trimmed;
        port = parsed?.port ?? 0;
      }
    }

    // ------------------------------------------------------------------
    // 1) Plain old "localhost" / "127.0.0.1"
    // ------------------------------------------------------------------
    if (host == 'localhost' || host == '127.0.0.1') {
      final customUrl = localHomeserverUrl;
      if (customUrl != defaultServerUrl) {
        final customParsed = Uri.tryParse(customUrl);
        if (customParsed != null && customParsed.host.isNotEmpty) {
          final customPort = customParsed.port == 0
              ? int.parse(_localPort)
              : customParsed.port;
          final resolvedPort = port == 0 ? customPort : port;
          return Uri.parse('http://${customParsed.host}:$resolvedPort');
        }
      }

      // Android emulator → 10.0.2.2 reaches the host machine.
      if (_isAndroid) {
        return Uri.parse(
          'https://10.0.2.2:${port == 0 ? int.parse(lanServerPort) : port}',
        );
      }
      if (!hasScheme) {
        return Uri.parse('$_localScheme://${getLanServerHost()}:$_localPort');
      }
      return parsed!;
    }

    // ------------------------------------------------------------------
    // 2) LAN IP — this device's detected IP, or the hardcoded server IP.
    //    Always connect directly to the configured admin server.
    // ------------------------------------------------------------------
    if (host == _resolvedLanHost || host == getLanServerHost()) {
      final customUrl = localHomeserverUrl;
      if (customUrl != defaultServerUrl) {
        final customParsed = Uri.tryParse(customUrl);
        if (customParsed != null && customParsed.host.isNotEmpty) {
          final customPort = customParsed.port == 0
              ? int.parse(_localPort)
              : customParsed.port;
          final resolvedPort = port == 0 ? customPort : port;
          return Uri.parse(
            '$_localScheme://${customParsed.host}:$resolvedPort',
          );
        }
      }

      // Not customized — the default "host:8080" string is a sentinel that
      // maps to the LAN admin base. The port depends on the client: browsers
      // use the plain-HTTP port 8081, native clients the HTTPS port 8080.
      return Uri.parse('$_localScheme://${getLanServerHost()}:$_localPort');
    }

    // ------------------------------------------------------------------
    // 3) Everything else
    // ------------------------------------------------------------------
    if (!hasScheme) {
      return Uri(scheme: 'https', host: host, port: port);
    }
    return parsed!;
  }

  static Uri get _localUri {
    // Always use the configured LAN server.
    final customUrl = localHomeserverUrl;
    if (customUrl != defaultServerUrl) {
      final customParsed = Uri.tryParse(customUrl);
      if (customParsed != null && customParsed.host.isNotEmpty) {
        return Uri.parse(
          '$_localScheme://${customParsed.host}:${customParsed.port == 0 ? int.parse(_localPort) : customParsed.port}',
        );
      }
    }
    return Uri.parse('$_localScheme://${getLanServerHost()}:$_localPort');
  }

  static const Color primaryColor = Color(0xFF261386);

  static const Color chatColor = primaryColor;
  static const double messageFontSize = 16.0;
  static const bool allowOtherHomeservers = true;
  static const bool enableRegistration = true;
  static const bool hideTypingUsernames = false;

  static const String inviteLinkPrefix = 'https://matrix.to/#/';
  static const String deepLinkPrefix = 'com.coclinic://chat/';
  static const String schemePrefix = 'matrix:';
  static const String pushNotificationsChannelId = 'CoClinic_push';
  static const String pushNotificationsAppId = 'com.coclinic';
  static const double borderRadius = 16.0;
  static const double spaceBorderRadius = 11.0;
  static const double columnWidth = 360.0;

  static const String enablePushTutorial =
      'https://CoClinic.im/faq/#push_without_google_services';
  static const String encryptionTutorial =
      'https://CoClinic.im/faq/#how_to_use_end_to_end_encryption';
  static const String startChatTutorial =
      'https://CoClinic.im/faq/#how_do_i_find_other_users';
  static const String howDoIGetStickersTutorial =
      'https://CoClinic.im/faq/#how_do_i_get_stickers';
  static const String appId = 'com.coclinic.CoClinic';
  static const String appOpenUrlScheme = 'com.coclinic';
  static const String appSsoUrlScheme = 'com.coclinic.auth';

  static const String sourceCodeUrl =
      'https://github.com/krille-chan/CoClinic';
  static const String supportUrl =
      'https://github.com/krille-chan/CoClinic/issues';
  static const String changelogUrl =
      'https://github.com/krille-chan/CoClinic/blob/main/CHANGELOG.md';

  static const Set<String> defaultReactions = {'👍', '❤️', '😂', '😮', '😢'};

  static final Uri newIssueUrl = Uri(
    scheme: 'https',
    host: 'github.com',
    path: '/krille-chan/CoClinic/issues/new',
  );

  static const String mainIsolatePortName = 'main_isolate';
  static const String pushIsolatePortName = 'push_isolate';
  static const String pushHelperCrashReportKey = 'push_helper_crash_report';

  /// Admin account used to manage the clinic. Override at build time with:
  ///   flutter build ... --dart-define=ADMIN_USER_ID=@admin:your-domain
  static const String adminUserId = String.fromEnvironment(
    'ADMIN_USER_ID',
    defaultValue: '@admin:coclinic.com',
  );

  /// Password accepted by the local/mock login fallback for the admin
  /// account. Override at build time with:
  ///   flutter build ... --dart-define=ADMIN_PASSWORD=your-secret
  static const String adminPassword = String.fromEnvironment(
    'ADMIN_PASSWORD',
    defaultValue: 'admin',
  );
  static bool isAdminUser(String? userId) => userId == adminUserId;

  /// Detect the LAN IP of this machine and cache it.
  /// Called once at startup before runApp.  On failure, falls back to
  /// [lanServerHost].
  static Future<void> resolveLanIp() async {
    if (kIsWeb) return; // NetworkInterface not available on web.
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );
      final candidates = <(int, String)>[];
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (addr.isLoopback) continue;
          if (addr.address.startsWith('169.254.')) continue;
          candidates.add((_scoreIp(addr.address, iface.name), addr.address));
        }
      }
      if (candidates.isNotEmpty) {
        candidates.sort((a, b) => b.$1.compareTo(a.$1));
        _resolvedLanHost = candidates.first.$2;
        Logs().i('[AppConfig] Detected LAN IP: $_resolvedLanHost');
      }
    } catch (e) {
      Logs().w('[AppConfig] LAN IP detection failed, using fallback', e);
    }
  }

  /// Scores an IP address for display priority.  Higher = better.
  /// Deprioritises VMware/VirtualBox/Docker virtual adapters.
  static int _scoreIp(String address, String ifaceName) {
    final name = ifaceName.toLowerCase();
    if (address.startsWith('192.168.190.')) return -30; // VMware
    if (address.startsWith('192.168.56.')) return -30; // VirtualBox
    if (address.startsWith('172.17.')) return -30; // Docker
    if (address.startsWith('172.18.')) return -29; // Docker user-net
    if (name.contains('vmware') ||
        name.contains('virtualbox') ||
        name.contains('vethernet') ||
        name.contains('hyper-v')) {
      return -20;
    }
    if (address.startsWith('192.168.1.')) return 100;
    if (address.startsWith('192.168.0.')) return 95;
    if (address.startsWith('192.168.2.')) return 90;
    if (address.startsWith('192.168.3.')) return 85;
    if (address.startsWith('192.168.')) return 70;
    if (address.startsWith('10.')) return 60;
    return 0;
  }

  /// Default public room that all approved users are auto-joined to.
  static const String defaultRoomAlias = '#general:coclinic.com';
  static const String defaultRoomName = 'CoClinic General';

  /// Returns true when [host] is an IP-address or hostname that belongs to
  /// the local network where self-signed certificates are used.
  static bool isLocalHost(String host) {
    return host == 'localhost' ||
        host == '127.0.0.1' ||
        host == '10.0.2.2' ||
        host.startsWith('192.168.') ||
        host.startsWith('10.') ||
        host.startsWith('172.') ||
        host == 'clinic.local' ||
        host.endsWith('.clinic.local') ||
        host.endsWith('.local');
  }

  /// Returns true when [uri] points at the local LAN setup (the LAN server
  /// or its proxied homeserver). Well-known discovery is skipped for these:
  /// the matrix SDK always queries `https://<host>:443` for
  /// `/.well-known/matrix/client` (dropping the configured port), and no
  /// server listens on port 443 for a LAN address, so the request can only
  /// fail.
  static bool isLocalHomeserver(Uri uri) {
    return isLocalHost(uri.host) || uri.host == getLanServerHost();
  }

  /// HTTP Email API endpoint for sending approval emails.
  ///
  /// Set this to a valid REST URL (e.g. EmailJS, SendGrid, or your own
  /// mail microservice) to enable real email delivery from the client.
  ///
  /// The POST body will be:
  /// ```json
  /// {
  ///   "to_email": "user@example.com",
  ///   "subject": "CoClinic Account Approved!",
  ///   "message": "Your account has been approved by the Admin! ..."
  /// }
  /// ```
  ///
  /// When null, emails are logged locally as a mock fallback.
  static Uri? get emailApiUri => null;
}

