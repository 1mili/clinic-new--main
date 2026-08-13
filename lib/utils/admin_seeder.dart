// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:coclinic/config/app_config.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

class AdminSeeder {
  /// Synapse `registration_shared_secret` from homeserver.yaml.
  ///
  /// Never commit the real secret. Pass it at build time instead:
  ///   flutter build ... --dart-define=REGISTRATION_SHARED_SECRET=your-secret
  /// or supply it directly to [seedAdmin] via [sharedSecretOverride].
  static const String _sharedSecret = String.fromEnvironment(
    'REGISTRATION_SHARED_SECRET',
    defaultValue: '',
  );

  /// Registers the admin account on the Matrix server using the
  /// Synapse admin registration shared-secret API.
  ///
  /// Returns `true` if the account was created or already exists.
  static Future<bool> seedAdmin({
    required Uri homeserver,
    String? sharedSecretOverride,
  }) async {
    final secret = sharedSecretOverride ?? _sharedSecret;
    if (secret.isEmpty) {
      Logs().w(
        '[AdminSeeder] No registration shared secret configured. '
        'Pass --dart-define=REGISTRATION_SHARED_SECRET=... at build time.',
      );
      return false;
    }
    final username = AppConfig.adminUserId.localpart ?? 'admin';
    const password = AppConfig.adminPassword;

    try {
      // 1. Get nonce from the Synapse admin shared-secret endpoint.
      //    (/_matrix/key/v2/server only exposes the server_name, not a
      //    nonce, so it can never be used for registration.)
      final nonceResponse = await http
          .get(Uri.parse('${homeserver.origin}/_synapse/admin/v1/register'))
          .timeout(const Duration(seconds: 10));

      if (nonceResponse.statusCode != 200) {
        Logs().w(
          '[AdminSeeder] Failed to fetch nonce: ${nonceResponse.statusCode}',
        );
        return false;
      }

      final nonceJson = jsonDecode(nonceResponse.body) as Map<String, dynamic>;
      final nonce = nonceJson['nonce'] as String? ?? '';

      // 2. Compute HMAC
      final mac = _computeMac(username, password, nonce, secret);

      // 3. Register via Synapse admin API
      final registerResponse = await http
          .post(
            Uri.parse('${homeserver.origin}/_synapse/admin/v1/register'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'nonce': nonce,
              'username': username,
              'password': password,
              'admin': true,
              'mac': mac,
            }),
          )
          .timeout(const Duration(seconds: 10));

      if (registerResponse.statusCode == 200) {
        Logs().i('[AdminSeeder] Admin account registered successfully');
        return true;
      }

      // 409 = account already exists — that's fine
      if (registerResponse.statusCode == 409) {
        Logs().i('[AdminSeeder] Admin account already exists');
        return true;
      }

      Logs().w(
        '[AdminSeeder] Registration failed: ${registerResponse.statusCode} '
        '${registerResponse.body}',
      );
      return false;
    } catch (e, s) {
      Logs().w('[AdminSeeder] Error seeding admin account', e, s);
      return false;
    }
  }

  static String _computeMac(
    String username,
    String password,
    String nonce,
    String sharedSecret,
  ) {
    final secretBytes = utf8.encode(sharedSecret);
    final input = Uint8List.fromList([
      ...utf8.encode(username),
      0,
      ...utf8.encode(password),
      0,
      ...utf8.encode(nonce),
    ]);
    final hmac = Hmac(sha1, secretBytes);
    final digest = hmac.convert(input);
    return digest.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}
