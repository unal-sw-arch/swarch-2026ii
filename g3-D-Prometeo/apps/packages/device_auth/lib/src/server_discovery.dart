import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Protocolo de descubrimiento LAN de Prometeo.
const discoveryProtocol = 'prometeo-discovery-v1';

/// Puerto UDP de descubrimiento; se puede cambiar al compilar.
const discoveryPort = int.fromEnvironment(
  'PROMETEO_DISCOVERY_PORT',
  defaultValue: 5354,
);

/// Permite desactivar el descubrimiento en builds de diagnóstico.
const discoveryBuildEnabled = bool.fromEnvironment(
  'PROMETEO_DISCOVERY',
  defaultValue: true,
);

const _cacheTtl = Duration(minutes: 5);
const _defaultTimeout = Duration(milliseconds: 1500);

/// Un servidor que respondió al anuncio UDP.
final class DiscoveryReply {
  const DiscoveryReply({
    required this.host,
    required this.address,
    required this.apiPort,
    required this.wssPort,
  });

  final String host;
  final InternetAddress address;
  final int apiPort;
  final int wssPort;
}

/// Descubrimiento compartido por REST y WSS; cachea la IP por host.
final class ServerDiscovery {
  ServerDiscovery({
    this.port = discoveryPort,
    this.timeout = _defaultTimeout,
  });

  static final ServerDiscovery instance = ServerDiscovery();

  final int port;
  final Duration timeout;
  final Map<String, _CachedAddress> _cache = {};
  Future<List<DiscoveryReply>>? _inFlight;

  /// IP anunciada para [host], o null si no hubo respuesta.
  ///
  /// [force] ignora la caché (por ejemplo tras fallar una conexión).
  Future<InternetAddress?> addressFor(String host, {bool force = false}) async {
    if (!discoveryBuildEnabled || !shouldDiscover(host)) return null;
    final key = host.toLowerCase();
    final cached = _cache[key];
    if (!force && cached != null && cached.expires.isAfter(DateTime.now())) {
      return cached.address;
    }
    final replies = await (_inFlight ??= _discover().whenComplete(() {
      _inFlight = null;
    }));
    for (final reply in replies) {
      if (reply.host == key) {
        _cache[key] = _CachedAddress(
          reply.address,
          DateTime.now().add(_cacheTtl),
        );
        return reply.address;
      }
    }
    _cache.remove(key);
    return null;
  }

  void invalidate(String host) {
    _cache.remove(host.toLowerCase());
  }

  Future<List<DiscoveryReply>> _discover() async {
    RawDatagramSocket socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    } on SocketException {
      return const [];
    }
    try {
      socket.broadcastEnabled = true;
      final nonce = _newNonce();
      final request = utf8.encode(jsonEncode({
        'protocol': discoveryProtocol,
        'nonce': nonce,
      }));
      final replies = <String, DiscoveryReply>{};

      Future<void> sendAll() async {
        void send(InternetAddress address) {
          try {
            socket.send(request, address, port);
          } on SocketException {
            // Una interfaz sin ruta no debe cancelar el resto.
          }
        }

        send(InternetAddress('255.255.255.255'));
        try {
          final interfaces = await NetworkInterface.list(
            type: InternetAddressType.IPv4,
            includeLoopback: false,
          );
          for (final interface in interfaces) {
            for (final address in interface.addresses) {
              final parts = address.address.split('.');
              if (parts.length == 4) {
                send(InternetAddress(
                  '${parts[0]}.${parts[1]}.${parts[2]}.255',
                ));
              }
            }
          }
        } on SocketException {
          // Sin interfaces enumerables: queda el broadcast global.
        }
      }

      final subscription = socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? datagram;
        while ((datagram = socket.receive()) != null) {
          final reply = parseReply(datagram!.data, nonce);
          if (reply != null) replies[reply.address.address] = reply;
        }
      });

      final started = DateTime.now();
      await sendAll();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await sendAll();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await sendAll();
      final elapsed = DateTime.now().difference(started);
      if (elapsed < timeout) {
        await Future<void>.delayed(timeout - elapsed);
      }
      await subscription.cancel();
      return replies.values.toList(growable: false);
    } finally {
      socket.close();
    }
  }

  String _newNonce() {
    final random = Random.secure();
    final bytes = List<int>.generate(12, (_) => random.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }
}

final class _CachedAddress {
  const _CachedAddress(this.address, this.expires);
  final InternetAddress address;
  final DateTime expires;
}

/// Los hosts locales/IP literales usan la resolución normal del sistema.
bool shouldDiscover(String host) {
  final value = host.trim().toLowerCase();
  if (value.isEmpty || value == 'localhost' || value.endsWith('.localhost')) {
    return false;
  }
  return InternetAddress.tryParse(value) == null;
}

/// Valida una respuesta UDP; devuelve null si no es del protocolo/nonce.
DiscoveryReply? parseReply(Uint8List data, String nonce) {
  if (data.isEmpty || data.length > 1024) return null;
  Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(data));
  } on FormatException {
    return null;
  }
  if (decoded is! Map<String, dynamic>) return null;
  if (decoded['protocol'] != discoveryProtocol) return null;
  if (decoded['nonce'] != nonce) return null;
  final host = decoded['host'];
  final ip = decoded['ip'];
  final apiPort = decoded['apiPort'];
  final wssPort = decoded['wssPort'];
  if (host is! String || host.trim().isEmpty) return null;
  if (ip is! String) return null;
  if (apiPort is! int || apiPort < 1 || apiPort > 65535) return null;
  if (wssPort is! int || wssPort < 1 || wssPort > 65535) return null;
  final address = InternetAddress.tryParse(ip);
  if (address == null || address.type != InternetAddressType.IPv4) {
    return null;
  }
  return DiscoveryReply(
    host: host.trim().toLowerCase(),
    address: address,
    apiPort: apiPort,
    wssPort: wssPort,
  );
}
