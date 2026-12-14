# Lab 5: entorno y datos de la prueba de carga (P3)

Herramientas y procedimiento del rol **P3: Entorno y datos** del
[Laboratorio 5](../README.md). Cubren lo que P3 entrega: el servidor listo, el
CSV de credenciales para P2 (fuera del repositorio), un respaldo probado, la
máquina de JMeter preparada, el monitoreo cada 5 segundos y los datos de la
tabla 7.3. También incluyen la ayuda para la revisión final del README.

**Todo corre en Docker.** `lab05-docker.sh` construye una sola vez la imagen
`prometeo-lab05-tools` ([`docker/Dockerfile`](docker/Dockerfile): CLI de Docker
con Compose, Python 3, OpenSSL, git y bash) y ejecuta dentro de ella tanto
`scripts/local/start_stack.sh` como los scripts de este directorio. En el
servidor solo hacen falta Docker y git: no se instala Python, OpenSSL ni nada
más. Los scripts no imprimen secretos y guardan lo privado en `.local/lab05/`,
que Git ignora.

| Comando de `lab05-docker.sh` | Script | Qué hace |
| :--- | :--- | :--- |
| `start-stack` | `scripts/local/start_stack.sh` | Prepara (`--prepare`) y levanta el stack con Docker Compose |
| `compose` | `docker compose --env-file .local/dev.env` | `ps`, `logs`, `down`… del stack |
| `smoke-lb` | `../smoke_load_balancer.py` | Prueba de humo de P1 (pedido, lote y cobro) |
| `seed` | `seed_load_data.py` | Crea por la API 4 salones, 20 meseros (5 por salón) y 5 productos, espera a que los productos lleguen a `operation` y comprueba el login de los 20. Escribe `.local/lab05/waiters.csv` (0600) y `dataset.json` |
| `snapshot` | `db_snapshot.py` | `backup` (pg_dump de las 3 bases y manifiesto con filas por tabla), `verify` (restaura en bases temporales y compara) y `restore` (reemplaza las bases y vuelve a levantar los servicios) |
| `monitor` | `monitor.py` | Cada 5 s: CPU del host, `docker stats` por contenedor y conexiones de `pg_stat_activity`. Con `--host-only`, solo la CPU del host (máquina de JMeter) |
| `smoke-wss` | `smoke_realtime.py` | Prueba WSS: una tablet escucha el salón y otra crea y cobra pedidos por el gateway; cada pedido debe llegar por WSS con `order.created` y `order.closed`. Con `--gateway-log` muestra el reparto entre réplicas |
| `check-jmeter` | `check_jmeter_host.py` | Nombre del servidor, TLS con la CA, `GET /health`, reloj sincronizado, latencia y, opcional, truststore PKCS12 |
| `collect` | `collect_environment.py` | Filas Markdown para la tabla 7.3 (CPU, RAM, SO, Docker, commit, réplicas, PostgreSQL, Java, JMeter) |
| `check-readme` | `check_readme.py` | Revisión final: `[completar]` y otros marcadores, celdas vacías y enlaces o anclas rotos |
| `test` | `tests/` | Pruebas automáticas de estos scripts |
| `shell` | `bash` | Terminal dentro del contenedor de herramientas |

## Cómo funciona el contenedor

`lab05-docker.sh` ejecuta `docker run` con:

- **El repositorio montado en la misma ruta que en el host** y esa ruta como
  directorio de trabajo. Es necesario porque `docker compose`, aunque se
  ejecute dentro del contenedor, le pide al daemon del host que monte
  `.local/tls/...`, y el daemon busca esas rutas en el host.
- **El socket de Docker** (`/var/run/docker.sock`) y su grupo. Da control
  completo del daemon, como estar en el grupo `docker`: úselo solo en las
  máquinas del laboratorio.
- **El usuario del host** (`--user $(id -u):$(id -g)`), no root, como exige
  `prepare_dev.py`. Los archivos creados quedan a su nombre.
- **Red del host** y `--add-host prometeo:127.0.0.1` (el nombre sale de
  `PUBLIC_API_ORIGIN`): los scripts llaman a `https://prometeo:8443` como los
  clientes, sin tocar el `/etc/hosts` del servidor. Con `--server-ip IP` el
  nombre apunta a esa IP (máquina de JMeter).
- `/etc/os-release` del host, para que la tabla 7.3 describa el servidor y no
  la imagen. La CPU, la memoria y el kernel ya son los del host.

`--stack-dir` indica la copia del repositorio que levanta el stack (por
defecto, la del propio script). Si el servidor no puede descargar la imagen
base `docker:29-cli`, construya o importe la imagen en otra máquina y use
`PROMETEO_LAB05_TOOLS_IMAGE=<imagen>`.

Los scripts también funcionan sin el contenedor (`python3 -B <script>`), con
Python 3, OpenSSL y la CLI de Docker en el host. En ese caso, `--connect
127.0.0.1` reemplaza al `--add-host`.

---

## Paso a paso

### 0. Requisitos del servidor

- Linux con Docker Engine y el plugin Compose v2, y `git`. El usuario debe estar
  en el grupo `docker` y **no** ser root.
- Reloj sincronizado: `timedatectl` debe mostrar
  `System clock synchronized: yes`. Si no, `sudo timedatectl set-ntp true`.
  Las pruebas DPoP caducan a los 60 s, así que los relojes del servidor y de la
  máquina de JMeter deben coincidir.
- IP LAN fija para el servidor (reserva DHCP en el router o IP estática).

### 1. Publicar estas herramientas en la rama del laboratorio

El servidor las toma de la rama `g3-D-Prometeo/lab05-performance-and-scalability`,
así que primero deben estar en ella (commit y push desde la copia de quien las
integra, siguiendo `CONTRIBUTING.md`). Compruébelo en la máquina donde las va
a usar:

```bash
git fetch origin
git ls-tree -r --name-only origin/g3-D-Prometeo/lab05-performance-and-scalability \
  | grep laboratory_05/environment/lab05-docker.sh
```

### 2. Dos copias del repositorio y el atajo `lab05`

La línea base se mide en el commit `df3cf1e`, que no tiene estas herramientas.
Por eso las herramientas salen de un `git worktree` de la rama del laboratorio
y el stack se levanta desde la copia principal:

```bash
git clone <url-del-repo-del-curso> ~/curso
cd ~/curso
git fetch origin
git worktree add --detach ~/lab05-tools origin/g3-D-Prometeo/lab05-performance-and-scalability
export REPO=~/curso/g3-D-Prometeo
lab05() { ~/lab05-tools/g3-D-Prometeo/laboratory_05/environment/lab05-docker.sh --stack-dir "$REPO" "$@"; }
cd "$REPO" && git checkout df3cf1e
lab05 build        # construye la imagen de herramientas (solo la primera vez)
```

El worktree queda en modo *detached* para que la rama se pueda usar después en
`$REPO` (paso 11): Git no permite la misma rama en dos copias. La función
`lab05` dura lo que la terminal; para tenerla siempre, agréguela a `~/.bashrc`
junto con `REPO`. Todos los comandos siguientes se ejecutan desde `$REPO`.

### 3. Construir el stack de la línea base (1 réplica)

Con fixtures de desarrollo (crean `admin/admin`, que usa la carga de datos).
Las fixtures solo se aplican a un volumen de PostgreSQL **nuevo**:

```bash
docker compose ls                       # ¿ya hay un proyecto prometeologin?
# Solo si el servidor es exclusivo de pruebas y sus datos se pueden perder:
#   lab05 compose down -v
lab05 start-stack --prepare --host prometeo --host <IP_LAN> --enable-development-fixtures
lab05 compose ps
```

- El primer `--host` define `PUBLIC_API_ORIGIN=https://prometeo:8443` y
  `REALTIME_PUBLIC_ORIGIN=wss://prometeo:9443`. El certificado también vale para
  la IP. Si cambia el nombre, cámbielo igual en los pasos 8 y 11.
- La primera vez tarda bastante: compila los servicios C++ y ejecuta sus
  pruebas (`ctest`) al construir.
- Todos los servicios deben quedar `running`/`healthy`, con **un** contenedor
  `operation`.
- Si un `provision_*` falla justo después de que RabbitMQ aparece `healthy`,
  repita `lab05 start-stack --no-build`.
- `--prepare` solo se usa aquí. En los pasos siguientes no se repite, para
  conservar la misma CA, claves y contraseñas.

### 4. Comprobación de la línea base

```bash
lab05 smoke-lb --origin https://prometeo:8443 --ca .local/ca/ca.crt --cycles 10 --workers 2
```

Debe terminar con `ciclos completos 10/10`. En `df3cf1e` el log del gateway
todavía no tiene el campo `upstream`. Este script crea un salón y un producto
propios (`Lab5 <hora>`) que no afectan a los datos de carga.

### 5. Datos de carga: 4 salones, 20 meseros y 5 productos

```bash
lab05 seed          # pide la contraseña del admin: admin (fixture de desarrollo)
```

| Dato | Valor |
| :--- | :--- |
| Salones | `Lab5 Salon 1` a `Lab5 Salon 4` |
| Meseros | `lab5_mesero01` a `lab5_mesero20`, rol `waiter`, contraseña aleatoria de 24 caracteres |
| Asignación | 5 meseros por salón, **intercalados**: el mesero 1 va al salón 1, el 2 al salón 2, el 5 otra vez al salón 1, etc. |
| Catálogo | Menú `Lab5 Menu carga`, primario en los 4 salones, categoría `Lab5 Platos` y `Lab5 Producto 1` a `5` (3500 a 8000 pesos) |

Archivos privados (no se suben al repositorio):

- `.local/lab05/waiters.csv` para P2, con las columnas
  `username,password,user_id,hall_id,product_id_1,…,product_id_5`. Como las
  filas están intercaladas, si el usuario virtual *i* usa la fila *i mod 20*,
  con 4 o más usuarios ya hay carga en los 4 salones (las escrituras de un
  mismo salón se serializan, sección 3.3).
- `.local/lab05/dataset.json`: los mismos ids sin contraseñas.

El comando es idempotente: si se repite, reutiliza lo que ya existe y las
contraseñas del CSV. Si el CSV se perdió y los meseros ya existen, use
`lab05 seed --reset-passwords`. Entregue el CSV a P2 por un canal privado (por
ejemplo, `scp` o una memoria USB), nunca por el repositorio.

### 6. Respaldo y prueba de restauración

Sin carga en curso (ni JMeter ni pruebas de humo):

```bash
lab05 snapshot backup --label datos-lab05
```

Crea `.local/lab05/backups/<fecha>-datos-lab05/` con un `.dump` por base
(`prometeo_identity`, `prometeo_catalog` y `prometeo_operation`) y
`manifest.json` con el SHA-256 y las filas por tabla. A continuación lo
restaura en bases temporales `*_lab05_check`, compara las filas y las borra:
eso prueba que el respaldo se puede restaurar sin tocar las bases en uso.

Para probar también el reemplazo real de la base (lo que se hará antes de cada
fase):

```bash
lab05 snapshot restore .local/lab05/backups/<fecha>-datos-lab05 --yes
```

`restore` detiene `operation`, borra y recrea `prometeo_operation` desde el
respaldo (con sus permisos), compara las filas, arranca `operation`, reinicia
el gateway y espera a que `/api/v1/operation/health` responda 200. Con
`--databases all` hace lo mismo con las tres bases y sus servicios. Guarde el
nombre del directorio del respaldo: es el mismo para las dos fases.

### 7. Datos de la tabla 7.3 del servidor

```bash
lab05 collect --json results/environment/server-before.json
```

Pegue las filas en la tabla 7.3. Repítalo en la fase *después*
(`server-after.json`): cambian el commit y las réplicas.

### 8. Máquina de JMeter

1. Conéctela por cable a la misma red que el servidor.
2. Copie la CA pública del servidor (nunca `.local/ca/private.key`):
   `scp usuario@<IP_LAN>:curso/g3-D-Prometeo/.local/ca/ca.crt ./prometeo-ca.crt`
3. Active la hora automática (Linux `sudo timedatectl set-ntp true`; Windows
   `w32tm /resync` como administrador).
4. Haga que `prometeo` resuelva a la IP del servidor **donde corra JMeter**.
   JMeter debe llamar a `https://prometeo:8443`, porque el `htu` de cada prueba
   DPoP se compara con `PUBLIC_API_ORIGIN`:
   - JMeter instalado en la máquina: agregue `<IP_LAN> prometeo` al archivo
     hosts (`/etc/hosts` con sudo, o
     `C:\Windows\System32\drivers\etc\hosts` con el Bloc de notas como
     administrador).
   - JMeter en un contenedor: agregue `--add-host prometeo:<IP_LAN>` a su
     `docker run`; el archivo hosts de la máquina no aplica dentro del
     contenedor.
5. Compruebe todo con Docker, desde una copia del repositorio en la rama del
   laboratorio (la carpeta con `prometeo-ca.crt` se monta sola):

   ```bash
   cd <carpeta-con-prometeo-ca.crt>
   <repo>/g3-D-Prometeo/laboratory_05/environment/lab05-docker.sh check-jmeter \
     --origin https://prometeo:8443 --ca prometeo-ca.crt --expected-ip <IP_LAN> \
     --realtime-origin wss://prometeo:9443
   ```

   - En Linux el contenedor usa la red y el `/etc/hosts` de la máquina, así que
     esto comprueba el archivo hosts del punto 4. Si JMeter va en contenedor,
     agregue `--server-ip <IP_LAN>` antes de `check-jmeter`.
   - En Windows o macOS (Docker Desktop) ejecute el script desde Git Bash o WSL
     con `--server-ip <IP_LAN>`. Sin bash:
     `docker build -t prometeo-lab05-tools <repo>/g3-D-Prometeo/laboratory_05/environment/docker`
     y luego
     `docker run --rm -v "${PWD}:/w" -v "<repo>/g3-D-Prometeo/laboratory_05/environment:/t" -w /w --add-host prometeo:<IP_LAN> prometeo-lab05-tools python3 -B /t/check_jmeter_host.py --origin https://prometeo:8443 --ca prometeo-ca.crt --expected-ip <IP_LAN>`.
     Para JMeter instalado en Windows, compruebe además el archivo hosts con
     `nslookup prometeo` o `ping prometeo`.
6. Datos de la tabla 7.3: si JMeter está instalado en la máquina, Java y JMeter
   están fuera del contenedor, así que use `java -version` y `jmeter --version`
   y anote CPU, RAM y sistema operativo de la máquina. Si JMeter va en
   contenedor, anote la imagen y su versión.
7. Opcional: `--truststore prometeo-ca.p12` crea un almacén PKCS12 con
   `keytool`. JMeter acepta por defecto cualquier certificado en sus muestreadores
   HTTPS; el truststore solo hace falta si P2 decide activar la verificación.

### 9. Monitoreo durante cada corrida

En el servidor, en otra terminal, justo antes de lanzar JMeter. Se detiene con
Ctrl+C cuando JMeter termina (o con `--duration <segundos>`). La etiqueta usa el
mismo nombre que el `.jtl`:

```bash
lab05 monitor --label before-50 --output-dir "$REPO/results/monitoring"
```

En la máquina de JMeter, a la vez:

- Linux (JMeter instalado o en Docker):
  `lab05-docker.sh monitor --host-only --label before-50-jmeter --output-dir "$PWD/results/monitoring"`.
  Dentro del contenedor, `/proc/stat` es el del host, así que mide la CPU de la
  máquina.
- Windows con JMeter instalado: `typeperf`, una muestra cada 5 s; `-sc` es el
  número de muestras (duración de la corrida entre 5):

  ```bat
  typeperf "\Processor(_Total)\% Processor Time" -si 5 -sc 40 -f CSV -o before-50-jmeter.csv
  ```

  En Docker Desktop, `/proc/stat` es el de la máquina virtual de Docker, no el
  de Windows.

Cada corrida deja `results/monitoring/<etiqueta>/` con `host.csv`,
`containers.csv`, `postgres.csv` y `meta.json` (incluye `max_connections`, las
réplicas de `operation` y el resumen de CPU). La CPU de `docker stats` está en
porcentaje de **un** núcleo (puede pasar de 100 %). Al terminar en la máquina de
JMeter, el script avisa si alguna muestra superó 70 %: esa corrida no es válida
y se repite. P4 cruza estos archivos con los `.jtl` por hora.

### 10. Antes de cada fase: restaurar el respaldo

```bash
lab05 snapshot restore .local/lab05/backups/<fecha>-datos-lab05 --yes
```

Luego P4 mide la fase **antes** (sección 7.4 del README).

### 11. Desplegar las 3 réplicas (solo cuando termine la medición del antes)

```bash
cd "$REPO"
git checkout g3-D-Prometeo/lab05-performance-and-scalability
lab05 start-stack                   # sin --prepare; reconstruye operation y gateway
lab05 compose ps operation          # 3 contenedores
```

Pruebas con 3 réplicas (escriben datos, por eso van antes de la restauración):

```bash
lab05 smoke-lb --origin https://prometeo:8443 --ca .local/ca/ca.crt --cycles 30 --workers 6
lab05 compose logs gateway | grep -o '"upstream":"[^"]*"' | sort | uniq -c
lab05 smoke-wss --cycles 30 --workers 3 --gateway-log
```

- `smoke-lb`: `30/30` ciclos y peticiones en 3 IP distintas.
- `smoke-wss`: `pedidos con order.created y order.closed: 30/30`,
  `réplicas de operation en ejecución: 3` y peticiones repartidas en 3
  `upstream`. Un cierre del WSS con código 4401 indica un problema de reloj,
  sesión o RabbitMQ.

Prueba con la app (2 tablets o una tablet y el cliente Linux, en la misma red):

1. Instale el cliente operativo que apunta a este servidor (ver
   `scripts/local/run_flutter.sh` y la sección "Configuración LAN" de
   [`docs/development/testing.md`](../../docs/development/testing.md#configuración-lan)).
2. Inicie sesión en los dos dispositivos con dos meseros del **mismo** salón
   (por ejemplo `lab5_mesero01` y `lab5_mesero05`, contraseñas en el CSV).
3. En uno, cree un pedido sin mesa, agregue productos y cóbrelo. En el otro, el
   pedido debe aparecer, cambiar y cerrarse sin recargar a mano.
4. Repítalo 5 veces seguidas y anote el resultado en la tabla 5.4.

Después, vuelva todo al estado del respaldo, **incluido catálogo**, porque
`smoke-lb` crea menús y productos:

```bash
lab05 snapshot restore .local/lab05/backups/<fecha>-datos-lab05 --databases all --yes
```

Repita el paso 7 (`server-after.json`) y P4 mide la fase **después**. Si se
repite una corrida, haga antes el paso 10.

### 12. Revisión final (cuando P5 termine de integrar)

```bash
lab05 check-readme laboratory_05/README.md README.md
```

Debe terminar con `0 problema(s)`. Después, a mano:

- que los números del texto coincidan con la tabla 8 y los gráficos;
- que el commit de la tabla 7.3 sea el que se midió;
- que se cumpla la checklist de la sección 9 de la guía del curso;
- que no se haya subido `.local/`, el CSV, tokens ni respaldos
  (`git status --ignored` y revisar el diff del PR).

---

## Pruebas de estos scripts

```bash
lab05 test
# o sin contenedor: python3 -B -m unittest discover -s laboratory_05/environment/tests -v
```

Las pruebas usan un stack falso HTTPS/WSS en `127.0.0.1`
(`tests/fake_stack.py`) que comprueba la forma de las pruebas DPoP (`htm`,
`htu`, `ath`, `jti` único) y simula la llegada tardía de productos por
RabbitMQ y los eventos `order.*`. Cubren la carga de datos (y que repetirla no
crea nada), la prueba WSS (también que falla si se pierden eventos), la
comprobación de la máquina de JMeter, el monitoreo, los marcos WebSocket, la
revisión del README y la orden `docker run` de `lab05-docker.sh`.

Además se ejecutó el recorrido completo con `lab05-docker.sh` y Docker real,
como usuario no root: `seed`, `smoke-wss`, `snapshot backup`/`restore
--databases all` contra un contenedor PostgreSQL 16 etiquetado como el servicio
`postgres` del proyecto Compose (con el bootstrap y las migraciones reales del
proyecto), `monitor`, `collect`, `check-jmeter`, `check-readme` y `test`; y,
también dentro del contenedor, `prepare_dev.py`, `docker compose config` (3
réplicas y binds con rutas del host) y `start-stack --dry-run`. En el entorno
donde se preparó este documento no se pudo ejecutar `start-stack` con el stack
completo porque no había acceso al registro de imágenes.

**Corrida completa del 2026-12-09.** En la máquina de medición sí se ejecutó el
stack real: `start-stack` con 1 réplica en `df3cf1e` y con 3 réplicas en
`fb39e58`, `seed` (4 salones, 20 meseros y 5 productos), `snapshot backup` y
`restore --databases all` con comparación de filas, `monitor` durante las ocho
corridas, `collect` para la tabla 7.3, `smoke-wss` 30/30 con reparto 29/32/29,
`check-readme` sin problemas y el balanceador con 30/30 ciclos. Los resultados
están en la [sección 8](../../laboratory_05/README.md#8-results).

## Límites

- El respaldo es una herramienta del laboratorio para repetir mediciones desde
  el mismo estado. No resuelve las copias del producto (siguen pendientes en
  `docs/README.md`).
- `restore` de solo `operation` no toca MongoDB: los reportes conservan los
  pedidos cobrados en corridas anteriores. No afecta a las rutas medidas, pero
  `reports` sigue consumiendo `order.closed` durante la carga en ambas fases.
- El monitoreo cuesta algo de CPU del servidor (un `docker stats` y un `psql`
  cada 5 s). Es igual en las dos fases.
- `smoke-wss` comprueba la llegada de eventos, no su orden: con varias réplicas
  el orden puede variar (sección 6.5 del README).
- El contenedor de herramientas monta el socket de Docker: solo para las
  máquinas del laboratorio.
