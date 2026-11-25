# Integración catálogo — registro del worker

- Leídos AGENTS.md, CONTRIBUTING.md y contrato de identidad; cargadas skills
  orchestration y ub-mode. Ámbito limitado al transporte, gateway e infraestructura
  local aprobados; sin commits, instalaciones ni migraciones.
- Estado inicial: cambios ajenos en database/postgres; no se modifican.
- Coordinador confirmó variables CATALOG_DATABASE_URL, CATALOG_TLS_CERT_FILE,
  CATALOG_TLS_KEY_FILE, JWT_PUBLIC_KEY_FILE y perfil JWT/DPoP compartido.
- Plan verificable: pruebas fallidas primero para material aditivo y Compose;
  luego solicitudes genéricas autenticadas y adaptación exclusiva de catálogo.

## Acciones y decisiones

1. Añadidas pruebas TLS SAN `catalog`, RSA pública derivada, ampliación de entorno
   antiguo sin cambiar ningún byte existente y Compose catálogo aislado.
   Primera ejecución falló por certificado/pública/servicio ausentes (4 errores
   esperados); implementada generación nueva y ampliación bajo lock existente.
   Material parcial se rechaza sin reparar ni sobreescribir; no se tocó `.local`
   real ni se usó `--overwrite` sobre entorno existente.
2. Compose añade catálogo TLS:8080 sin puerto host, redes api/database, base
   prometeo_catalog/usuario exclusivo, pública RSA read-only y perfil
   issuer/kid/origin/DPoP idéntico a identidad; privada JWT solo en identidad.
   No se modifica el namespace ni volumen existente.
3. Pruebas nuevas gateway fallaron inicialmente (3/8) por 404 catálogo.
   Añadidas rutas delimitadas (no `/catalogue`), health exacto reescrito,
   SNI catalog, CORS completo y rechazo de cabeceras ambiguas antes del upstream.
   NGINX rechaza dos líneas Authorization con 400 de parsing; una Authorization
   concatenada o X-Prometeo-Client duplicado devuelve 401 INVALID_SESSION,
   DPoP duplicada 401 INVALID_DPOP_PROOF. CORS preflight no exige credenciales.
4. Test paquete falló primero al no existir authenticatedRequest.
   Añadida petición genérica same-origin con JSON opcional, prueba nueva y
   token+clave persistidos; devuelve respuesta sin reinterpretar el contrato.
   Reutiliza transporte TLS y exclusión de login/session/logout hasta leer
   respuesta; no expone cabeceras firmadas separadas susceptibles a carreras.
   Un test adicional reprodujo logout obsoleto borrando una sesión nueva y
   se corrigió comprobando token antes del bloque de borrado.
5. Test admin falló primero por rutas antiguas; ahora GET y once mutaciones
   (incluido DELETE y configuración menús/salón) usan DPoP y prefijo catálogo.
   Conservados payloads, modelos, estados y errores del servidor; DELETE conserva
   PRODUCT_DEACTIVATION_FAILED. No se migran salones/empleados/overview/realtime.
6. Añadidas pruebas HTTPS reales efímeras del transporte de recursos: CA explícita,
   rechazo CA no confiable y SAN distinto, redirección 307 no seguida.
   Solo fixtures de prueba, sin servicio alternativo ni stack operativo.
7. Actualizados README de gateway, scripts locales, paquete y transporte admin.
   `dart format` aplicado solo a los Dart modificados; dos avisos de estilo
   descubiertos por analyze fueron corregidos antes de la entrega.

## Evidencia ejecutada

| Comprobación | Resultado |
|---|---|
| `python3 -B -m unittest test_prepare_dev test_compose test_run_flutter` desde scripts/local | 33 aprobadas (reejecución final con pública incoherente) |
| `docker build --target config-test --tag prometeo-catalog-gateway:config-test api_gateway` | nginx -t y 8 pruebas HTTPS de borde aprobadas |
| `flutter test` en apps/packages/device_auth | 28 aprobadas, 4 integración identidad omitidas por opt-in |
| `flutter test test/resource_tls_test.dart` | 2 aprobadas con TLS real efímero |
| `flutter test` en apps/admin_client | 40 aprobadas (incluye rutas/DPoP de catálogo) |
| `flutter test` en apps/operational_client | 39 aprobadas; salida offline esperada de test splash |
| `flutter analyze` en ambos clientes | sin incidencias |
| `npm run cloud:typecheck` | aprobado |
| `npm test` | 13 aprobadas |
| `git diff --check` | aprobado, sin errores de espacios |

`flutter analyze` final del paquete también aprobó sin incidencias.
No se instalaron herramientas host ni se añadieron dependencias.
Docker config-test instala dependencias únicamente dentro de su imagen de prueba.

## Límites y evidencia NO ejecutada

- No se arranca stack ni se aplica migración a volúmenes existentes.
  No se acredita conexión NGINX → Drogon catálogo → PostgreSQL, ni pruebas
  integradas de autorización de catálogo: corresponden a la integración con
  los otros workers y a autorización explícita del coordinador.
- Las 4 pruebas opt-in de identidad no se ejecutaron contra servicios reales.
  No se verifica navegador/dispositivo físico ni almacén seguro del SO real.
- **Bloqueo funcional UI fuera de alcance:** MenusPage._load espera
  Future.wait(getCatalog, getRooms); getRooms mantiene `/api/v1/halls` anterior
  con Bearer y el gateway objetivo no lo implementa. Su 404 impide presentar
  catálogo aunque el recurso nuevo funcione; no se rediseña pantalla ni se
  inventan salones para ocultarlo.
- No hay llamadas `/bootstrap` en los Dart actuales. El arranque solo comprueba
  `/health` de identidad; dashboard mantiene overview/actividad/realtime antiguos.
  Esto no acredita catálogo saludable ni todos los módulos operativos.
- No se ejecutan herramientas crapper/dryer/mutator: no se incorporan herramientas
  nuevas ni umbrales sin acuerdo previo.
- La prueba adicional de pública existente incoherente reprodujo inicialmente
  reutilización incorrecta (retorno 0); ahora se compara con la derivación de la
  privada actual y se rechaza sin modificarla antes de añadir material.
- No se modifican database/postgres, services/catalog ni docs/contratos/catalogo.md;
  sus cambios concurrentes son de otros workers. Sin commits/push.

## Archivos propios

- `docker-compose.yml`
- `api_gateway/{Dockerfile,default.conf.template,README.md,tests/test_gateway.py}`
- `scripts/local/{dev_tls.py,prepare_dev.py,test_prepare_dev.py,test_compose.py,README.md,CATALOG_WORK_LOG.md}`
- `apps/packages/device_auth/{lib/src/identity_client.dart,test/identity_client_test.dart,test/resource_tls_test.dart,README.md}`
- `apps/admin_client/{lib/services/admin_api/catalog.dart,lib/services/admin_api/README.md,test/catalog_transport_test.dart}`

## Incremento aprobado: carga parcial de salones (task_bc2ed0dad03f)

Este incremento **resuelve el bloqueo UI de getRooms descrito anteriormente**;
el registro previo se conserva como evidencia histórica, no como estado actual.

### Acciones y razón

1. Presentados archivos/aceptación al iniciar; aprobación explícita recibida en
   encargo del coordinador. Recargada ub-mode; sin commits/push.
2. Escritas primero cuatro pruebas de widget; las cuatro fallaron con la
   implementación previa porque Future.wait ocultaba Dinner/acciones y no
   existía reintento independiente de salones.
3. Separadas `_load` (catálogo) y `_loadRooms` (salones) en MenusPage.
   Tienen carga, fallo y reintento propios. La espera/fallo de salones muestra
   un aviso no bloqueante, pero deja catálogo y sus acciones disponibles.
   Guardar/reintentar catálogo no vuelve a pedir salones ni borra su error.
4. La lista de salones es nullable: `null` significa no obtenida, no vacía
   autoritativa. Los diálogos reciben `null` si salones no está disponible;
   omiten solo controles de asignación y muestran su motivo. Se conserva
   estructura/estilo de tarjetas y diálogos, sin rediseñar dashboard.
5. Crear menú/producto funciona sin asignaciones (`[]` es intención explícita
   de creación, no datos de salones inventados). Editar producto inicializa
   hallIds desde el catálogo y conserva todos los existentes al guardar sin
   salones, incluidos IDs que no aparecen tras recuperar la lista.
   No se alteran hallAssignments existentes de los menús.
6. Añadidas pruebas de recuperación de salones, error catálogo independiente
   y entrada desde dashboard con 404 reales del MockClient para las rutas
   antiguas de overview/actividad/salones. El test navega mediante Manage menus,
   usa el transporte DPoP actual y recibe catálogo correcto.
   Ajustes del fixture: etiqueta de navegación real y expiración del timeout
   realtime de 10 segundos tras desmontar el dashboard, sin alterar ese servicio.
7. Actualizados README de menús y transporte; aplicado dart format solo a los
   archivos Dart de este incremento. No se toca operación ni otras features.

### Evidencia actualizada ejecutada

| Comprobación | Resultado |
|---|---|
| `flutter test test/catalog_partial_loading_test.dart` | 7 aprobadas después de las 4 fallidas iniciales |
| `flutter analyze` en admin_client | sin incidencias |
| `flutter test` en admin_client | 47 aprobadas (40 anteriores + 7 nuevas) |
| `flutter analyze` en operational_client | sin incidencias |
| `flutter test` en operational_client | 39 aprobadas; excepción offline de splash es salida esperada del test |
| `npm run cloud:typecheck` | aprobado nuevamente |
| `npm test` | 13 aprobadas nuevamente |
| `git diff --check` | aprobado nuevamente |

### Recorrido de entrada y límites

- Revisados SplashScreen, AdminAuthView, AdminDashboard, overview y realtime.
  Health de identidad y restauración/login siguen siendo requisitos previos
  legítimos. No se encontró una llamada bootstrap adicional.
- Prueba desde dashboard con token persistido y overview/actividad 404 confirma
  que esos errores **no impiden abrir catálogo**. Actividad ignora su fallo y
  overview conserva su comportamiento anterior (métricas por defecto); no se
  corrige esa representación fuera del alcance solicitado.
- Realtime antiguo no bloquea navegación; mantiene su conexión/reintento y
  timeout existentes. La prueba no acredita WebSocket operativo ni lo migra.
- `/api/v1/halls` sigue sin implementar; se informa al usuario y únicamente
  las asignaciones quedan no disponibles hasta recuperarlo. No se inventa
  servicio de operación ni se añaden endpoints.
- No se realizó prueba en dispositivo/navegador ni stack real para esta
  corrección: son pruebas de widget/transporte inyectado, no aceptación E2E.
  No hay cambios de secretos/volúmenes, migraciones ni instalaciones.

### Archivos de este incremento

- `apps/admin_client/lib/features/dashboard/menus/menus_page.dart`
- `apps/admin_client/lib/features/dashboard/menus/parts/catalog_actions.dart`
- `apps/admin_client/lib/features/dashboard/menus/parts/menu_dialog.dart`
- `apps/admin_client/lib/features/dashboard/menus/parts/product_dialog.dart`
- `apps/admin_client/lib/features/dashboard/menus/parts/page_components.dart`
- `apps/admin_client/lib/features/dashboard/menus/README.md`
- `apps/admin_client/lib/services/admin_api/README.md`
- `apps/admin_client/test/catalog_partial_loading_test.dart`
- `scripts/local/CATALOG_WORK_LOG.md`
