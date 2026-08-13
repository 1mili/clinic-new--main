// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:coclinic/config/isrg_x1.dart';
import 'package:coclinic/config/isrg_x2.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/retry.dart' as retry;

/// Custom HTTP client that adds the ISRG Root certificates used by Let's
/// Encrypt. Older Android versions may not include these roots in their
/// trust store, so we ship them ourselves to ensure TLS connections to
/// Let's Encrypt–signed servers continue to work.
///
/// Also accepts self-signed certificates for local LAN IPs so that the
/// Matrix SDK can connect to the Clinic's local HTTPS server.
class CustomHttpClient {
  static HttpClient _createHttpClient() {
    final context = SecurityContext.defaultContext;

    try {
      context.setTrustedCertificatesBytes(utf8.encode(ISRG_X1));
      context.setTrustedCertificatesBytes(utf8.encode(ISRG_X2));
    } on TlsException catch (e) {
      if (e.osError != null &&
          e.osError!.message.contains('CERT_ALREADY_IN_HASH_TABLE')) {
      } else {
        rethrow;
      }
    }

    final client = HttpClient(context: context);
    client.badCertificateCallback =
        (X509Certificate cert, String host, int port) {
      // Accept self-signed certificates for local LAN IPs and clinic local domains.
      if (host.startsWith('192.168.') ||
          host.startsWith('10.') ||
          host.startsWith('172.') ||
          host == 'localhost' ||
          host == '127.0.0.1' ||
          host == '10.0.2.2' ||
          host == 'clinic.local' ||
          host.endsWith('.clinic.local') ||
          host.endsWith('.local')) {
        return true;
      }
      return false;
    };
    return client;
  }

  static http.Client createHTTPClient() {
    if (kIsWeb) return http.Client();
    return retry.RetryClient(IOClient(_createHttpClient()));
  }
}

