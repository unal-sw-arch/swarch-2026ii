import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:device_auth/device_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:restaurante_admin/services/admin_identity.dart';
import 'package:restaurante_admin/services/realtime_api/realtime_api.dart';

class MemoryStorage implements SessionStorage {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async => this.value = value;
  @override
  Future<void> delete() async => value = null;
}

class FakeSocket implements RealtimeSocket {
  final controller = StreamController<Object?>();
  final sent = <String>[];
  @override
  int? closeCode;
  @override
  String? closeReason;

  @override
  Stream<Object?> get messages => controller.stream;

  @override
  void send(String message) => sent.add(message);

  @override
  Future<void> close([int code = 1000, String reason = '']) async {
    closeCode = code;
    closeReason = reason;
    if (!controller.isClosed) await controller.close();
  }

  Future<void> serverClose(int code, [String reason = '']) async {
    closeCode = code;
    closeReason = reason;
    if (!controller.isClosed) await controller.close();
  }

  void receive(Object? raw) => controller.add(raw);
}

Map<String, dynamic> segment(String proof, int index) =>
    jsonDecode(
          utf8.decode(
            base64Url.decode(base64Url.normalize(proof.split('.')[index])),
          ),
        )
        as Map<String, dynamic>;

void main() {
  late MemoryStorage storage;
  late IdentityClient identity;
  late FakeSocket socket;
  late List<({Uri uri, Map<String, String> headers, HttpClient? client})>
  connections;
  late RealtimeClient realtime;
  final now = DateTime.utc(2026, 11, 25, 12);

  setUp(() async {
    storage = MemoryStorage();
    connections = [];
    socket = FakeSocket();
    identity = IdentityClient(
      origin: Uri.parse('https://example.test:8443'),
      clientName: 'admin',
      expectedRole: 'admin',
      storage: storage,
      now: () => now,
      httpClient: MockClient((request) async {
        return http.Response(
          jsonEncode({
            'token': 'admin-token',
            'token_type': 'DPoP',
            'expiresAt': now.add(const Duration(hours: 12)).toIso8601String(),
            'user': {
              'id': 1,
              'fullName': 'Administrator',
              'username': 'admin',
              'role': 'admin',
            },
          }),
          200,
        );
      }),
    );
    await identity.login('admin', 'password');
    realtime = RealtimeClient(
      identity: identity,
      origin: Uri.parse('wss://realtime.test:9443'),
      connector: (uri, headers, client) async {
        connections.add((uri: uri, headers: headers, client: client));
        return socket;
      },
    );
  });

  tearDown(() async {
    await realtime.dispose();
  });

  test('connect signs the fixed WSS path with device_auth headers', () async {
    await realtime.connect('admin-token');

    expect(connections, hasLength(1));
    final connection = connections.single;
    expect(
      connection.uri.toString(),
      'wss://realtime.test:9443/api/v1/realtime',
    );
    expect(connection.uri.query, isEmpty);
    expect(connection.uri.toString(), isNot(contains('admin-token')));
    expect(connection.headers['Authorization'], 'DPoP admin-token');
    final claims = segment(connection.headers['DPoP']!, 1);
    expect(claims['htm'], 'GET');
    expect(claims['htu'], 'wss://realtime.test:9443/api/v1/realtime');
    expect(claims['ath'], 'EKTHyfxSBtbzbcaUSoG7b0o8sOJQFK47EubD5ScSKSo');
    expect(realtime.isConnected, isTrue);
  });

  test('dispose rejects and closes a late connector result', () async {
    final pending = Completer<RealtimeSocket>();
    final started = Completer<void>();
    final client = RealtimeClient(
      identity: identity,
      connector: (_, _, _) {
        started.complete();
        return pending.future;
      },
    );
    final opening = client.connect('admin-token');
    final rejected = expectLater(
      opening,
      throwsA(isA<RealtimeStateException>()),
    );
    await started.future;
    await client.dispose();
    // A disposed client never installs a listener on the late socket.
    final drain = socket.messages.listen((_) {});
    pending.complete(socket);
    await rejected;
    expect(socket.closeCode, 1000);
    expect(client.isConnected, isFalse);
    await drain.cancel();
  });

  test('parses only the strict server messages', () async {
    await realtime.connect('admin-token');
    final received = <RealtimeMessage>[];
    final events = <RealtimeEventMessage>[];
    final failures = <RealtimeException>[];
    realtime.messages.listen(received.add);
    realtime.events.listen(events.add);
    realtime.failures.listen(failures.add);

    socket
      ..receive(
        '{"type":"subscribed","hallId":4,"layoutVersion":7,'
        '"permissionsVersion":3}',
      )
      ..receive('{"type":"unsubscribed","hallId":4}')
      ..receive(
        '{"type":"event","event":{"kind":"table.updated","hallId":4,'
        '"entityId":9,"layoutVersion":8}}',
      )
      ..receive('{"type":"error","error":"HALL_FORBIDDEN"}');
    await pumpEventQueue();

    expect(received, hasLength(4));
    final subscribed = received[0] as SubscribedMessage;
    expect(subscribed.hallId, 4);
    expect(subscribed.layoutVersion, 7);
    expect(subscribed.permissionsVersion, 3);
    expect((received[1] as UnsubscribedMessage).hallId, 4);
    final event = received[2] as RealtimeEventMessage;
    expect(event.event['kind'], 'table.updated');
    expect(event.event['hallId'], 4);
    expect(event.event['entityId'], 9);
    expect((received[3] as RealtimeServerErrorMessage).error, 'HALL_FORBIDDEN');
    expect(events.single.event['kind'], 'table.updated');
    expect(failures, isEmpty);
    expect(realtime.isConnected, isTrue);
  });

  test('rejects malformed, binary, oversized and unknown messages', () async {
    await realtime.connect('admin-token');
    final failures = <RealtimeException>[];
    final received = <RealtimeMessage>[];
    realtime.failures.listen(failures.add);
    realtime.messages.listen(received.add);

    socket
      ..receive('not json')
      ..receive([1, 2, 3])
      ..receive(jsonEncode({'type': 'subscribed', 'hallId': 1}))
      ..receive(
        jsonEncode({
          'type': 'event',
          'event': {'kind': 'x'},
          'extra': true,
        }),
      )
      ..receive(jsonEncode({'type': 'unknown'}))
      ..receive(jsonEncode({'type': 'pong'}))
      ..receive('x' * 4097);
    await pumpEventQueue();

    expect(received, isEmpty);
    expect(failures.map((error) => error.code), [
      'INVALID_JSON',
      'BINARY_FRAME',
      'INVALID_MESSAGE',
      'INVALID_MESSAGE',
      'UNKNOWN_MESSAGE',
      'MESSAGE_TOO_LARGE',
    ]);
    expect(failures, everyElement(isA<RealtimeProtocolException>()));
    expect(realtime.isConnected, isTrue);
  });

  test('subscribe and unsubscribe send the exact client contract', () async {
    expect(
      () => realtime.subscribe(1),
      throwsA(
        isA<RealtimeStateException>().having(
          (error) => error.code,
          'code',
          'NOT_CONNECTED',
        ),
      ),
    );
    await realtime.connect('admin-token');
    expect(
      () => realtime.subscribe(0),
      throwsA(
        isA<RealtimeStateException>().having(
          (error) => error.code,
          'code',
          'INVALID_HALL_ID',
        ),
      ),
    );
    realtime
      ..subscribe(7)
      ..unsubscribe(7);
    expect(socket.sent, [
      '{"type":"subscribe","hallId":7}',
      '{"type":"unsubscribe","hallId":7}',
    ]);
  });

  test('server close 4401 is a typed authentication closure', () async {
    await realtime.connect('admin-token');
    final closes = <RealtimeClose>[];
    realtime.closes.listen(closes.add);

    await socket.serverClose(4401);
    await pumpEventQueue();

    expect(closes, hasLength(1));
    expect(closes.single.code, 4401);
    expect(closes.single.kind, RealtimeCloseKind.authentication);
    expect(closes.single.isAuthenticationFailure, isTrue);
    expect(realtime.isConnected, isFalse);
    expect(() => realtime.subscribe(1), throwsA(isA<RealtimeStateException>()));
  });

  test('transport close without a close frame is not authentication', () async {
    await realtime.connect('admin-token');
    final closes = <RealtimeClose>[];
    realtime.closes.listen(closes.add);

    await socket.serverClose(1006);
    await pumpEventQueue();

    expect(closes.single.code, 1006);
    expect(closes.single.kind, RealtimeCloseKind.transport);
    expect(closes.single.isAuthenticationFailure, isFalse);
  });

  test(
    'connection failures are typed and never emit a false connect',
    () async {
      final failing = RealtimeClient(
        identity: identity,
        origin: Uri.parse('wss://realtime.test:9443'),
        connector: (_, _, _) async =>
            throw const SocketException('connection refused'),
      );
      await expectLater(
        failing.connect('admin-token'),
        throwsA(
          isA<RealtimeConnectionException>().having(
            (error) => error.code,
            'code',
            'CONNECT_FAILED',
          ),
        ),
      );
      expect(failing.isConnected, isFalse);
      await failing.dispose();
    },
  );

  test('rejects a token that is not the persisted session', () async {
    await expectLater(
      realtime.connect('stale-token'),
      throwsA(
        isA<RealtimeAuthenticationException>().having(
          (error) => error.code,
          'code',
          'INVALID_SESSION',
        ),
      ),
    );
    expect(connections, isEmpty);
  });

  test('uses the shared administrative identity by default', () {
    expect(RealtimeClient().identity, same(adminIdentity));
  });
}
