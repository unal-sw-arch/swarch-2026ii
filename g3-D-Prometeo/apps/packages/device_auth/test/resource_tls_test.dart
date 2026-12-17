import 'dart:convert';
import 'dart:io';

import 'package:device_auth/device_auth.dart';
import 'package:device_auth/src/installation.dart';
import 'package:device_auth/src/transport_io.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/memory_storage.dart';

void main() {
  late Directory directory;
  late HttpServer server;
  late String ca;
  var resourceRequests = 0;
  var redirectedRequests = 0;

  setUp(() async {
    directory = await Directory('/tmp/opencode').createTemp('catalog-tls-');
    final generated = await Process.run('openssl', [
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-days',
      '1',
      '-keyout',
      '${directory.path}/key.pem',
      '-out',
      '${directory.path}/cert.pem',
      '-subj',
      '/CN=localhost',
      '-addext',
      'subjectAltName=DNS:localhost',
    ]);
    expect(generated.exitCode, 0, reason: generated.stderr.toString());
    final context = SecurityContext()
      ..useCertificateChain('${directory.path}/cert.pem')
      ..usePrivateKey('${directory.path}/key.pem');
    ca = base64.encode(await File('${directory.path}/cert.pem').readAsBytes());
    server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      context,
    );
    resourceRequests = 0;
    redirectedRequests = 0;
    server.listen((request) async {
      await request.drain<void>();
      if (request.uri.path.endsWith('/login')) {
        request.response.write(
          jsonEncode({
            'token': 'tls-token',
            'token_type': 'DPoP',
            'expiresAt': DateTime.now()
                .toUtc()
                .add(const Duration(hours: 1))
                .toIso8601String(),
            'user': {
              'id': 1,
              'fullName': 'Administrator',
              'username': 'admin',
              'role': 'admin',
            },
          }),
        );
      } else if (request.uri.path == '/redirect-target') {
        redirectedRequests++;
      } else {
        resourceRequests++;
        request.response.statusCode = 307;
        request.response.headers.set('location', '/redirect-target');
      }
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await directory.delete(recursive: true);
  });

  test('resource uses verified TLS and does not follow redirects', () async {
    final transport = createTransport(caCertificateBase64: ca);
    addTearDown(transport.close);
    final client = IdentityClient(
      origin: Uri.parse('https://localhost:${server.port}'),
      clientName: 'admin',
      expectedRole: 'admin',
      storage: MemoryStorage(),
      httpClient: transport,
    );
    final session = await client.login('admin', 'password');
    final response = await client.authenticatedRequest(
      token: session.token,
      method: 'GET',
      path: '/api/v1/catalog',
    );
    expect(response.statusCode, 307);
    expect(resourceRequests, 1);
    expect(redirectedRequests, 0);
  });

  test(
    'untrusted CA and wrong SAN fail before resource credentials are sent',
    () async {
      for (final trusted in [false, true]) {
        final transport = createTransport(
          caCertificateBase64: trusted ? ca : '',
        );
        addTearDown(transport.close);
        final origin = Uri.parse(
          'https://${trusted ? '127.0.0.1' : 'localhost'}:${server.port}',
        );
        final storage = MemoryStorage();
        // Persist a valid installation without making login part of this TLS check.
        storage.value = Installation(
          DeviceKey.generate(),
          token: 'tls-token',
        ).encode('$origin/|admin');
        final client = IdentityClient(
          origin: origin,
          clientName: 'admin',
          expectedRole: 'admin',
          storage: storage,
          httpClient: transport,
        );
        await expectLater(
          client.authenticatedRequest(
            token: 'tls-token',
            method: 'GET',
            path: '/api/v1/catalog',
          ),
          throwsA(
            isA<IdentityException>().having(
              (e) => e.code,
              'code',
              'SERVER_UNAVAILABLE',
            ),
          ),
        );
      }
      expect(resourceRequests, 0);
    },
  );
}
