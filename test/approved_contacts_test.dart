// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:coclinic/config/setting_keys.dart';
import 'package:coclinic/utils/access_control.dart';
import 'package:coclinic/utils/matrix_sdk_extensions/approved_contacts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'utils/test_client.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    await AppSettings.store.clear();
  });

  test('getApprovedContacts is empty for a fresh client without data',
      () async {
    final client = await prepareTestClient();
    final contacts = getApprovedContacts(client);
    expect(contacts, isEmpty);
  });

  test('getApprovedContacts merges locally approved profiles', () async {
    final client = await prepareTestClient();
    await AccessControl.setUserStatus('@bob:clinic.com', AccessStatus.approved);

    final contacts = getApprovedContacts(client);
    expect(contacts.map((p) => p.userId), contains('@bob:clinic.com'));
  });

  test('getAllAppContacts never throws when the directory search fails',
      () async {
    final client = await prepareTestClient();
    final contacts = await getAllAppContacts(client);
    expect(contacts, isEmpty);
  });
}
