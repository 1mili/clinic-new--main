// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Single source of truth for the LAN server defaults, shared by
/// [AppConfig] and the `AppSettings` storage defaults so changing the
/// default IP / host requires editing exactly one place.
///
/// The runtime always prefers `AppSettings.lanServerHost` (persisted in
/// SharedPreferences) over this value, so a clinic can reconfigure its
/// network without recompiling the app.  The default is set to a
/// DNS-resolvable hostname (`clinic.local`) because:
///   - `setup-clinic.ps1` writes a hosts entry for it
///   - mDNS / Bonjour services advertise the machine at `*.local` automatically
///   - IPs change across subnets (192.168.0.x vs 192.168.1.x vs 10.x.x.x)
///   - clients can override in Settings → Advanced → LAN Server Host
abstract class LanConfig {
  /// Default active LAN server hostname/IP.  The PC that runs
  /// `scripts/lan_server.dart` MUST be reachable under this host from
  /// every client device on the clinic network.
  static const String defaultHost = '192.168.1.19';

  /// HTTPS port of the standalone admin server.
  static const String port = '8080';

  /// HTTP port for the standalone server — always [port] + 1.
  /// Web browsers use plain HTTP because they reject self-signed TLS
  /// certificates from JavaScript.
  static const String httpPort = '8081';

  /// Port reserved for the self-hosted push gateway (Matrix Sygnal /
  /// UnifiedPush), used for push-notification delivery from Synapse.
  static const String pushGatewayPort = '8082';

  /// Full push-gateway URL the Synapse homeserver uses to deliver push
  /// notifications. The address must be reachable from the Synapse
  /// container/machine (not from the phones themselves).
  ///
  /// Note: this is the compile-time default.  When deploying, re-run
  /// `setup-clinic.ps1` (it regenerates `scripts/_clinic-env.ps1`,
  /// `.env.clinic` and `.dart-defines.clinic`) and build the apps using
  /// `--dart-define=PUSH_GATEWAY_URL=...` to override this string.
  static const String pushGatewayUrl =
      'http://$defaultHost:$pushGatewayPort/_matrix/push/v1/notify';
}
