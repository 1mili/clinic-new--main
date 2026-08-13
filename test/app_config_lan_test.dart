// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:coclinic/config/app_config.dart';
import 'package:coclinic/config/lan_config.dart';
import 'package:coclinic/config/setting_keys.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    await AppSettings.store.clear();
  });

  test('LanConfig is the single source of truth for LAN defaults', () {
    expect(AppConfig.defaultLanServerHost, LanConfig.defaultHost);
    expect(AppConfig.lanServerPort, LanConfig.port);
    expect(AppConfig.lanHttpPort, LanConfig.httpPort);
    expect(AppConfig.getLanServerHost(), LanConfig.defaultHost);
  });

  test('lanServerHost ignores protocol', () async {
    await AppConfig.setLanServerHost('http://192.168.1.100:8080');
    expect(AppConfig.getLanServerHost(), '192.168.1.100');
  });

  test('lanServerHost falls back to the default when nothing is stored', () {
    expect(AppConfig.getLanServerHost(), LanConfig.defaultHost);
  });

  test('lanAdminApiBase uses configured host and port', () async {
    await AppConfig.setLanServerHost('10.0.0.8');
    expect(
      AppConfig.lanAdminApiBase,
      'https://10.0.0.8:${AppConfig.lanServerPort}',
    );
  });

  test('push gateway default points at the LAN push gateway', () {
    expect(
      AppSettings.pushNotificationsGatewayUrl.defaultValue,
      LanConfig.pushGatewayUrl,
    );
  });

  test('setLanServerHost persists, trims, and empty resets to the default',
      () async {
    await AppConfig.setLanServerHost('10.0.0.7');
    expect(AppConfig.getLanServerHost(), '10.0.0.7');

    await AppConfig.setLanServerHost('  10.0.0.9  ');
    expect(AppConfig.getLanServerHost(), '10.0.0.9');

    await AppConfig.setLanServerHost('');
    expect(AppConfig.getLanServerHost(), LanConfig.defaultHost);
  });

  test('resolveHomeserverUri maps bare coclinic.com to the LAN admin base',
      () {
    final uri = AppConfig.resolveHomeserverUri('coclinic.com');
    expect(uri.scheme, 'https');
    expect(uri.host, LanConfig.defaultHost);
    expect(uri.port, int.parse(LanConfig.port));
  });

  test('resolveHomeserverUri maps the LAN server address to https', () {
    final uri = AppConfig.resolveHomeserverUri(
      '${LanConfig.defaultHost}:${LanConfig.port}',
    );
    expect(uri.scheme, 'https');
    expect(uri.host, LanConfig.defaultHost);
    expect(uri.port, int.parse(LanConfig.port));
  });

  test('resolveHomeserverUri adds https to schemeless external domains', () {
    final uri = AppConfig.resolveHomeserverUri('matrix.example.com');
    expect(uri.scheme, 'https');
    expect(uri.host, 'matrix.example.com');
  });

  test('resolveHomeserverUri keeps the port of external host:port inputs', () {
    final uri = AppConfig.resolveHomeserverUri('matrix.example.com:8008');
    expect(uri.scheme, 'https');
    expect(uri.host, 'matrix.example.com');
    expect(uri.port, 8008);
  });

  test('resolveHomeserverUri resolves LAN IPs with a port', () {
    final uri = AppConfig.resolveHomeserverUri('192.168.1.50:8008');
    expect(uri.scheme, 'https');
    expect(uri.host, '192.168.1.50');
    expect(uri.port, 8008);
  });

  test('resolveHomeserverUri maps schemeless localhost to the LAN admin base',
      () {
    final uri = AppConfig.resolveHomeserverUri('localhost:8008');
    expect(uri.scheme, 'https');
    expect(uri.host, LanConfig.defaultHost);
    expect(uri.port, int.parse(LanConfig.port));
  });
}
