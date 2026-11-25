# Reglas de organización y colaboración

## Arquitectura y límites de responsabilidad

La [arquitectura objetivo](docs/arquitectura/README.md) y la
[decisión 0001](docs/arquitectura/decisiones/0001_arquitectura_objetivo.md)
sustituyen la regla anterior de backend exclusivo `apps/cloud_api`.
El objetivo está aprobado; identidad y catálogo administrativo ya están
implementados y probados, mientras que operación, reportes, tiempo real,
RabbitMQ y las sesiones ampliadas siguen pendientes de incremento aprobado.

- Los clientes Flutter presentan y coordinan la interacción; consumen HTTPS para lecturas y comandos y WSS para tiempo real.
- NGINX es el gateway y reverse proxy de API, sin lógica de negocio.
- Los servicios locales C++/Drogon son identidad, catálogo, operación, reportes y tiempo real.
- Identidad, catálogo y operación tienen PostgreSQL separados por dominio; operación incluye historial. Reportes mantiene proyecciones en MongoDB.
- RabbitMQ integra servicios mediante AMQP 0-9-1/TLS. Operación recibe el catálogo por eventos, sin llamada directa catálogo-operación.
- El sincronizador local, sin reglas de negocio, envía copias lógicas a D1 y JSON a Workers KV. Cloudflare es exclusivamente respaldo horario incremental desde la última actualización confirmada, no backend operativo.
- Contratos, autenticación, consistencia, fallos y restauración requieren decisiones específicas antes de implementarlos. La periodicidad horaria no define RPO, RTO ni retención.
- Los únicos roles funcionales aprobados son mesero y administrador. Los requisitos de pagos y demás alcance se centralizan en [requisitos](docs/requisitos/README.md).

## Reemplazo y datos existentes

- Se realizará un reemplazo completo, sin preservar el backend anterior ejecutable ni mantener convivencia progresiva.
- La presencia temporal de código anterior no crea una segunda arquitectura normativa. Su retirada debe pertenecer a un incremento aprobado.
- Conserva en lo posible estructura y tablas existentes, separadas por servicio. El [mapa de datos](docs/arquitectura/datos.md) es propuesto, no un esquema físico aprobado.
- No confundas ausencia de conservación del backend con permiso para perder datos, borrar usuarios o alterar importes e historial.
- D1 se modifica únicamente mediante migraciones nuevas en `database/d1/migrations`; una migración aplicada no se reescribe. Las migraciones de los nuevos almacenes también serán versionadas y revisables.
- No crees un servidor Node o una base SQLite local paralelos como atajo al objetivo. No recrees `source/backend`, mDNS, mTLS ni emparejamiento por QR sin aprobación específica.
- No conserves aliases, parsers o dependencias de arquitecturas retiradas “por si acaso”. Git es el historial.
- Un cliente Flutter no importa archivos del otro salvo la dependencia explícita del administrativo al operativo para reutilizar la vista en vivo.

## Carpetas, funciones y complejidad

- Organiza cada funcionalidad dentro de `features/<nombre>` de su aplicación o servicio propietario.
- Cada feature tiene un `README.md` breve con alcance y puntos de entrada.
- Separa transporte, validación, reglas de negocio, persistencia y presentación; evita archivos que acumulen todas esas responsabilidades.
- Las funciones deben tener un propósito claro, nombres descriptivos y flujo comprensible. Reduce anidamiento y extrae responsabilidades cuando dificulten razonar o probar el comportamiento.
- Los archivos coordinadores de UI montan estado y composición; diálogos, lienzos, flujos y widgets grandes van en archivos separados.
- Al superar unas 500–700 líneas evalúa una separación por responsabilidad. No dividas solo para cumplir una cifra ni uses ese umbral para justificar funciones complejas.
- Usa `snake_case` en nombres de archivo y capacidades en nombres de carpetas, no dispositivos antiguos.
- Antes de cambiar código carga la skill `ub-mode`, también en workers. Si no está disponible, informa el bloqueo. Sus instrucciones no autorizan push, limpieza, instalaciones ni decisiones pendientes; comprueba compatibilidad y acuerda herramientas/umbrales antes de incorporarlos.

## Contratos, eventos y requisitos

- Conserva nombres públicos y comportamiento observable durante refactors. Antes de cambiar un contrato por un nuevo requisito, identifica su aprobación y acuerda productores, consumidores y pruebas.
- No deduzcas nombres de endpoints, eventos, colas, tokens o mecanismos de entrega a partir del diagrama.
- Registra requisitos RF-XXX/RNF-XXX con descripción, prioridad, estado y criterios verificables; lo no confirmado figura como propuesto.
- Mantén requisitos, componentes y pruebas relacionados en `docs/requisitos/trazabilidad.md`.
- Registra decisiones relevantes en `docs/arquitectura/decisiones/`; no dupliques fuentes normativas contradictorias.

## Coordinador y workers

- Presenta cada incremento con alcance, archivos, aceptación y plan de commits; espera aprobación.
- Usa español y explica decisiones y verificación. Pregunta lo ambiguo antes de actuar; puedes continuar tareas independientes.
- La coordinación solicitada usa Orca y workers de OpenCode, sin sustitución por subagentes internos.
- Acota cada encargo por objetivo, contexto, archivos permitidos, restricciones, dependencias y evidencia; el worker escala dudas al coordinador por los mecanismos de preguntas de Orca.
- Usa notificaciones y mensajes de Orca, no sondeo ni instrucciones en terminales ajenas. Revisa el resultado; no integres automáticamente ni interpretes silencio como éxito.
- No borres, reviertas ni incluyas trabajo ajeno. Publicación, despliegue, push y operaciones destructivas requieren autorización explícita.
- Si dos implementaciones interfieren, usa worktrees distintos y aísla puertos, contenedores, volúmenes, bases y recursos remotos. Un worktree no transporta archivos sin commit ni aísla servicios por sí solo.

## Verificación y commits

1. Actualiza el README de la responsabilidad afectada, requisitos, trazabilidad y decisiones aplicables.
2. Añade migraciones y pruebas cerca del comportamiento modificado cuando corresponda.
3. Mientras exista el código correspondiente, ejecuta `npm run cloud:typecheck`, `npm test` y `flutter analyze`/`flutter test` en ambos clientes antes de entregar; añade las comprobaciones de componentes nuevos cuando se acuerden.
4. Informa resultados aprobados, fallidos y no ejecutados, con sus bloqueos. Documentar una prueba no equivale a ejecutarla.
5. Usa la skill `git-conventional_commit`. Un propósito por commit, con documentación y pruebas aplicables; revisa el diff y añade rutas explícitas, nunca `git add .` indiscriminadamente.
6. La aprobación de un incremento permite sus commits locales conforme al plan, no push. Reporta hashes, propósito y verificaciones.
7. No incluyas secretos ni trabajo ajeno; no hagas squash, amend ni reescribas historial sin autorización.
