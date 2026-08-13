// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import 'package:collection/collection.dart';
import 'package:coclinic/config/app_config.dart';
import 'package:coclinic/utils/client_manager.dart';
import 'package:coclinic/utils/notification_background_handler.dart';
import 'package:coclinic/utils/platform_infos.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_html/universal_html.dart' as web;

import 'config/setting_keys.dart';
import 'utils/background_push.dart';
import 'widgets/fluffy_chat_app.dart';

ReceivePort? mainIsolateReceivePort;

bool _vodozemacInitialized = false;

bool isIntegrationTest = false;

void main(List<String> args) {
  isIntegrationTest = args.singleOrNull == 'integration_test';

  // Catch all errors so a blank white screen is impossible.  On web,
  // SharedPreferences, vodozemac WASM, or Matrix SDK init can fail
  // without preventing the login screen from rendering.
  FlutterError.onError = (details) {
    FlutterError.dumpErrorToConsole(details);
    Logs().e('FlutterError', details.exception, details.stack);
  };

  runZonedGuarded(() async {
    try {
      await _startup(args);
    } catch (e, s) {
      Logs().e('Startup failed — rendering fallback UI', e, s);
      // Render a minimal login UI even if everything else failed.
      startGui([], await _safeInitStore());
    }
  }, (e, s) {
    Logs().e('Unhandled zone error', e, s);
  });
}

/// All startup logic, wrapped so any uncaught exception falls through
/// to the catch block above.
Future<void> _startup(List<String> args) async {
  if (PlatformInfos.isAndroid) {
    final port = mainIsolateReceivePort = ReceivePort();
    IsolateNameServer.removePortNameMapping(AppConfig.mainIsolatePortName);
    IsolateNameServer.registerPortWithName(
      port.sendPort,
      AppConfig.mainIsolatePortName,
    );
    await waitForPushIsolateDone().timeout(
      const Duration(seconds: 3),
      onTimeout: () => Logs().w('waitForPushIsolateDone timed out'),
    );
  }

  // Sanitize hash for OIDC:
  if (kIsWeb) {
    try {
      final hash = web.window.location.hash;
      if (hash.isNotEmpty && !hash.startsWith('/')) {
        web.window.location.hash = hash.replaceFirst('#', '#?');
      }
    } catch (_) {}
  }

  WidgetsFlutterBinding.ensureInitialized();

  final store = await _safeInitStore();
  Logs().i('Welcome to ${AppSettings.applicationName.value} <3');

  await AppConfig.resolveLanIp();

  if (!_vodozemacInitialized) {
    try {
      await vod.init(wasmPath: './assets/assets/vodozemac/').timeout(
        const Duration(seconds: 10),
      );
      _vodozemacInitialized = true;
    } catch (e, s) {
      Logs().w('vodozemac init failed — encryption unavailable', e, s);
    }
  }

  Logs().nativeColors = !PlatformInfos.isIOS;
  List<Client> clients;
  try {
    clients = await ClientManager.getClients(store: store).timeout(
      const Duration(seconds: 10),
    );
  } catch (e, s) {
    Logs().w('ClientManager.getClients timed out or failed', e, s);
    clients = [];
  }

  if (PlatformInfos.isAndroid &&
      AppLifecycleState.detached == WidgetsBinding.instance.lifecycleState) {
    for (final client in clients) {
      client.backgroundSync = false;
      client.syncPresence = PresenceType.offline;
    }
    BackgroundPush.clientOnly(clients);
    WidgetsBinding.instance.addObserver(AppStarter(clients, store));
    Logs().i(
      '${AppSettings.applicationName.value} started in background-fetch mode.',
    );
    return;
  }

  Logs().i(
    '${AppSettings.applicationName.value} started in foreground mode. Rendering GUI...',
  );
  startGui(clients, store);
}

/// Safe SharedPreferences initializer that never throws.
Future<SharedPreferences> _safeInitStore() async {
  try {
    return await AppSettings.init();
  } catch (e, s) {
    Logs().w('AppSettings.init failed — using fallback store', e, s);
    // SharedPreferences uses window.localStorage on web, which should
    // never fail in Chrome.  The retry is a safety net.
    return await SharedPreferences.getInstance();
  }
}

/// Fetch the pincode for the applock and start the flutter engine.
Future<void> startGui(List<Client> clients, SharedPreferences store) async {
  // Fetch the pin for the applock if existing for mobile applications.
  String? pin;
  if (PlatformInfos.isMobile) {
    try {
      pin = await const FlutterSecureStorage().read(
        key: 'chat.fluffy.app_lock',
      );
    } catch (e, s) {
      Logs().d('Unable to read PIN from Secure storage', e, s);
    }
  }

  // Preload first client with a safety timeout so the app never hangs
  // on the native splash screen if the database is slow or the homeserver
  // is unreachable.
  final firstClient = clients.firstOrNull;
  if (firstClient != null) {
    const initTimeout = Duration(seconds: 5);
    try {
      await firstClient.roomsLoading?.timeout(initTimeout);
    } catch (_) {
      Logs().w('roomsLoading timed out — proceeding without preloaded rooms');
    }
    try {
      await firstClient.accountDataLoading?.timeout(initTimeout);
    } catch (_) {
      Logs().w(
        'accountDataLoading timed out — proceeding without preloaded '
        'account data',
      );
    }
  }

  runApp(CoClinicApp(clients: clients, pincode: pin, store: store));
}

/// Watches the lifecycle changes to start the application when it
/// is no longer detached.
class AppStarter with WidgetsBindingObserver {
  final List<Client> clients;
  final SharedPreferences store;
  bool guiStarted = false;

  AppStarter(this.clients, this.store);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (guiStarted) return;
    if (state == AppLifecycleState.detached) return;

    Logs().i(
      '${AppSettings.applicationName.value} switches from the detached background-fetch mode to ${state.name} mode. Rendering GUI...',
    );
    // Switching to foreground mode needs to reenable send online sync presence.
    for (final client in clients) {
      client.backgroundSync = true;
      client.syncPresence = PresenceType.online;
    }
    startGui(clients, store);
    // We must make sure that the GUI is only started once.
    guiStarted = true;
  }
}

