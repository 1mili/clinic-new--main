// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

class EmailNotifier {
  static const _serviceId = 'service_l7rz5id';
  static const _templateId = 'template_j3yeiv6';
  static const _publicKey = 'NyB2iJDsiar5tqzrk';
  static const _endpoint = 'https://api.emailjs.com/api/v1.0/email/send';

  /// Sends an account-approved email via EmailJS.
  ///
  /// Returns `null` on success.
  /// Returns a human-readable error string on failure.
  static Future<String?> sendApprovalEmail({
    required String userId,
    required String email,
    required String userName,
  }) async {
    Logs().i(
      '[EmailNotifier] Sending approval email to $email '
      'for user $userId ($userName)',
    );

    final body = jsonEncode({
      'service_id': _serviceId,
      'template_id': _templateId,
      'user_id': _publicKey,
      'template_params': {
        'to_email': email,
        'user_id_code': userId,
        'user_name': userName,
      },
    });

    try {
      final response = await http
          .post(
            Uri.parse(_endpoint),
            headers: {'Content-Type': 'application/json'},
            body: body,
          )
          .timeout(const Duration(seconds: 15));

      Logs().i(
        '[EmailNotifier] HTTP ${response.statusCode} — '
        '${response.body}',
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        return null;
      }

      return 'HTTP ${response.statusCode}: ${response.body}';
    } catch (e, s) {
      Logs().w('[EmailNotifier] HTTP request failed', e, s);
      return e.toString();
    }
  }
}
