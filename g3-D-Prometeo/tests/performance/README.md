# Lab05 · P2: flujo de pedidos con JMeter/DPoP

Plan para **JMeter 5.6.3 sin plugins, Java 17+**. Implementa el contrato, no
provisiona datos/infraestructura y no acredita rendimiento ni un smoke real.
Ejecutar contra el servidor requiere autorización aparte.

## Puntos de entrada

| Archivo | Responsabilidad |
| --- | --- |
| `order_flow.jmx` | setUp → warmup opcional → carga → tearDown, grupos secuenciales |
| `perf_support.groovy` | CSV, claves/DPoP, TLS/HTTP y validación de login |
| `setup.groovy` | Validar todo; exactamente 20 logins secuenciales; publicar sesiones completas |
| `prepare_request.groovy` | PreProcessor JSR223: nueva prueba y cuerpo por solicitud |
| `execute_request.groovy` | Transporte medido, estado esperado y extracción de `order.id` |
| `teardown.groovy` | Finalizar tiempos y retirar referencias a las sesiones |
| `safe_results.properties` | Perfil **primario `-p`**, sin datos sensibles ni configuración heredada |
| `quiet_log4j2.xml` | Configuración primaria `-i`, logging OFF y sin appenders |
| `run_jmeter.py` | Preflight offline por defecto; ejecución explícita y salidas privadas nuevas |
| `result_validation.py` | Validación numérica/JTL, fases, readiness y cohorte por inicio |
| `credentials.template.csv` | Solo encabezado, sin cuentas ni contraseñas |
| `test_plan.py`, `test_preflight.py` | Estructura XML, perfil y límites de entrada, offline |
| `test_support.groovy` | Firma/claims reales, concurrencia y login con transporte falso |
| `test_runtime.groovy` | Motor JMeter real, transporte falso, sin HTTP ni JTL |
| `test_config.groovy` | PKCS12/CA sintética y guardas TLS/rutas, sin handshake/red |
| `test_regressions.groovy` | Futuro de cuerpo bloqueado: deadline/cancelación y códigos seguros |
| `test_tls.groovy` | Handshakes TLS reales en loopback: CA/SAN aceptados, CA ajena y hostname erróneo rechazados |
| `test_results.py`, `test_launcher.py` | Evidencia sintética, entorno acotado y proceso local bloqueado |
| `results/sample-smoke.jtl` | Muestra **real y sanitizada** del smoke temporal (7 columnas, sin secretos) |
| `results/sample-smoke-phases.csv` | Metadatos de fases de esa misma corrida (solo milisegundos) |

Contratos: [`identidad.md`](../../docs/contratos/identidad.md) y
[`pedidos.md`](../../docs/contratos/pedidos.md).
Referencias leídas: `scripts/tests/dpop_client.py` y
`laboratory_05/smoke_load_balancer.py`; **no se reutilizan sus cuentas embebidas**.

## Datos privados de P3 y preflight

1. P3 debe entregar 20 cuentas **mesero** activas, sus asignaciones a salones
   visibles y productos activos ya proyectados en operación. No se crean aquí.
   La guía contempla 4 salones/5 productos; el CSV selecciona 1 salón y
   **3 entradas de producto por cuenta** (los IDs pueden repetirse).
2. Copiar la plantilla **fuera del repositorio**, en directorio privado `0700`,
   y completar exactamente 20 filas: `username,password,hall_id,product_1_id,
   product_2_id,product_3_id`. Archivo regular propio `0600`, no symlink.
   También se acepta **tal cual** el `.local/lab05/waiters.csv` que genera
   `laboratory_05/environment/seed_load_data.py` (P3), con encabezado
   `username,password,user_id,hall_id,product_id_1…product_id_5`: se usa
   `hall_id` y los tres primeros productos y se ignoran `user_id` y el resto.
   No hace falta reescribir el CSV privado de P3, solo copiarlo fuera del
   repositorio con permisos `0600`.
   Username único, normalizado a minúsculas sin espacios exteriores (3–80);
   contraseña de 12–4096 caracteres; IDs positivos de 64 bits. CSV UTF-8,
   encabezado exacto, sin filas vacías ni campos multilínea/control. Admite
   campos entre comillas, comas entrecomilladas y `""` escapadas.
3. Origen HTTPS **exacto** de `PUBLIC_API_ORIGIN`, sin `/` final, usuario,
   contraseña, path, query ni fragmento. Relojes cliente/servidor sincronizados.
4. Truststore PKCS12 privado propio `0600`, externo al repositorio, con solo
   entradas de certificados CA verificados, nunca claves privadas. No se leen
   automáticamente `.local`, credenciales de desarrollo ni truststores del SO.
   El operador puede crearlo con `keytool -importcert -storetype PKCS12`,
   verificando la huella de la CA por un canal confiable. Usar `umask 077` y
   `-storepass:env PROMETEO_PERF_TRUSTSTORE_PASSWORD`; no poner el secreto en
   comandos, Git, propiedades `-J/-D` ni archivos de evidencia.
5. Disponer de Python/JMeter 5.6.3/JDK 17+ y SO **confiables**: distribución
   verificada, launcher oficial `bin/jmeter`, sin `bin/setenv.sh` ni wrappers
   arbitrarios. La guarda de layout no acredita integridad: verificarla por
   separado. Dos rutas **nuevas** externas para JTL/metadatos en directorio `0700`.

Desde la raíz del repositorio, ejemplo **solo de preflight local**, que no crea
salidas ni abre conexiones:

```bash
read -r -s PROMETEO_PERF_TRUSTSTORE_PASSWORD
export PROMETEO_PERF_TRUSTSTORE_PASSWORD
python3 -B g3-D-Prometeo/tests/performance/run_jmeter.py \
  --jmeter /ruta/jmeter/bin/jmeter --java-home /ruta/jdk \
  -Jorigin=https://host-autorizado:8443 \
  -Jusers=1 -Jrampup=0 -Jduration=60 -Jwarmup=0 \
  --credentials-csv /ruta/privada/meseros.csv \
  --truststore /ruta/privada/truststore.p12 \
  --jtl /ruta/privada/resultados/smoke.jtl \
  --phase-metadata /ruta/privada/resultados/smoke-phases.csv
```

El preflight Python valida rutas/CSV/tiempos y presencia de dependencias; **no
verifica contraseña PKCS12, versión ejecutada, cadena CA, hostname, permisos en
el servidor ni existencia/proyección de productos**. El setUp repite las guardas
antes de conectar y comprueba la versión exacta de JMeter.

Solo tras autorización para tráfico real, agregar `--execute` al mismo comando.
Esto realiza también los **20 logins**, incluso con un solo VU; cada login usa
una clave propia y se detiene al primer fallo. Los 20 solo se completan si todos
son válidos: no se repite ninguno ni se publican sesiones parciales.
Modo predeterminado `--mode smoke`: exige cero errores. Para medir sobrecarga usar
`--mode load`, con los tiempos del nivel explícitos. Exit: `0` preflight local o
ejecución válida sin errores; `1` smoke fallido o **carga analizable con errores**;
`2` generador/configuración, readiness, plazos o evidencia inválidos/incompletos.
**No descartar una carga por exit 1**: sus 503/timeouts son parte del resultado;
conservarlos y reportarlos. Exit 2 sí impide acreditar la ventana/metas del nivel.
`0` **no equivale a aceptación** de TLS, capacidad, CPU del generador ni datos.
No usar el exit de JMeter solo: puede devolver `0` aunque falle el setUp.

## Flujo, sesiones y errores

- VU de índice **base cero** `i` usa la sesión `i % 20`. Solo se comparten
  snapshots inmutables de token/clave/configuración; `Signature` se crea para
  **cada** prueba. El cliente HTTP es inmutable y thread-safe.
- ES256 usa `SHA256withECDSAinP1363Format`: firma JOSE `r || s`, 64 bytes,
  sin conversión DER. JWK P-256 público `crv,kty,x,y`, coordenadas unsigned
  **fixed32**, base64url sin padding, nunca `d`. `jti` nuevo aleatorio,
  `iat` Unix, `htm=POST`, `htu=origin+path` sin query/fragmento;
  `ath=base64url(SHA256(JWT ASCII))` solo después del login, **sin prefijo DPoP**.
- Login exige `200`, `token_type=DPoP`, usuario/rol `waiter`, `aud=operational`,
  identidad coherente, vida restante suficiente y `cnf.jkt` de la misma clave.
  Son comprobaciones de forma/vinculación sobre respuesta TLS: **no verifican
  independientemente la firma RS256/emisor** del JWT.
- Cada iteración: crear externo `{"external":true}` → **201**, extraer
  `order.id` entero positivo; `items/batch` con **3 objetos** `quantity=1` →
  **200**; `close` con `{"paymentMethod":"cash"}` → **200**.
- Un error HTTP, transporte, preparación o ID inválido conserva una muestra
  fallida y salta **al siguiente ciclo**: nunca agrega/cobra el pedido fallido,
  nunca reutiliza su ID. No hay retry, compensación ni borrado de pedidos.
  Un pedido parcialmente creado puede quedar abierto; P3 debe contar con ello.
- Estado/configuración/metadatos fatales producen `GENERATOR_FATAL` y detienen
  **todo** el test, retirando las referencias compartidas: no saltan a un bucle
  infinito de preparación. Un fallo fatal/timeout global puede impedir tearDown;
  la evidencia parcial queda inválida y la salida del proceso libera su memoria.
- Códigos fijos sin mensajes crudos: `CLIENT_TIMEOUT`, `CLIENT_CANCELLED`,
  `CLIENT_CONNECTION_ERROR`, `CLIENT_TLS_ERROR`, `CLIENT_CONTRACT_ERROR`,
  `CLIENT_PREPARATION_ERROR`; HTTP conserva el status recibido. No inferir un
  código de dominio del cuerpo, que no se guarda.
- No hay logout remoto: tearDown retira referencias de memoria a tokens/claves,
  incluso si falla escribir metadatos. Las sesiones del servidor caducan según
  contrato. No se promete zeroización de `String`, memoria JVM ni del sistema;
  el wrapper desactiva dumps/attach/core, pero no protege una máquina comprometida.

## TLS y transporte: no confiar en el sampler HTTP por defecto

JMeter suele utilizar verificadores de hostname permisivos. Por eso este plan
**no utiliza `HTTPSamplerProxy` ni el trust manager de JMeter**: emplea
`java.net.http.HttpClient` dentro del sampler JSR223, con `SSLContext` construido
del PKCS12 privado y `SSLParameters.endpointIdentificationAlgorithm=HTTPS`
aplicado al cliente. Rechaza la JVM con
`jdk.internal.httpclient.disableHostnameVerification=true`; fuerza HTTP/1.1,
sin redirecciones ni authenticator. Exige
`jdk.httpclient.disableRetryConnect=true` y no permite `enableAllMethodRetry`.
El cuerpo completo se recibe mediante `sendAsync(..., ofString()).get(...)`,
con deadline total **15 s** desde iniciar envío, no solo `HttpRequest.timeout`.
Si el futuro/cuerpo no termina se ejecuta `cancel(true)` y se registra
`CLIENT_TIMEOUT`, sin reintentar el POST. Cancelar no garantiza rollback remoto.

Esta configuración **no sustituye pruebas negativas reales**: antes de aceptar
el smoke, un revisor debe demostrar rechazo con CA desconocida y con certificado
firmado por CA confiable pero SAN/hostname incorrecto. No usar `-k`,
trust-all, callbacks permisivos ni rebajar HTTPS. Esas negativas siguen
**no ejecutadas** en esta entrega sin servidor autorizado.

El wrapper usa el perfil primario `-p` (no `-q`), logs crudos desactivados y
salida del proceso a `/dev/null`. Construye el entorno desde una allowlist:
no hereda `JMETER_HOME`, `JMETER_LANGUAGE`, `HEAP`, `GC_ALGO`, `VERBOSE_GC`,
`RUN_IN_DOCKER`, `JMETER_COMPLETE_ARGS`, opciones Java/agents/loader ni canales
desconocidos; fija PATH del sistema y JAVA_HOME explícito. Antes de leer CSV,
setUp verifica argumentos efectivos conocidos (orden final de flags de dump/
attach), ausencia de agentes/debug/JMX y perfil/logging seguros. **No es una
atestación ni un saneado total** de JVM, instalación o equipo comprometido.
No ejecutar el plan mediante GUI, listeners adicionales o
configuración de usuario desconocida. No se generan reportes HTML automáticamente.
La reutilización de conexiones de `HttpClient` **difiere del sampler HTTP nativo**;
mantener el mismo cliente/JDK/configuración en antes y después.

Cota global: `20*15 + duration + fases_con_drenaje*3*15 + 120` segundos
(2 fases si warmup>0; 1 si warmup=0). Los 120 s son margen explícito para
arranque, firma, parsing y cierre local; no un SLO. Ejemplos: 690 s con duración
180/warmup30; 525 s para smoke60/warmup0. Al vencer, o ante interrupción del
operador, se detiene **solo** el grupo de proceso creado por el wrapper
(TERM y KILL acotados, hasta 10 s adicionales), sin retries ni logout remoto.
Se conserva JTL parcial y se añade marcador de invalidez a metadatos; no se
sobrescriben muestras ni se convierte el límite en éxito.
Si el SO no confirma la terminación, se informa `RUN_INVALID_STOP_UNCONFIRMED`
y se exige inspección manual; no se afirma que el proceso/memoria se limpiaron.

## Tiempo: 180 nominal, ventana estable completa

Configuración aprobada para un nivel:
`-Jusers=50 -Jwarmup=30 -Jrampup=30 -Jduration=180`.
`duration` es el **total nominal**, no solo los segundos estables:

1. setUp/login queda **fuera** del reloj de tráfico.
2. Warmup: 1 VU inicia ciclos durante 30 s; termina el ciclo en vuelo.
3. Después de drenar warmup, sin solaparlo, comienza main. Sube durante 30 s
   hasta `users` y mantiene **120 s estables completos**.
4. Main deja de iniciar ciclos a los 150 s desde su propio arranque y termina
   los ciclos en vuelo. No corta solicitudes para aparentar duración exacta.

El usuario autorizó que login, transición y drenaje puedan elevar la duración
real sobre 180 s. La ventana estable se desplaza con el **arranque real de main**,
no se fija en `login+60` ni se recorta a 120 s desde un inicio nominal.
Smoke: `users=1,warmup=0,rampup=0,duration=60`; warmup no envía solicitudes.
Siempre se exige `duration > warmup + rampup`.

Metadatos privados
`phase,start_ms,stable_start_ms,end_ms,drain_end_ms,vu,entered_ms,exited_ms`:

- Fila `warmup`, si aplica: `start_ms=t0`, `end_ms=t0+warmup*1000`.
- Fila `load`: `start_ms=mainStart` real,
  `stable_start_ms=mainStart+rampup*1000`,
  `end_ms=mainStart+(duration-warmup)*1000`.
- `drain_end_ms`: máximo entre último fin de transporte y salida de sus VUs,
  completado en tearDown. Filas adicionales `warmup.vu`/`load.vu`: solo índice
  base cero, entrada y salida del VU, sin cuenta/clave/token.
- Se exige exactamente `users` participantes `load.vu`, todos con entrada
  `<= stable_start_ms` y salida `>= end_ms`, sin huecos/duplicados. La salida
  solo se registra al alcanzar el deadline entre ciclos completos. Ausencias,
  entradas tardías o salidas tempranas **invalidan** la ventana; no se desplaza
  stableStart para disimular readiness insuficiente. Un archivo incompleto no
  prueba que terminó el nivel.

Etiquetas JTL: `setup.login20`, `warmup.create/batch/close`,
`load.create/batch/close`, `teardown.memory`. Para P4 seleccionar **solo `load.*`**
cuya `timeStamp >= stable_start_ms` y
`timeStamp < end_ms`: **cohorte por inicio autorizada**, sin filtrar por fin.
Esperar y conservar también respuestas lentas/errores de esa cohorte completadas
durante drenaje; no censurarlas. p95/promedio solo sobre éxitos de la cohorte;
errores sobre todos sus intentos. La **tasa exitosa de cohorte** es éxitos de
esa cohorte divididos por `(end_ms-stable_start_ms)/1000` (**120 s** en el nivel
nominal), no por tiempo entre primera/última muestra ni por tiempo de drenaje.

No confundirla con la **tasa de completadas dentro de ventana**: éxitos con
`stableStart <= timeStamp+elapsed < end`, aunque empezaran antes de stableStart,
divididos por los mismos 120 s. Pueden diferir; etiquetar ambas métricas si se
reportan. Intentos iniciados después de end durante drenaje de un ciclo no
pertenecen a la cohorte. No mezclar setup/warmup/teardown con ella.

La firma/cuerpo se preparan en el PreProcessor, fuera del tiempo registrado.
El sampler descuenta preparación local y termina explícitamente el cronómetro
al completarse el futuro del cuerpo (último byte recibido), antes del parseo JSON.
Incluye conexión/TLS si se requiere y scheduling del cliente; no mide solo CPU
del servidor. Los errores de preparación no son latencias HTTP exitosas.

## Evidencia y límites

JTL permitido: `timeStamp,elapsed,label,responseCode,success,grpThreads,allThreads`.
Nunca se guardan bodies, samplerData, cabeceras, URL, query, JWT, DPoP,
contraseñas, excepciones crudas ni variables del usuario. Se validan números
timestamp/elapsed/hilos, schema exacto, fases finalizadas y readiness coherente.
Los códigos de transporte/contrato son fijos; no se conserva el cuerpo para distinguir
errores de dominio con el mismo HTTP. Consultar únicamente monitoreo seguro
autorizado. No entregar un JTL antes de un smoke real autorizado y revisado.

Pruebas offline reproducibles desde la raíz, con herramientas ya disponibles:

```bash
python3 -B -m unittest discover -s g3-D-Prometeo/tests/performance -p 'test_*.py'
JAVA=/ruta/jdk/bin/java
JMETER_HOME=/ruta/apache-jmeter-5.6.3
"$JAVA" -cp "$JMETER_HOME/lib/*" groovy.ui.GroovyMain \
  g3-D-Prometeo/tests/performance/test_support.groovy \
  g3-D-Prometeo/tests/performance
"$JAVA" -cp "$JMETER_HOME/lib/*" groovy.ui.GroovyMain \
  g3-D-Prometeo/tests/performance/test_regressions.groovy \
  g3-D-Prometeo/tests/performance
PROMETEO_PERF_TRUSTSTORE_PASSWORD=offline-test-only \
"$JAVA" -XX:+DisableAttachMechanism -Djdk.httpclient.disableRetryConnect=true \
  -Djdk.httpclient.enableAllMethodRetry=false \
  -Djdk.internal.httpclient.disableHostnameVerification=false \
  -cp "$JMETER_HOME/lib/*" groovy.ui.GroovyMain \
  g3-D-Prometeo/tests/performance/test_tls.groovy \
  g3-D-Prometeo/tests/performance
PROMETEO_PERF_TRUSTSTORE_PASSWORD=offline-test-only \
"$JAVA" -XX:+DisableAttachMechanism -Djdk.httpclient.disableRetryConnect=true \
  -Dlog4j.configurationFile=g3-D-Prometeo/tests/performance/quiet_log4j2.xml \
  -cp "$JMETER_HOME/lib/*" groovy.ui.GroovyMain \
  g3-D-Prometeo/tests/performance/test_config.groovy \
  g3-D-Prometeo/tests/performance
"$JAVA" -Dlog4j.configurationFile="$JMETER_HOME/bin/log4j2.xml" \
  -Djmeter.logfile=/tmp/opencode/p2-offline-runtime.log \
  -cp "$JMETER_HOME/lib/*:$JMETER_HOME/lib/ext/*" groovy.ui.GroovyMain \
  g3-D-Prometeo/tests/performance/test_runtime.groovy \
  g3-D-Prometeo/tests/performance "$JMETER_HOME"
```

Ejecutadas: 25 pruebas Python; Groovy de JMeter con Java 21, fixed32,
claims/ath, verificación desde JWK, 240 firmas concurrentes, negativas de
vinculación de login y aritmética de fases; PKCS12/CA sintética, parámetros
HTTPS aplicados al cliente y guardas negativas de configuración (sin handshake);
handshakes TLS reales en loopback (`test_tls.groovy`): SAN de IP aceptado con la
CA confiada, CA ajena rechazada como `CLIENT_TLS_ERROR` y hostname incorrecto
rechazado sin alcanzar el handler;
motor JMeter 5.6.3
con transporte **falso**, 1/25 VUs, mod20, readiness de toda la ventana sin cortar,
fallo real de escritura de metadatos que detiene sin red, errores e IDs inválidos
sin pasos posteriores y limpieza. Regresión del futuro no completado que se
cancela por deadline, sin servidor/socket. El plan original además se
cargó y abortó sin credenciales antes de cualquier flujo: es evidencia
**fail-closed**, no smoke ni medición de carga. Los artefactos temporales de ese
fallo no se entregan como resultados del laboratorio.

## Smoke temporal ejecutado

El 2026-12-08, con autorización del usuario y sin entorno de P3 disponible, se
levantó un stack **temporal y aislado** en Docker local: proyecto `p2smoke`,
volúmenes, redes, CA, JWT y credenciales nuevos; PostgreSQL, RabbitMQ, MongoDB,
identidad, catálogo, operación, reportes y gateway. **Una sola** réplica de
`operation`. Origen `https://127.0.0.1:18443`; Java 21.0.10 y JMeter 5.6.3.
Los datos sintéticos (4 salones, 20 meseros, 5 productos) se crearon por API y
se esperó la proyección por RabbitMQ antes de medir.

Comando: `--execute --mode smoke -Jusers=1 -Jrampup=0 -Jwarmup=0 -Jduration=60`
con el runner, CSV y truststore privados. Incluyó los 20 logins secuenciales
(9.9 s, fuera de la ventana).

| Comprobación | Resultado |
| --- | --- |
| Ventana de tráfico | 60 s completos, 1 VU, sin calentamiento ni subida |
| Ciclos completos | 343 (crear 201, lote 200, cobrar 200) |
| Peticiones de carga | 1029, todas exitosas; 0 errores |
| Latencia (transporte HTTPS) | mediana 56 ms, p95 66 ms, máximo 90 ms |
| Coherencia en servidor | 343 pedidos, 0 abiertos, 1029 líneas, 343 pagos |
| TLS negativo | CA ajena y hostname erróneo rechazados; ver §pruebas |

Evidencia sanitizada: [`results/sample-smoke.jtl`](results/sample-smoke.jtl) y
[`results/sample-smoke-phases.csv`](results/sample-smoke-phases.csv). Solo
tienen las 7 columnas permitidas y milisegundos; no contienen cuentas, tokens,
pruebas DPoP, cabeceras ni cuerpos.

**Alcance:** valida el flujo funcional y el plan, no capacidad. No es la línea
base ni el "después", no usa 3 réplicas y el generador compartió máquina con el
servidor; tampoco se muestreó la CPU del generador. Los recursos temporales se
retiraron al terminar. La medición válida sigue siendo la de P4 en el entorno de
P3.

Los hallazgos previos de la revisión independiente están cerrados sin
bloqueantes. Comprobó además, con motor/colector CSV reales y transporte falso de
25 VUs, el esquema de siete columnas y la aceptación conjunta de JTL y readiness,
conservando dos fallos intencionales; esa evidencia sintética no es rendimiento.

Pendiente: el cliente Flutter real en tablets contra el stack de mediciones. El
smoke, las negativas TLS, la línea base, los cuatro niveles de carga con
monitoreo y CPU del generador, y la comparación antes/después ya se ejecutaron
en el entorno de medición; sus resultados están en
[`laboratory_05/README.md`](../../laboratory_05/README.md#8-results) y en
[`results/p4/`](results/p4/). La verificación global independiente ejecutó
análisis sin incidencias en ambos clientes: administrativo, 292 pruebas aprobadas
y 3 omitidas; operativo, 210 aprobadas y 1 omitida. Estos resultados no acreditan
por sí solos el flujo HTTP de JMeter; la evidencia de la medición es la de la
sección 8 del laboratorio.

Registro de trabajo: primero se escribió el test de estructura y falló por plan
ausente; después se implementaron plan/helpers y se corrigieron contra pruebas
reales el perfil JTL primario, limpieza y control de ciclos; finalmente se
documentaron la decisión temporal confirmada y las limitaciones, sin atribuir
aceptación ni fabricar un JTL de rendimiento.
La revisión posterior detectó censura de cola, timeout incompleto de cuerpo,
bucle fatal y proceso no acotado: se escribieron regresiones que fallaron antes
de corregirlos, y se añadieron cohorte por inicio, deadline/cancelación,
fail-fast fatal, presupuesto global, clasificación y evidencia por VU.
La comprobación CLI sin credenciales también detectó que JMeter no añadía
muestras a un CSV existente vacío: el launcher ahora reserva los archivos
exclusivamente con sus encabezados reales, sin sobrescribir evidencia.
