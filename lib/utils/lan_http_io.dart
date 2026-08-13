import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// Returns true for hosts that belong to the CoClinic local network
/// where self-signed certificates are used. The LAN server binds HTTPS
/// on the configured LAN host and port (or `10.0.2.2` inside the
/// Android emulator), so we explicitly trust those IP ranges for the
/// TLS handshake.
bool _isLocalLanHost(String host) {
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

http.Client createLanHttpClient() => IOClient(
      HttpClient()
        ..badCertificateCallback =
            (X509Certificate cert, String host, int port) =>
                _isLocalLanHost(host),
    );
