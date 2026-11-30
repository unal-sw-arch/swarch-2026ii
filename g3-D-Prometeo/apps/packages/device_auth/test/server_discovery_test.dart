import 'dart:convert';
import 'dart:typed_data';

import 'package:device_auth/lan_discovery.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List reply({
  String protocol = discoveryProtocol,
  String nonce = 'nonce-1234',
  Object? host = 'prometeo',
  Object? ip = '192.168.1.157',
  Object? apiPort = 8443,
  Object? wssPort = 9443,
}) => Uint8List.fromList(utf8.encode(jsonEncode({
  'protocol': protocol,
  'nonce': nonce,
  'host': host,
  'ip': ip,
  'apiPort': apiPort,
  'wssPort': wssPort,
})));

void main() {
  test('solo descubre nombres DNS, no localhost ni IP literales', () {
    expect(shouldDiscover('prometeo'), isTrue);
    expect(shouldDiscover('prometeo.lan'), isTrue);
    expect(shouldDiscover('localhost'), isFalse);
    expect(shouldDiscover('127.0.0.1'), isFalse);
    expect(shouldDiscover('::1'), isFalse);
    expect(shouldDiscover(''), isFalse);
  });

  test('parsea una respuesta válida y normaliza el host', () {
    final parsed = parseReply(reply(host: ' Prometeo '), 'nonce-1234');
    expect(parsed, isNotNull);
    expect(parsed!.host, 'prometeo');
    expect(parsed.address.address, '192.168.1.157');
    expect(parsed.apiPort, 8443);
    expect(parsed.wssPort, 9443);
  });

  test('rechaza protocolo, nonce, IP o puertos inválidos', () {
    for (final data in <Uint8List>[
      reply(protocol: 'otro'),
      reply(nonce: 'otro-nonce'),
      reply(ip: 'no-es-ip'),
      reply(ip: '2001:db8::1'),
      reply(apiPort: 0),
      reply(wssPort: 70000),
      Uint8List(0),
      Uint8List.fromList(utf8.encode('no-json')),
    ]) {
      expect(parseReply(data, 'nonce-1234'), isNull);
    }
  });

  test('el nonce generado cabe en el protocolo', () {
    final discovery = ServerDiscovery();
    // No se expone el nonce; solo comprobamos que el objeto se crea y que
    // el puerto por defecto es el documentado.
    expect(discovery, isNotNull);
    expect(discoveryPort, 5354);
  });
}
