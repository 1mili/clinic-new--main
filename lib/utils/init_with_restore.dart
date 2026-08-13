// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:ui';

import 'package:coclinic/config/app_config.dart';
import 'package:coclinic/config/setting_keys.dart';
import 'package:coclinic/l10n/l10n.dart';
import 'package:coclinic/utils/client_manager.dart';
import 'package:coclinic/utils/matrix_sdk_extensions/offline_mode.dart';
import 'package:coclinic/utils/platform_infos.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SessionBackup {
  final String? olmAccount;
  final String accessToken;
  final String userId;
  final String homeserver;
  final String? deviceId;
  final String? deviceName;

  const SessionBackup({
    required this.olmAccount,
    required this.accessToken,
    required this.userId,
    required this.homeserver,
    required this.deviceId,
    this.deviceName,
  });

  factory SessionBackup.fromJsonString(String json) =>
      SessionBackup.fromJson(jsonDecode(json));

  factory SessionBackup.fromJson(Map<String, dynamic> json) => SessionBackup(
    olmAccount: json['olm_account'],
    accessToken: json['access_token'],
    userId: json['user_id'],
    homeserver: json['homeserver'],
    deviceId: json['device_id'],
    deviceName: json['device_name'],
  );

  Map<String, dynamic> toJson() => {
    'olm_account': olmAccount,
    'access_token': accessToken,
    'user_id': userId,
    'homeserver': homeserver,
    'device_id': deviceId,
    if (deviceName != null) 'device_name': deviceName,
  };

  @override
  String toString() => jsonEncode(toJson());
}

extension InitWithRestoreExtension on Client {
  static bool get _usesSecureStorage =>
      PlatformInfos.isMobile || PlatformInfos.isLinux;

  static String _sessionBackupKey(String clientName) =>
      '${AppSettings.applicationName.value}_session_backup_$clientName';

  static Future<String?> _readSessionBackup(String storageKey) async {
    if (_usesSecureStorage) {
      return const FlutterSecureStorage().read(key: storageKey);
    }
    final store = await SharedPreferences.getInstance();
    return store.getString(storageKey);
  }

  static Future<void> _writeSessionBackup(
    String storageKey,
    SessionBackup backup,
  ) async {
    if (_usesSecureStorage) {
      await const FlutterSecureStorage().write(
        key: storageKey,
        value: backup.toString(),
      );
      return;
    }
    final store = await SharedPreferences.getInstance();
    await store.setString(storageKey, backup.toString());
  }

  static Future<void> _deleteSessionBackup(String storageKey) async {
    if (_usesSecureStorage) {
      await const FlutterSecureStorage().delete(key: storageKey);
      return;
    }
    final store = await SharedPreferences.getInstance();
    await store.remove(storageKey);
  }

  static Future<void> deleteSessionBackup(String clientName) async {
    await _deleteSessionBackup(_sessionBackupKey(clientName));
  }

  /// Persists the current session so it can survive a page refresh on web
  /// (where the SDK database is kept in IndexedDB) or an app restart.
  Future<void> writeSessionBackup() async {
    final accessToken = this.accessToken;
    final homeserver = this.homeserver?.toString();
    final userId = userID;
    if (accessToken == null || homeserver == null || userId == null) return;
    Logs().v('Store session in backup');
    await _writeSessionBackup(
      _sessionBackupKey(clientName),
      SessionBackup(
        olmAccount: encryption?.pickledOlmAccount,
        accessToken: accessToken,
        deviceId: deviceID,
        homeserver: homeserver,
        deviceName: deviceName,
        userId: userId,
      ),
    );
  }

  Future<void> initWithRestore({void Function()? onMigration}) async {
    final storageKey = _sessionBackupKey(clientName);

    SessionBackup? sessionBackup;
    try {
      final sessionBackupString = await _readSessionBackup(storageKey);
      if (sessionBackupString != null) {
        sessionBackup = SessionBackup.fromJsonString(sessionBackupString);
      }
    } catch (e, s) {
      Logs().w('Session backup is corrupted', e, s);
    }

    // Offline/mock sessions never have a real homeserver session, so init()
    // would only see an empty database. Reconstruct them directly without
    // touching the network so they survive a web page refresh.
    if (sessionBackup != null &&
        sessionBackup.accessToken == kOfflineAccessToken) {
      accessToken = kOfflineAccessToken;
      setUserId(sessionBackup.userId);
      homeserver = Uri.tryParse(sessionBackup.homeserver);
      onLoginStateChanged.add(LoginState.loggedIn);
      Logs().i('Restored offline session $clientName from backup');
      return;
    }

    try {
      await init(
        onInitStateChanged: (state) {
          if (state == InitState.migratingDatabase) onMigration?.call();
        },
        waitForFirstSync: false,
        waitUntilLoadCompletedLoaded: false,
      );
      if (isLogged()) {
        await writeSessionBackup();
      } else if (sessionBackup != null) {
        // The SDK database has no session (e.g. IndexedDB cleared on web
        // while localStorage survived) — restore from the persisted backup.
        Logs().w(
          'Client $clientName not logged after init, restoring from backup',
        );
        await init(
          newToken: sessionBackup.accessToken,
          newOlmAccount: sessionBackup.olmAccount,
          newDeviceID: sessionBackup.deviceId,
          newDeviceName: sessionBackup.deviceName,
          newHomeserver: Uri.tryParse(sessionBackup.homeserver),
          newUserID: sessionBackup.userId,
          waitForFirstSync: false,
          waitUntilLoadCompletedLoaded: false,
          onInitStateChanged: (state) {
            if (state == InitState.migratingDatabase) onMigration?.call();
          },
        );
        await writeSessionBackup();
      }
    } catch (e, s) {
      Logs().wtf('Client init failed!', e, s);
      final l10n = await lookupL10n(PlatformDispatcher.instance.locale);
      sessionBackup ??= await () async {
        final sessionBackupString = await _readSessionBackup(storageKey);
        return sessionBackupString == null
            ? null
            : SessionBackup.fromJsonString(sessionBackupString);
      }();

      if (sessionBackup == null) {
        ClientManager.sendInitNotification(
          l10n.initAppError,
          l10n.sessionLostBody(AppConfig.newIssueUrl.toString(), e.toString()),
        );
        rethrow;
      }

      try {
        await init(
          newToken: sessionBackup.accessToken,
          newOlmAccount: sessionBackup.olmAccount,
          newDeviceID: sessionBackup.deviceId,
          newDeviceName: sessionBackup.deviceName,
          newHomeserver: Uri.tryParse(sessionBackup.homeserver),
          newUserID: sessionBackup.userId,
          waitForFirstSync: false,
          waitUntilLoadCompletedLoaded: false,
          onInitStateChanged: (state) {
            if (state == InitState.migratingDatabase) onMigration?.call();
          },
        );
        ClientManager.sendInitNotification(
          l10n.initAppError,
          l10n.restoreSessionBody(
            AppConfig.newIssueUrl.toString(),
            e.toString(),
          ),
        );
      } catch (e, s) {
        Logs().wtf('Restore client failed!', e, s);
        ClientManager.sendInitNotification(
          l10n.initAppError,
          l10n.sessionLostBody(AppConfig.newIssueUrl.toString(), e.toString()),
        );
        rethrow;
      }
    }
  }
}

