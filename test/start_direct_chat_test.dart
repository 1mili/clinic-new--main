// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:coclinic/utils/matrix_sdk_extensions/start_direct_chat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A fake homeserver that delivers a created room via sync (like a real
/// server would) and records every request so tests can assert behavior.
class _FakeHomeserver extends http.BaseClient {
  _FakeHomeserver(this.fake);

  final FakeMatrixApi fake;
  Client? client;
  int createRoomCalls = 0;
  bool failCreateRoom = false;
  bool failMDirect = false;
  bool deliverRoomInSync = true;
  String? lastCreatedRoomId;

  http.Response _json(Object body, [int status = 200]) {
    return http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );
  }

  http.StreamedResponse _streamed(http.Response res, http.BaseRequest request) {
    return http.StreamedResponse(
      http.ByteStream.fromBytes(res.bodyBytes),
      res.statusCode,
      contentLength: res.contentLength,
      headers: res.headers,
      request: request,
    );
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;

    if (request.method == 'POST' && path.endsWith('/createRoom')) {
      createRoomCalls++;
      if (failCreateRoom) {
        return _streamed(
          _json({'errcode': 'M_FORBIDDEN', 'error': 'simulated failure'}, 403),
          request,
        );
      }
      lastCreatedRoomId = '!testroom_$createRoomCalls:example.invalid';
      return _streamed(_json({'room_id': lastCreatedRoomId!}), request);
    }

    if (request.method == 'POST' && path.endsWith('/keys/query')) {
      return _streamed(_json({'device_keys': {}}), request);
    }

    if (request.method == 'PUT' && path.endsWith('/account_data/m.direct')) {
      if (failMDirect) {
        return _streamed(
          _json({'errcode': 'M_UNKNOWN', 'error': 'simulated failure'}, 500),
          request,
        );
      }
      // Mirror the account-data PUT back through sync, like a real homeserver
      // (and FakeMatrixApi) would, so client.directChats stays up to date.
      final content =
          jsonDecode(utf8.decode((request as http.Request).bodyBytes));
      await client!.database.transaction(() async {
        await client!.handleSync(SyncUpdate(
          nextBatch: '',
          accountData: [BasicEvent(content: content, type: 'm.direct')],
        ));
      });
      return _streamed(_json({}), request);
    }

    if (path.endsWith('/sync')) {
      final timeout = request.url.queryParameters['timeout'];
      if (timeout != null && timeout != '0') {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      Object body;
      if (deliverRoomInSync && lastCreatedRoomId != null) {
        body = {
          'next_batch': 'nb_${DateTime.now().millisecondsSinceEpoch}',
          'rooms': {
            'join': {
              lastCreatedRoomId: {
                'state': {'events': []},
                'timeline': {
                  'events': [],
                  'limited': false,
                  'prev_batch': 'p',
                },
                'ephemeral': {'events': []},
                'account_data': {'events': []},
              },
            },
          },
        };
      } else {
        body = {
          'next_batch': 'empty_${DateTime.now().millisecondsSinceEpoch}',
        };
      }
      return _streamed(_json(body), request);
    }

    return fake.send(request);
  }
}

Future<Client> _makeClient(_FakeHomeserver homeserver) async {
  final database = await MatrixSdkDatabase.init(
    'test',
    database: await databaseFactoryFfi.openDatabase(':memory:'),
    sqfliteFactory: databaseFactoryFfi,
  );
  final client = Client(
    'Start Direct Chat Test',
    httpClient: homeserver,
    database: database,
  );
  addTearDown(() async {
    await client.dispose();
  });
  await client.checkHomeserver(Uri.parse('https://fakeserver.notexisting'));
  await client.login(
    LoginType.mLoginToken,
    identifier: AuthenticationUserIdentifier(user: '@alice:example.invalid'),
    password: '1234',
  );
  client.backgroundSync = true;
  await client.firstSyncReceived;
  homeserver.client = client;
  return client;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('opens a direct chat when the room syncs (single createRoom call)',
      () async {
    final homeserver = _FakeHomeserver(FakeMatrixApi());
    final client = await _makeClient(homeserver);

    final result = await startDirectChatWithFallback(
      client,
      '@bob:example.invalid',
    );

    expect(result.roomId, isNotNull);
    expect(result.warning, isNull);
    expect(homeserver.createRoomCalls, 1);
    expect(client.getRoomById(result.roomId!), isNotNull);
  });

  test('reuses an existing joined direct chat', () async {
    final homeserver = _FakeHomeserver(FakeMatrixApi());
    final client = await _makeClient(homeserver);
    final first = await startDirectChatWithFallback(
      client,
      '@bob:example.invalid',
    );
    expect(first.roomId, isNotNull);

    // Second call should reuse the existing room, not create another one.
    final second = await startDirectChatWithFallback(
      client,
      '@bob:example.invalid',
    );
    expect(second.roomId, first.roomId);
    expect(homeserver.createRoomCalls, 1);
  });

  test('returns a room even when the m.direct update fails', () async {
    final homeserver = _FakeHomeserver(FakeMatrixApi())..failMDirect = true;
    final client = await _makeClient(homeserver);

    final result = await startDirectChatWithFallback(
      client,
      '@bob:example.invalid',
    );

    expect(result.roomId, isNotNull);
    expect(homeserver.createRoomCalls, greaterThanOrEqualTo(1));
  });

  test('never hangs when the created room never appears in sync', () async {
    final homeserver = _FakeHomeserver(FakeMatrixApi())
      ..deliverRoomInSync = false;
    final client = await _makeClient(homeserver);

    final result = await startDirectChatWithFallback(
      client,
      '@bob:example.invalid',
      roomSyncWait: const Duration(milliseconds: 200),
    );

    expect(result.roomId, isNotNull);
    expect(homeserver.createRoomCalls, 1);
  });

  test('returns a warning instead of throwing when createRoom always fails',
      () async {
    final homeserver = _FakeHomeserver(FakeMatrixApi())
      ..failCreateRoom = true;
    final client = await _makeClient(homeserver);

    final result = await startDirectChatWithFallback(
      client,
      '@bob:example.invalid',
    );

    expect(result.roomId, isNull);
    expect(result.warning, isNotNull);
    expect(homeserver.createRoomCalls, 3);
  });
}
