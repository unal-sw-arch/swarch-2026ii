# 0003 — Catálogo administrativo local

## Estado y contexto

Decisión aprobada para el incremento de catálogo posterior al login local.
Implementación y pruebas por componente registradas; aceptación E2E de transporte
Flutter headless aprobada contra NGINX, identidad/catálogo Drogon y PostgreSQL
reales, incluido reinicio de catálogo/PostgreSQL. No prueba renderizado UI/web
ni almacenamiento seguro físico. No sustituye los límites de las decisiones
0001 y 0002 ni modifica el contrato de identidad.

## Decisión

- `services/catalog` implementa C++/Drogon sobre HTTPS, detrás del gateway;
  lecturas y comandos requieren administrador (`aud=admin`, `role=admin`).
  Las mutaciones nuevas usan `/api/v1/catalog/admin/...`, no las rutas cloud.
- Valida RS256 localmente con `JWT_PUBLIC_KEY_FILE` montada read-only,
  emisor/kid fijos y el perfil JWT de 12 horas. No recibe la privada de identidad.
  Exige DPoP ES256 ligado al token, método y URL externa configurada, sin
  confiar en Host/Forwarded; consume replay atómico persistente propio en
  `prometeo_catalog.public.dpop_replays`, sin consultar identidad.
- PostgreSQL catálogo conserva nombres y estructura compatibles del origen:
  ingredientes, menús, categorías, productos, posiciones y asignaciones.
  `hall_id` es referencia externa positiva sin FK ni validación de existencia
  en operación. No se crea esquema operativo ni llamada catálogo-operación.
- Validación y escrituras administrativas son atómicas y serializadas entre
  instancias mediante bloqueo asesor transaccional. Reordenación completa,
  categoría/producto del mismo menú, primario único por salón y baja lógica
  siguen el [contrato](../../contratos/catalogo.md), fuente de formas y errores.
- `value` representa pesos enteros no negativos, sin conversión a centavos,
  rango 0..9007199254740991. La nueva migración acumulativa PostgreSQL catálogo
  `0003_product_value_bigint.sql` amplía a BIGINT y limita el máximo, preservando
  el CHECK no negativo; no reescribe 0001/0002 ni migra D1.
- Semilla mínima solo opt-in de desarrollo y sobre catálogo vacío, sin
  asignaciones a salones, IDs explícitos ni sobrescritura de datos existentes.
- UI administrativa carga catálogo y salones por separado con avisos/reintentos
  independientes. La falta de salones no bloquea catálogo; editar conserva
  asignaciones existentes, incluidos IDs no visibles. Crear sin asignaciones
  es explícito, no una lista de salones inventada.

## Consecuencias y límites

No incluye eventos, RabbitMQ, outbox, servicio de operación, reportes, WSS,
copias ni restauración. No implementa deduplicación por `Idempotency-Key`;
una respuesta perdida no autoriza reintentar mutaciones a ciegas.
No importa ni borra datos anteriores. Las pruebas de copias/restauración
siguen pendientes y no aprobadas; no se añaden garantías RPO/RTO.

## Evidencia y aceptación

Requisitos RF-010 a RF-012 y RNF-011 en [requisitos](../../requisitos/README.md);
componentes/pruebas en [trazabilidad](../../requisitos/trazabilidad.md).
Registros: `services/catalog/WORK_LOG.md`, `database/postgres/WORK_LOG.md` y
`scripts/local/CATALOG_WORK_LOG.md`. [Verificación](../../development/testing.md)
distingue los resultados aislados de la aceptación conjunta de transporte y
sus límites físicos.
