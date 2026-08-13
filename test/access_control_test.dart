// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:coclinic/config/setting_keys.dart';
import 'package:coclinic/utils/access_control.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    await AppSettings.store.clear();
  });

  group('PendingUser', () {
    test('toJson/fromJson round-trip', () {
      const user = PendingUser(
        userId: '@alice:clinic.com',
        displayName: 'Alice',
        email: 'alice@example.com',
        timestamp: '2026-08-07T10:00:00.000',
      );
      final restored = PendingUser.fromJson(user.toJson());
      expect(restored.userId, '@alice:clinic.com');
      expect(restored.displayName, 'Alice');
      expect(restored.email, 'alice@example.com');
      expect(restored.timestamp, '2026-08-07T10:00:00.000');
    });

    test('fromJson tolerates missing fields', () {
      final restored = PendingUser.fromJson(const {});
      expect(restored.userId, '');
      expect(restored.displayName, '');
      expect(restored.email, '');
      expect(restored.timestamp, '');
    });
  });

  group('AccessControl statuses', () {
    test('setUserStatus / getUserLocalStatus round-trip', () async {
      await AccessControl.setUserStatus(
        '@alice:clinic.com',
        AccessStatus.approved,
      );
      expect(
        AccessControl.getUserLocalStatus('@alice:clinic.com'),
        AccessStatus.approved,
      );

      await AccessControl.setUserStatus(
        '@alice:clinic.com',
        AccessStatus.revoked,
      );
      expect(
        AccessControl.getUserLocalStatus('@alice:clinic.com'),
        AccessStatus.revoked,
      );
    });

    test('unknown users are reported as pending', () {
      expect(
        AccessControl.getUserLocalStatus('@nobody:clinic.com'),
        AccessStatus.pending,
      );
    });

    test('addPendingUser appends and deduplicates by userId', () async {
      await AccessControl.addPendingUser(
        userId: '@bob:clinic.com',
        displayName: 'Bob',
      );
      await AccessControl.addPendingUser(
        userId: '@bob:clinic.com',
        displayName: 'Bob',
      );
      final pending = AccessControl.getPendingUsers();
      expect(pending, hasLength(1));
      expect(pending.single.userId, '@bob:clinic.com');
      expect(pending.single.displayName, 'Bob');
    });

    test('updatePendingUserStatus removes the user from the queue', () async {
      await AccessControl.addPendingUser(userId: '@carol:clinic.com');
      expect(AccessControl.getPendingUsers(), hasLength(1));

      await AccessControl.updatePendingUserStatus(
        '@carol:clinic.com',
        AccessStatus.approved,
      );
      expect(AccessControl.getPendingUsers(), isEmpty);
      expect(
        AccessControl.getUserLocalStatus('@carol:clinic.com'),
        AccessStatus.approved,
      );
    });

    test('emails are stored and retrievable', () async {
      await AccessControl.setUserEmail('@dave:clinic.com', 'dave@example.com');
      expect(
        AccessControl.getUserEmail('@dave:clinic.com'),
        'dave@example.com',
      );
      expect(AccessControl.getUserEmail('@missing:clinic.com'), isNull);
    });

    test('approved user directory and local search', () async {
      await AccessControl.setUserStatus(
        '@eve:clinic.com',
        AccessStatus.approved,
      );
      await AccessControl.setUserStatus(
        '@mallory:clinic.com',
        AccessStatus.approved,
      );

      final ids = AccessControl.getApprovedUserIds();
      expect(ids, containsAll(['@eve:clinic.com', '@mallory:clinic.com']));

      final results = AccessControl.searchLocalDirectory('eve');
      expect(results.map((p) => p.userId), contains('@eve:clinic.com'));
      expect(results.map((p) => p.userId), isNot(contains('@mallory:clinic.com')));

      expect(AccessControl.searchLocalDirectory(''), isEmpty);
    });

    test('getApprovedProfiles excludes the current user', () async {
      await AccessControl.setUserStatus(
        '@self:clinic.com',
        AccessStatus.approved,
      );
      final profiles = AccessControl.getApprovedProfiles(
        currentUserId: '@self:clinic.com',
      );
      expect(profiles, isEmpty);
    });
  });
}
