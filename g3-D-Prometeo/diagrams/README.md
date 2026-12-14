# Diagrama C&C — Vista de componentes y conectores

Esta carpeta contiene los artefactos actualizados al **segundo incremento
documental** que alinea el diagrama con la
[decisión 0004](../docs/arquitectura/decisiones/0004_eventos_sesiones_y_operacion_minima.md):
toda comunicación entre servicios es exclusivamente RabbitMQ (AMQP 0-9-1/TLS,
sin mTLS), incluidas la validación de sesiones realtime↔identidad y los permisos
operación↔realtime como **petición/respuesta por el broker**.

## Cambio respecto al diagrama anterior

- **Retirado** el conector `C09` (HTTPS directo realtime→identidad) y sus
  puertos `rt_identity` (IdentityPort, realtime) e `id_rt` (AuthPort, identidad).
- Las interfaces de mensajería pasan de publicar/suscribir a reflejar
  petición/respuesta **sin inventar topología** (exchanges, colas, routing keys
  y nombres de eventos siguen pendientes de contrato):
  - `rt_events`: `SubscribePort` → `SubscribeRequestPort` (suscripciones y
    peticiones; rol del conector `C18`: `subscriber + requester / broker`).
  - `id_events`: `PublishPort` → `PublishReplyPort` (publicación y respuesta de
    validación de sesión; rol de `C14`: `publisher + responder / broker`).
  - `op_events`: `PubSubPort` → `PubSubReplyPort` (publicación, suscripción y
    respuesta de permisos; rol de `C16`:
    `publisher + subscriber + responder / broker`).
- Se reutilizan los cinco conectores servicio–broker existentes: no se añade
  ningún conector entre servicios ni HTTP interno.
- Recuentos: **18 componentes, 48 puertos, 25 conectores** (antes 50/26).
- El detalle del broker ahora indica «AMQP 0-9-1 · pub/sub y petición/respuesta».

**Invariante respetado**: P/R expresa dependencia de interfaz, no dirección de
los datos. Los datos de negocio por WSS van solo realtime→Flutter; los roles
requester/responder aquí indico responsabilidad de interfaz.

## Estado objetivo vs implementado

El diagrama representa la **arquitectura objetivo aprobada** (ADR 0001 y 0004).
No está implementada como servicios: realtime, operación y el broker RabbitMQ
permanecen pendientes (partes P1–P6 del
[plan de reanudación](../docs/desarrollo/incrementos_tiempo_real_operacion.md)).
El diagrama no especifica contratos: ni topología RabbitMQ, ni eventos,
ni payloads, ni ACL; usarlo para deducirlos sería inválido.

## Fuentes

- `prometeo-cc-final.py` — generador (fuente de la geometría y validación).
- `prometeo-cc-final.modelo.json` — modelo fuente de nodos, puertos y
  conectores; el generador lo reescribe añadiendo la geometría calculada.
- `Components-and-connectors-view.png` — artefacto oficial exportado.
- `test_diagram.py` — prueba acotada de la semántica y la reproducibilidad.

## Dependencias (sin instalación propia)

- Python 3 con `ctypes` y las bibliotecas del sistema: `libcairo`,
  `libpango-1.0`, `libpangocairo-1.0` (medición de texto con DejaVu Sans).
- `rsvg-convert` (librsvg) para exportar el PNG.

Este reproducible no instala nada: si falta alguna herramienta, reportarlo en
lugar de improvisar instalaciones.

## Comandos exactos

```sh
# Prueba semántica + reproducibilidad (redactada TDD; debe terminar exit 0)
python3 diagrams/test_diagram.py

# Solo regenerar el SVG intermedio y validar colisiones
python3 diagrams/prometeo-cc-final.py

# Exportar el PNG oficial (9000×8850, mismo tamaño que la versión anterior)
rsvg-convert -z 1.5 -b '#111111' \
  -o diagrams/Components-and-connectors-view.png \
  /tmp/opencode/prometeo-cc-final.svg
```

El SVG intermedio (`prometeo-cc-final.svg`) lo escribe el generador en
`/tmp/opencode`: no se considera artefacto oficial ni se incluye en el
repositorio, y se regenera con cada corrida.

## Bitácora red/green — 2026-11-25

1. **RED**: se escribió primero `diagrams/test_diagram.py` y se ejecutó contra
   el modelo previo; falló con **exit 1 y 8 fallas** exactamente por la
   semántica objetivo (C09 HTTPS directo presente, recuentos 26/50, roles sin
   request/reply). **Límite de esta afirmación:** el modelo y el generador
   previos eran archivos sin seguimiento que el cambio sobrescribió, así que esa
   corrida roja no es reproducible desde el historial de Git; consta únicamente
   en el informe del worker. Lo verificable hoy es el verde de abajo y la
   reproducibilidad del generador actual.
2. **GREEN**: tras retirar C09/puertos y renombrar interfaces, la misma prueba
   pasó **29/29 comprobaciones, exit 0**; comprobaciones adicionales:
   - Recuentos: 18 nodos, 48 puertos, 25 conectores.
   - Conectores entre servicios: 5, todos `AMQP 0-9-1 / TLS`; cero HTTP/WSS
     interservicio; los clientes mantienen HTTPS→gateway y WSS directo→realtime.
   - Conectores conservados: DB `C10–C13`, copias `C19–C26`, gateway `C05–C08`.
   - Colisiones: 0 (validación propia del generador, exit 0).
   - Reproducibilidad: SVG idéntico en dos corridas (`sha256 75a0ed22d8dd3ea4…`);
     PNG obtenido dos veces de corridas independientes, idéntico
     (`sha256 445c494424e50362fa7e0934c89d51dcf406f0e1ac7feb2e4465c3f386ae758b`,
     9000×8850, ~1.6 MB), exportado con
     `rsvg-convert 2.63.4` (cairo 1.18.6, pango 1.58.2) con `-z 1.5 -b '#111111'`.
   - Revisión visual del PNG: sin lectura de imagen directa se verificó por
     píxeles con PIL/NumPy que el corredor del antiguo C09 (vertical junto a
     realtime y el tramo horizontal y=1080) quedó vacío; las marcas detectadas
     en la banda horizontal son las patas verticales legítimas de C01/C02 y el
     rótulo «Servidor local». Las etiquetas renombradas
     (`SubscribeRequestPort`, `PublishReplyPort`, `PubSubReplyPort`), las cinco
     etiquetas «AMQP(TLS)» y las notas nuevas renderizan con contenido.
   - Auditoría textual del SVG: 7 «HTTPS(TLS)» (C01, C02, C05–C08, C26-KV),
     5 «AMQP(TLS)» (C14–C18), 6 «PostgreSQL / TLS» (C10–C12, C19–C21),
     2 «MongoDB Wire / TLS» (C13, C22), 2 «WebSocket(WSS)» (C03, C04),
     3 «HTTPS(TLS) / D1 REST API» (C23–C25); sin rastro de `rt_identity`,
     `id_rt` ni `AuthPort`.

### Fallos reales encontrados

- La primera versión del archivo de prueba contenía comprobaciones sin
  sentido (condiciones triviales y sintaxis muerta); se reescribió completa
  antes de registrar cualquier resultado. No se registran otros fallos.

## Límites

- No se implementaron servicios, contratos, eventos, topología broker ni
  paths de pedidos.
- La prueba no sustituye `npm`/`flutter` ni pruebas funcionales; no se
  ejecutaron servicios ni contenedores.
- Sin commits, staging ni push desde esta tarea; los artefactos quedaron
  listos para inclusión según el plan del coordinador.
