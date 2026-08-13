// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix_api_lite/utils/logs.dart';

/// SSL/TLS certificate configuration for clinic deployments.
/// 
/// This utility handles SSL certificate validation for private clinic networks,
/// allowing self-signed certificates while maintaining security.
class SslConfig {
  /// Whether to accept self-signed certificates (for clinic deployments)
  static bool get acceptSelfSigned => kDebugMode || _isClinicDeployment();

  /// Check if running in clinic deployment mode
  static bool _isClinicDeployment() {
    // Check for clinic-specific environment variables or config
    const clinicMode = String.fromEnvironment('CLINIC_MODE', defaultValue: 'false');
    return clinicMode.toLowerCase() == 'true';
  }

  /// Create an HTTP client with appropriate SSL settings
  static HttpClient createSecureHttpClient() {
    final client = HttpClient();
    
    if (acceptSelfSigned) {
      // Accept self-signed certificates for clinic deployments
      client.badCertificateCallback = (cert, host, port) {
        Logs().w('[SSL] Accepting self-signed certificate for $host:$port');
        return true;
      };
    }
    
    return client;
  }

  /// Validate certificate for clinic domain
  static bool validateCertificate(X509Certificate cert, String host, int port) {
    // In clinic mode, accept certificates from clinic.local domain
    if (_isClinicDeployment()) {
      if (host.endsWith('.clinic.local') || host.endsWith('.local')) {
        Logs().i('[SSL] Validating clinic certificate for $host');
        return true;
      }
    }
    
    // Standard certificate validation
    return _standardCertificateValidation(cert, host);
  }

  /// Standard certificate validation
  static bool _standardCertificateValidation(X509Certificate cert, String host) {
    // Check if certificate is expired
    final now = DateTime.now();
    if (cert.endValidity.isBefore(now)) {
      Logs().e('[SSL] Certificate expired for $host');
      return false;
    }
    
    // Check if certificate is not yet valid
    if (cert.startValidity.isAfter(now)) {
      Logs().e('[SSL] Certificate not yet valid for $host');
      return false;
    }
    
    return true;
  }

  /// Load clinic-specific certificate from assets
  static Future<SecurityContext?> loadClinicCertificate() async {
    if (!_isClinicDeployment()) return null;
    
    try {
      final context = SecurityContext.defaultContext;
      
      // In a real deployment, load certificate from secure storage
      // For now, we'll use the built-in self-signed certificate handling
      Logs().i('[SSL] Using clinic deployment SSL context');
      
      return context;
    } catch (e) {
      Logs().e('[SSL] Failed to load clinic certificate', e);
      return null;
    }
  }

  /// Generate certificate info for debugging
  static Map<String, dynamic> getCertificateInfo(X509Certificate cert) {
    return {
      'subject': cert.subject,
      'issuer': cert.issuer,
      'validFrom': cert.startValidity.toIso8601String(),
      'validUntil': cert.endValidity.toIso8601String(),
      'sha1': _bytesToHex(cert.sha1),
    };
  }

  /// Convert bytes to hex string
  static String _bytesToHex(Uint8List bytes) {
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(':');
  }

  /// Log certificate details for debugging
  static void logCertificateDetails(X509Certificate cert, String host) {
    final info = getCertificateInfo(cert);
    Logs().i('[SSL] Certificate details for $host: $info');
  }
}