// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../data/environment_constants.dart';
import '../utils/fluffy_chat_tester.dart';
import 'auth_flows.dart';

Future<void> multiAccount(WidgetTester widgetTester) => widgetTester
    .startCoClinicTest()
    .then((tester) => tester._multiAccountAndNotifications());

extension on CoClinicTester {
  Future<void> _multiAccountAndNotifications() async {
    await ensureLoggedIn();

    // Login user 2
    await tapOn(Key('accounts_and_settings_buttons'));
    await tapOn('Add account');
    await login(username: user2Name, password: user2Pw);
    await initCryptoIdentity(username: user2Name);

    // Logout user 2
    await tapOn(Key('accounts_and_settings_buttons'));
    await tapOn(user2Name);
    await tapOn(Key('accounts_and_settings_buttons'));
    await tapOn('Settings');
    await scrollUntilVisible('Logout');
    await tapOn('Logout');
    await tapOn(Key('ok_cancel_alert_dialog_ok_button'));
    await waitFor('One of your clients has been logged out');
  }
}

