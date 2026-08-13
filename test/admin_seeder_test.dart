// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:coclinic/utils/admin_seeder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('seedAdmin returns false without a shared secret (no network call)',
      () async {
    final ok = await AdminSeeder.seedAdmin(
      homeserver: Uri.parse('https://matrix.example.com'),
      sharedSecretOverride: '',
    );
    expect(ok, isFalse);
  });
}
