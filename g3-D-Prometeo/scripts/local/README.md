# Preparación local segura para desarrollo

Alcance: archivos locales para el primer recorrido Flutter → NGINX →
identidad/catálogo → PostgreSQL. No instala herramientas, descubre IP, inicia Docker,
ejecuta migraciones, altera truststores ni limpia recursos anteriores.
Entradas: `prepare_dev.py`; generación TLS: `dev_tls.py`.
Contrato: [`docs/contratos/identidad.md`](../../docs/contratos/identidad.md).

## Requisitos y preparación

Python 3 estándar, OpenSSL en PATH y **Linux nativo sin root**, con UID/GID
distintos de cero. Docker Engine/Compose para validar o integrar contenedores.
No se instalan paquetes Python ni herramientas globales.

Ejemplo **ilustrativo** con IP de documentación, sustituir por la dirección LAN
elegida por el usuario y los orígenes reales de los clientes web:

```sh
python3 -B scripts/local/prepare_dev.py \
  --host 192.0.2.24 --host prometeo.example \
  --cors-origin https://admin.example:9443 \
  --cors-origin https://operational.example:9444 \
  --enable-development-fixtures
docker compose --env-file .local/dev.env config --quiet
```

- `--host` es obligatorio y repetible. El primero define `PUBLIC_API_ORIGIN` y
  `REALTIME_PUBLIC_ORIGIN`; todos figuran en SAN del gateway y del listener WSS,
  además de `localhost`, `127.0.0.1`, `::1` en el gateway. Solo se admiten
  IP/DNS explícitos, sin wildcard ni zonas IPv6.
  El DNS, firewall, disponibilidad de esa IP y acceso LAN los configura el operador.
- `--port` predeterminado 8443 configura simultáneamente el origen y publicación
  HTTPS. No editar uno sin el otro. No existe puerto HTTP ni redirección insegura.
- `--realtime-port` predeterminado 9443 es el puerto externo del WSS directo.
  El origen público, la publicación Compose y el SAN del certificado se derivan
  del primer `--host` y de este puerto. El servicio sigue escuchando en `8443`
  dentro del contenedor.
- `--cors-origin` es repetible, exacto y sin path/barra final. Por defecto no
  permite ningún origen web. Puede incluir HTTP para un servidor de desarrollo
  web, pero **la API siempre es HTTPS**; preferir servir también la web por HTTPS.
- `--enable-development-fixtures` es opt-in, nunca predeterminado. Exporta
  simultáneamente `PROMETEO_ENV=development` y
  `PROMETEO_ENABLE_DEVELOPMENT_FIXTURES=1`. Las credenciales de prueba aprobadas
  (`admin/admin`, `daguilastro/1234567890@Bc`) son inseguras y solo se habilitan
  al inicializar la base nueva; no exponer el stack a redes no confiables.
  Sin el flag se exporta `0`: no habrá usuarios de prueba ni registro público.
- `--output-dir` permite otro directorio privado; el predeterminado es `.local/`.
  `dev.env` contiene rutas absolutas; usarlo desde la raíz del repositorio.

**No volcar `docker compose config` sin `--quiet`: contiene secretos.**
No copiar `dev.env`, claves, backups ni contraseñas a Git o a incidencias.
El coordinador incorpora `.local/` a `.gitignore`; `.dockerignore` ya excluye
secretos de contextos Docker. Un output alternativo exige protegerlo e ignorarlo
de forma explícita.

## Material y permisos

Se genera una CA RSA3072 de desarrollo (3650 días), certificados de servidor
distintos EC P-256 (365 días) para gateway, `identity`, `catalog`, `postgres`,
`operation`, `realtime` (SAN `realtime`, `localhost` y todos los `--host`) y
`rabbitmq` (SAN solo `rabbitmq`), y otra clave **RSA3072** exclusiva para JWT RS256. Los certificados de servicio incluyen
SAN y EKU `serverAuth`. CA privada: `.local/ca/private.key`; pública:
`.local/ca/ca.crt`. No se monta la CA privada en ningún servicio.

Directorios `0700`, archivos `0600`, umask `077`. Cuatro secretos PostgreSQL
aleatorios independientes, cada uno de 256 bits: administrador e identidad,
catálogo, operación. No son las contraseñas de las fixtures.
Ni el manifiesto ni stdout contienen secretos.

La imagen de identidad conserva `USER 10001:10001`. **Solo el Compose de
desarrollo** requiere `PROMETEO_RUNTIME_UID/GID` generados a partir del usuario
Linux y usa ese usuario no root para leer binds `0600`; no se ejecuta `chown`,
sudo ni se amplían permisos. No hay fallback a root.
Docker Desktop, hosts no Linux, user namespace remapping y Docker rootless
tienen semánticas diferentes de ownership y **no están validados/soportados por
esta preparación**. Si faltan getuid/getgid, o se invoca como root, falla cerrado.

Volver a ejecutar con iguales argumentos conserva bytes, claves y secretos.
Un entorno del recorrido de identidad se amplía de forma **aditiva**: solo si
faltan por completo se añaden `tls/catalog/` (SAN `catalog`, CA existente) y
`jwt/public.pem` (derivada de `jwt/private.pem` existente). No modifica `dev.env`,
manifiesto, CA, claves anteriores ni contraseñas. Material catálogo parcial o con
permisos inseguros se rechaza; no usar `--overwrite` para habilitar catálogo.
Material incompleto o permisos inseguros hacen fallar sin regeneración
implícita. Los cambios de superficie pública sí se aplican **en sitio**: un
manifiesto v1 sin campos WSS se migra; cambiar `--host`, `--port`,
`--realtime-port` o `--cors-origin` conserva CA, JWT, contraseñas y
credenciales, reemite solo los certificados públicos (gateway/realtime) cuyo
SAN no cubra los hosts y guarda el material anterior en `backups/`. Tras el
cambio hay que reconstruir los clientes y reiniciar gateway/realtime. Cambiar
`--enable-development-fixtures` o cualquier otra diferencia sigue exigiendo
`--overwrite`. Un lock exclusivo impide dos preparaciones simultáneas; tras un
crash, revisar manualmente antes de retirar un lock residual.

`--overwrite` es **autorización explícita de rotación total**: genera material
nuevo y conserva el anterior en `.local/backups/<id>/`, sin borrarlo.
No usarlo sobre un stack inicializado: las contraseñas del volumen PostgreSQL
no cambian solas, las instalaciones dejarán de confiar en la CA anterior y los
tokens previos no tendrán la misma clave JWT. Esta herramienta no implementa
rotación de un servicio en uso ni recuperación de datos. No regenera ni elimina
un directorio ajeno que carezca de su manifiesto.

## Material TLS y credenciales del broker (P1)

Parte de P1 (broker). `prepare_dev.py` genera, junto al resto del entorno:

- `.local/tls/rabbitmq/rabbitmq.crt`, `rabbitmq.key` y `ca.crt`: certificado de
  servidor EC P-256 de 365 días firmado por la CA de desarrollo reutilizada,
  con SAN únicamente `DNS:rabbitmq`, EKU `serverAuth` y KU `digitalSignature`.
  Sin mTLS, sin SAN comodín y sin SAN de IP. La clave privada de la CA no se
  copia a ese directorio ni se monta en el contenedor.
- `.local/rabbitmq/credentials.env`: usuarios de laboratorio
  `prometeo_p1_client` y `prometeo_p1_worker`, cada uno con contraseña
  hexadecimal aleatoria de 32 caracteres. No se imprime en stdout, resumen ni
  manifiesto.

Directorios `0700`, archivos `0600`. La generación es aditiva e idempotente:
si el entorno existente no tiene aún este material se añade sin tocar el resto;
una segunda corrida conserva bytes y secretos. Material del broker parcial o con
permisos inseguros se rechaza sin regeneración implícita. Solo `--overwrite`,
que ya es una rotación explícita, reemplaza certificado y credenciales
conservando lo anterior en `backups/`.

Verificación local (no arranca el broker ni valida su configuración):

```sh
openssl verify -x509_strict -purpose sslserver -verify_hostname rabbitmq \
  -CAfile .local/tls/rabbitmq/ca.crt .local/tls/rabbitmq/rabbitmq.crt
openssl x509 -in .local/tls/rabbitmq/rabbitmq.crt -noout -text
stat -c '%a %n' .local/rabbitmq .local/rabbitmq/credentials.env
python3 -B -m unittest discover -s scripts/local -p 'test_prepare_dev.py'
```

Este material habilita el broker. La topología, las ACL y el arranque se
concretan en `infrastructure/rabbitmq/` (decisión
[0005](../docs/arquitectura/decisiones/0005_rabbitmq_aislado_p1.md)) y en
`docker-compose.yml`; este script no arranca servicios ni crea usuarios.

## Integración P2b, eventos de operación y realtime

`prepare_dev.py` genera además, con permisos `0600`, tres archivos privados:

- `rabbitmq/p2b.env`: usuarios `prometeo_p2b_client` y `prometeo_p2b_worker`.
  Es el archivo de `provision_identity_amqp.py`; identidad consume con el
  worker. Realtime consulta con el **client**, porque el contrato P2b le
  autoriza escribir el exchange request, leer la cola reply y consumir la cola
  de revocaciones; el worker no puede leer esas colas.
- `rabbitmq/operation.env`: doce claves para `provision_operation_amqp.py`, con
  los usuarios `prometeo_operation_publisher` (eventos),
  `prometeo_operation_events` (consumidor de eventos),
  `prometeo_operation_service` (RPC de permisos de operación),
  `prometeo_operation_realtime` (permisos y eventos desde realtime),
  `prometeo_catalog_publisher` (eventos de catálogo) y
  `prometeo_operation_catalog` (consumidor de la proyección de catálogo), cada
  uno con usuario y secreto propios.
- `rabbitmq/services.env`: veintiocho variables de servicio con los grupos
  `IDENTITY_RABBITMQ_*`, `OPERATION_RABBITMQ_*`,
  `OPERATION_PERMISSIONS_RABBITMQ_*`, `REALTIME_RABBITMQ_*`,
  `REALTIME_OPERATION_RABBITMQ_*`, `CATALOG_RABBITMQ_*` y
  `OPERATION_CATALOG_RABBITMQ_*`. Compose la monta como `env_file` en
  identidad, catálogo, operación y realtime; reutiliza exactamente los secretos
  de los dos archivos de provisión (no crea contraseñas divergentes) y no se
  imprime. Las URLs apuntan a `rabbitmq:5671`; catálogo usa la CA ya montada en
  `/run/tls/ca.crt` y el resto `/run/tls-rabbitmq/ca.crt`.

La generación es aditiva e idempotente. Un `operation.env` anterior de cuatro
u ocho claves se amplía con `SERVICE`, `REALTIME` y las dos cuentas de catálogo
sin rotar las claves existentes; un `services.env` anterior de doce o veinte
variables se amplía con los grupos de operación para realtime, de permisos y de
catálogo sin reescribir los valores previos. Si falta un
archivo completo se crea; si falta una clave que ya debería existir, un usuario
o secreto no coincide, o el modo no es `0600`, se detiene sin sobrescribir. El
mismo secreto se reutiliza entre `operation.env` y `services.env`; una
incoherencia entre ambos no se repara automáticamente.

## Arranque único

Con `.local` ya preparado:

```sh
scripts/local/start_stack.sh
```

En una máquina nueva o para aplicar hosts/orígenes nuevos:

```sh
scripts/local/start_stack.sh --prepare \
  --host prometeo --host 192.0.2.24 --enable-development-fixtures
```

El script:

1. Ejecuta `prepare_dev.py` si falta `.local`, si se pasa `--prepare` o si se
   pasan `--host` (cambio en sitio).
2. Construye las imágenes y levanta/espera `postgres` y `rabbitmq` con la
   imagen recién construida, para que las migraciones disponibles sean las
   actuales.
3. Ejecuta `initialize.py` dentro de PostgreSQL como usuario `postgres`, para
   aplicar migraciones pendientes a un volumen ya existente. Es idempotente:
   salta versiones ya aplicadas con el mismo checksum y se detiene si una
   migración aplicada cambió.
4. Provisiona las cuentas/colas AMQP de identidad y operación.
5. Levanta todo el perfil `realtime` con `--wait`: identidad, catálogo,
   operación, reportes, MongoDB, realtime, gateway y descubrimiento LAN.

Opciones: `--no-build` reutiliza imágenes; `--realtime-port` cambia el WSS;
`--dry-run` muestra las órdenes sin tocar Docker. No imprime secretos y no
instala nada.

La provisión es idempotente; no arranca servicios ni muestra secretos. Si
`services.env` no existe, `docker compose config` sigue renderizando y los
servicios arrancan sin AMQP: catálogo deja deshabilitado el publicador de
eventos de producto; operación deja deshabilitados el publicador de eventos, el
consumidor de permisos y el consumidor de catálogo; realtime arranca degradado, cierra todos
los handshakes con `4401` y no consume eventos ni revocaciones. No es un modo de
autorización.

Identidad usa el grupo `IDENTITY_RABBITMQ_*` (usuario P2b worker). Catálogo usa
`CATALOG_RABBITMQ_*` con `prometeo_catalog_publisher`; publica
`prometeo.catalog.product` al exchange `prometeo.catalog.events` después del
COMMIT y en bootstrap, sin bloquear HTTPS. Operación usa
`OPERATION_RABBITMQ_*` con el publicador, `OPERATION_PERMISSIONS_RABBITMQ_*`
con el usuario service y `OPERATION_CATALOG_RABBITMQ_*` con
`prometeo_operation_catalog` para su cola `prometeo.operation.catalog.q`.
Realtime usa `REALTIME_RABBITMQ_*` con el usuario P2b client para estado de
sesión y revocaciones, y `REALTIME_OPERATION_RABBITMQ_*` con el usuario realtime
de operación para permisos y eventos. Todos los grupos apuntan al vhost y CA
correspondientes; sin el archivo no hay credenciales por defecto.

Realtime escucha WSS en el contenedor `8443` y se publica en
`${REALTIME_HTTPS_BIND:-127.0.0.1}:${REALTIME_HTTPS_PORT:-9443}:8443`.
`prepare_dev.py` deja el bind en `127.0.0.1` cuando el primer host es loopback
y en `0.0.0.0` cuando es una IP/DNS LAN; en ambos casos
`REALTIME_PUBLIC_ORIGIN` coincide con el origen externo
(`wss://<primer-host>:<realtime-port>`). El perfil `realtime` evita incluirlo en
un `up` sin ese perfil y el certificado cubre los hosts indicados. WSS sigue
siendo directo al servicio: el gateway no participa en el handshake ni cambia
el puerto del gateway.

Para uso desde otros dispositivos de la misma red, el operador debe:

1. Elegir un DNS estable para el servidor (por ejemplo `prometeo.home.arpa`) y
   pasarlo como **primer** `--host`; añadir la IP como `--host` adicional para
   que también esté en el SAN.
2. Abrir solo `8443/tcp` (API) y `9443/tcp` (WSS) en el firewall de la LAN.
3. Compilar cada cliente con `PROMETEO_CA_CERT_BASE64` (lo hace
   `run_flutter.sh` en nativo). Es la vía fiable en Linux, Android e iOS porque
   el transporte de Dart no usa el almacén de CAs de usuario del sistema; para
   un APK/IPA ya compilado hay que pasar el define al compilar. En web el
   navegador debe confiar en la CA. Una CA pública con DNS-01 evitaría el
   define, pero exige un dominio y automatización DNS fuera de este incremento.
4. Lanzar los clientes con `scripts/local/run_flutter.sh`, que toma
   `PUBLIC_API_ORIGIN` y `REALTIME_PUBLIC_ORIGIN` de `dev.env` y pasa la CA solo
   en plataformas nativas.

Para cambiar el host primario de un `.local` existente (por ejemplo, pasar de
IP a DNS), reejecutar con el DNS primero y la IP como host adicional:

```sh
python3 -B scripts/local/prepare_dev.py \
  --host prometeo.home.arpa --host 192.168.0.41 \
  --enable-development-fixtures
```

Se conservan CA, JWT y secretos; se reemiten gateway/realtime con ambos SAN y el
material anterior queda en `backups/`. `REALTIME_PUBLIC_ORIGIN` pasa al DNS, así
que **hay que reconstruir todos los clientes** con ese origen (el servicio valida
el `htu` de DPoP contra el origen configurado) y reiniciar gateway y realtime.

### Descubrimiento LAN

Los clientes nativos ya no necesitan que `prometeo` resuelva por DNS. El
servicio `discovery` (UDP `5354`, `network_mode: host`) anuncia la IP que el
servidor usaría para responder a cada cliente; el cliente mantiene
`https://prometeo:8443` / `wss://prometeo:9443` para TLS, SNI y DPoP y solo
cambia el destino del socket.

- Se inicia con `start_stack.sh`; no hay pasos extra.
- Solo responde a fuentes privadas/link-local/loopback/CGNAT.
- La IP se cachea 5 minutos y se invalida si falla una conexión.
- Si la red bloquea broadcast o aísla clientes, no hay descubrimiento.
- El host de `.local` y el `--dart-define` de los APK deben coincidir.
- `run_flutter.sh` omite la comprobación HTTP si el nombre no resuelve y deja
  que el cliente descubra; en una red con DNS sigue comprobando `/health`.

Ejemplo de build Android para la LAN (sin emulador; el define viaja en el APK):

```sh
CA_BASE64="$(base64 -w0 .local/ca/ca.crt)"
for client in operational admin; do
  ( cd "apps/${client}_client" && \
    flutter build apk --release \
      --dart-define=RESTAURANT_API_URL=https://prometeo:8443 \
      --dart-define=REALTIME_PUBLIC_ORIGIN=wss://prometeo:9443 \
      --dart-define=PROMETEO_CA_CERT_BASE64="$CA_BASE64" )
done
```

El APK incluye el descubrimiento UDP automáticamente; no hay un define extra.
Salida: `apps/<cliente>/build/app/outputs/flutter-apk/app-release.apk`. El APK
se firma con la clave de depuración del proyecto; para distribución real hay que
configurar una clave de release. No usar `--no-pub` en el build de release: el
tool debe regenerar `GeneratedPluginRegistrant.java` sin el plugin de pruebas
`integration_test`. Si se reutiliza uno de una prueba, `flutter clean` fuerza la
regeneración.

## Variables y TLS entre componentes

El archivo generado contiene las variables de [`.env.example`](../../.env.example).
Compose configura identidad con:

```text
IDENTITY_DATABASE_URL=host=postgres port=5432 dbname=prometeo_identity user=<usuario exclusivo> password=<secreto generado> sslmode=verify-full sslrootcert=/run/tls/ca.crt connect_timeout=5
IDENTITY_TLS_CERT_FILE=/run/tls/identity.crt
IDENTITY_TLS_KEY_FILE=/run/tls/identity.key
JWT_PRIVATE_KEY_FILE=/run/secrets/jwt_private.pem
JWT_KEY_ID=<dev-id generado>
JWT_ISSUER=prometeo-identity
PUBLIC_API_ORIGIN=https://<host explícito>:<puerto>
DPOP_MAX_AGE_SECONDS=60
```

NGINX usa la autoridad de ese mismo origen; conecta TLS con CA y SAN `identity`.
Identidad conecta TLS con CA y SAN `postgres`, base `prometeo_identity`.
Catálogo usa `CATALOG_DATABASE_URL`, base `prometeo_catalog`, usuario/secreto propios,
TLS PostgreSQL verify-full y `CATALOG_TLS_CERT_FILE`/`CATALOG_TLS_KEY_FILE`.
Solo recibe `JWT_PUBLIC_KEY_FILE=/run/secrets/jwt_public.pem`; comparte con identidad
`JWT_KEY_ID`, `JWT_ISSUER`, `PUBLIC_API_ORIGIN` y `DPOP_MAX_AGE_SECONDS`.
No se monta la privada JWT en catálogo. Con `services.env` recibe
`CATALOG_RABBITMQ_*`, participa en `messaging` y usa `/run/tls/ca.crt` como CA
del broker; sin esas credenciales no publica eventos. Operación usa `OPERATION_DATABASE_URL`
sobre `prometeo_operation`, TLS PostgreSQL verify-full y sus dos grupos AMQP;
participa en `api`, `database` y `messaging`. Catálogo solo participa en redes
`api` y `database`.
Puertos/mounts y volumen nuevo:
[gateway](../../api_gateway/README.md), [PostgreSQL](../../database/postgres/README.md).
Las contraseñas generadas son hexadecimales para insertarse con seguridad en el
conninfo; no sustituirlas manualmente por cadenas arbitrarias sin escapado libpq.

## Confiar en la CA: siempre manual

Distribuir **solo** `.local/ca/ca.crt` por un medio confiable y verificar su huella:

```sh
openssl x509 -in .local/ca/ca.crt -noout -fingerprint -sha256
```

El operador instala manualmente esa CA de desarrollo en el navegador/SO de cada
dispositivo de prueba. Consultar el procedimiento de ese sistema y retirarla
manualmente al finalizar; el script nunca modifica almacenes de confianza.
No distribuir `private.key`, `*.key`, `private.pem` ni `dev.env`.

Flutter nativo puede cargar explícitamente la CA usando el cliente implementado.
El lanzador resuelve la URL y el certificado desde `.local/`. Si el host no
resuelve por DNS, deja que el cliente lo descubra por UDP; si resuelve,
comprueba `/health`:

```sh
scripts/local/run_flutter.sh admin
scripts/local/run_flutter.sh operational
scripts/local/run_flutter.sh admin -d chrome   # otro dispositivo
```

`--dry-run` muestra la orden sin ejecutarla ni comprobar el servidor. El
equivalente manual, por si se necesita:

```sh
CA_BASE64="$(python3 -c 'import base64; print(base64.b64encode(open(".local/ca/ca.crt","rb").read()).decode())')"
cd apps/admin_client
flutter run \
  --dart-define=RESTAURANT_API_URL=https://DIRECCION_LAN:8443 \
  --dart-define=REALTIME_PUBLIC_ORIGIN=wss://DIRECCION_LAN:9443 \
  --dart-define=PROMETEO_CA_CERT_BASE64="$CA_BASE64"
```

El lanzador parte de la raíz; para el cliente operativo usa `operational`.
`RESTAURANT_API_URL` debe coincidir exactamente con `PUBLIC_API_ORIGIN`, sin
path. En web, `PROMETEO_CA_CERT_BASE64` no reemplaza la confianza manual del
navegador. No usar excepciones TLS ni callbacks permisivos.

## Verificación y alcance de la evidencia

```sh
python3 -B -m unittest discover -s scripts/local -p 'test_*.py' -v
PYTHONPATH=services/discovery python3 -B -m unittest discover -s services/discovery/tests -v
docker build --target config-test --tag prometeologin-gateway:config-test api_gateway
```

La suite Python usa material efímero bajo `/tmp/opencode` y OpenSSL real para
SAN, cadena, tamaño RSA, secretos distintos, permisos, opt-in, idempotencia,
rechazo sin sobreescritura, rotación con backup y bloqueo de root/concurrencia.
Los tests Compose renderizan JSON con secretos efímeros y comprueban namespace,
puerto único, TLS/mounts y UID requerido; no crean contenedores ni volúmenes.
Las pruebas nuevas cubren el certificado `realtime`, los tres archivos de
credenciales, la ampliación aditiva de 4 a 12 claves y de 12 a 28 variables, su
reutilización sin rotación, la coherencia entre `operation.env` y
`services.env`, el `env_file` opcional, la red `messaging`, la dependencia de
RabbitMQ, los grupos `REALTIME_OPERATION_*`/`OPERATION_PERMISSIONS_*`/
`CATALOG_*`/`OPERATION_CATALOG_*`, la publicación loopback por defecto y la
LAN con un host no loopback. `test_run_flutter.py` cubre la interfaz de
`run_flutter.sh`; `test_start_stack.py` cubre el arranque único con `docker` y
`python3` sustitutos; `services/discovery/tests` cubre el protocolo UDP. Las
pruebas live `device_auth/test/live_discovery_test.dart` y
`operational_client/test/live_realtime_discovery_test.dart` son opt-in con
`PROMETEO_CA_CERT_BASE64` y usan el stack real. Ninguna suite normal abre
ventanas ni contacta servidores reales. Si no hay Docker se omiten los de
Compose. Las pruebas Docker del gateway se describen en su README.

Estas pruebas locales no sustituyen un E2E de stack. La integración P5d ejecutó
uno real y aislado (login admin/mesero, WSS, suscripciones, eventos AMQP,
`hall.hidden`, `employee.removed`, revocación por logout, caída/restauración y
modo degradado); la evidencia está en
`/tmp/opencode/p5d-integration/` del incremento, no en el repositorio. Evidencia
histórica y acciones: [`WORK_LOG.md`](WORK_LOG.md). La evidencia específica de
catálogo está en [`CATALOG_WORK_LOG.md`](CATALOG_WORK_LOG.md).
