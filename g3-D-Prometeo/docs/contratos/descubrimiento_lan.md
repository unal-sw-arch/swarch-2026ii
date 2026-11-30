# Descubrimiento LAN de Prometeo (v1)

## Objetivo

Los clientes encuentran el servidor en la **misma red local** sin IP fija, sin
DNS del router y sin configuración manual. El host lógico sigue siendo
`prometeo`; el descubrimiento solo indica a qué IP abrir el socket.

## Transporte

- UDP, puerto `5354` (`PROMETEO_DISCOVERY_PORT`).
- El cliente envía broadcast a `255.255.255.255` y a la dirección `.255` de
  cada interfaz IPv4 conocida (aproximación /24), con reintentos a 0, 300 y
  700 ms y un timeout de 1500 ms.
- Petición:

```json
{"protocol":"prometeo-discovery-v1","nonce":"<8..128 caracteres>"}
```

- Respuesta:

```json
{"protocol":"prometeo-discovery-v1","nonce":"<el mismo>",
 "host":"prometeo","apiPort":8443,"wssPort":9443,"ip":"192.168.1.157"}
```

- La IP es la que el sistema usaría para responder a ese cliente
  (`connect()` UDP + `getsockname()`), de modo que funciona al cambiar de red.
- El servidor solo responde a fuentes privadas, link-local, loopback o CGNAT
  `100.64.0.0/10`. No responde a Internet.
- Límite simple de una respuesta por IP cada 100 ms.

## Cliente

- `RESTAURANT_API_URL` y `REALTIME_PUBLIC_ORIGIN` conservan el host `prometeo`.
- El `HttpClient` usa `connectionFactory`: conecta a la IP descubierta y luego
  envuelve el socket con `SecureSocket.secure(host: 'prometeo', context: CA)`.
  TLS/SNI, verificación del certificado, DPoP `htu` y `aud` no cambian.
- La IP se cachea 5 minutos por host. Si una conexión falla, se invalida y se
  vuelve a descubrir; si no hay respuesta, se intenta DNS normal.
- No descubre si el host es `localhost` o una IP literal, ni si se compila con
  `--dart-define=PROMETEO_DISCOVERY=false`.
- En iOS se declara `NSLocalNetworkUsageDescription`; el sistema pide permiso
  de red local la primera vez. Android usa `INTERNET`/`ACCESS_NETWORK_STATE` ya
  existentes. Con `targetSdk 36` Android 16 mantiene abierto el acceso a la red
  local; si se sube a 37 habrá que añadir `ACCESS_LOCAL_NETWORK` y solicitarlo.

## Seguridad

- La respuesta UDP no está autenticada. Un atacante puede anunciar otra IP,
  pero no puede completar TLS para `prometeo` sin la CA privada de desarrollo;
  la conexión se rechaza.
- No se anuncian secretos ni tokens.
- El anuncio revela la IP local del servidor a la propia LAN.
- El `host` de `PUBLIC_API_ORIGIN`, el de `REALTIME_PUBLIC_ORIGIN` y el de los
  `--dart-define` de los APK deben coincidir (`prometeo` en este entorno).

## Operación

- `services/discovery` corre con `network_mode: host` (Linux) para ver las
  interfaces reales y elegir la IP correcta.
- `scripts/local/start_stack.sh` lo arranca con el resto del stack.
- El firewall, si existe, debe permitir `5354/udp` en la LAN.
- Si se cambia `PROMETEO_DISCOVERY_PORT`, hay que recompilar los APK con
  `--dart-define=PROMETEO_DISCOVERY_PORT=<puerto>`.
- Redes con broadcast bloqueado, aislamiento de clientes (AP isolation), VPN
  con políticas estrictas o invitados sin acceso a la LAN no permiten el
  descubrimiento automático.
