# Contrato local de operación (lecturas P3-2a)

Incremento aprobado: **solo lecturas** de salones y layout, implementación
`services/operation`. Fuente de formas: modelos administrativos y operativos
existentes; no se copian estados de pedidos, Bearer antiguo, PUT completo ni
Idempotency-Key. Escrituras, comandos, pedidos, eventos, historial, WSS y
revocación global quedan **pendientes** y no se deducen de este documento.

## Transporte y autorización

- HTTPS vía gateway; upstream operación TLS `8080`. NGINX no contiene reglas de
  negocio.
- Las rutas de negocio requieren `Authorization: DPoP <JWT>` y una única
  cabecera `DPoP: <proof>`; Bearer y cabeceras duplicadas se rechazan.
- JWT RS256 con clave **pública** montada (`JWT_PUBLIC_KEY_FILE`), `JWT_KEY_ID`
  y `JWT_ISSUER` fijos; `typ=JWT`, subject entero positivo, iat no futuro, exp no
  vencido, duración 43200 s y `cnf.jkt` SHA-256. Se aceptan exclusivamente los
  pares aprobados `aud=admin`+`role=admin` y `aud=operational`+`role=waiter`.
- DPoP ES256/P-256 pública, `typ=dpop+jwt`, firma, thumbprint RFC 7638
  coincidente con `cnf.jkt`; `htm` método real (HEAD no se trata como GET), `htu`
  origen HTTPS externo configurado + path original sin query/fragment, y `ath`
  SHA-256 del JWT. No se confía en Host/Forwarded. iat no futuro y antigüedad
  <=60 s por defecto; `jti` no vacío <=256 bytes. Sin nonce adicional.
- Replay atómico persistente propio en `prometeo_operation`,
  `public.dpop_replays(jkt,jti,expires_at)` con PK `(jkt,jti)`. No se consulta
  identidad, sesiones ni RabbitMQ. Tras validar criptografía se consume incluso
  si después falla el dominio; un reintento exige proof/jti nuevos.
- Errores JSON `{ "error": "CODIGO" }`; 401 `INVALID_SESSION` /
  `INVALID_DPOP_PROOF` con `WWW-Authenticate: DPoP`; 404/403 según semántica;
  503 `DATABASE_UNAVAILABLE`; 500 `INTERNAL_ERROR`, sin secretos, SQL ni
  excepciones. Respuestas `Cache-Control: no-store`.
- Las lecturas no aceptan cuerpo de solicitud; `400 INVALID_JSON` no tiene caso
  de uso en este incremento (no hay comandos).

## Rutas

| Método y ruta | Respuesta |
|---|---|
| GET `/api/v1/operation/halls` | 200 `{halls:[{id,name,hidden}]}` |
| GET `/api/v1/operation/halls/{id}/layout` | 200 `{hall:{id,name,hidden},tables:[...],walls:[...],groups:[...]}` |
| GET `/health` | Sin auth; SELECT 1; 200 `{status:"ok",database:"ok"}` o 503 |

El gateway expone `/api/v1/operation/health` reescribiéndolo a `/health`; el
servicio no interpreta esa ruta pública como su probe interno.

`tables`: `{id,identifier,x,y,width,height,rotation}`. `walls`:
`{id,x,y,width,height,rotation}`. `groups`: `{id,visibleIdentifier,tableIds}`.
Los números son JSON numéricos; colecciones vacías son arrays. Lista y layout
se ordenan por `id` de forma determinista.

## Permisos y semántica

- `admin` lista todos los salones existentes, incluidos los ocultos con
  `hidden=true`, y obtiene el layout de cualquiera.
- `waiter` lista solo salones de `employee_halls` para su `sub` que no estén
  ocultos; nunca recibe un salón no asignado ni oculto.
- Layout de salón inexistente: **404 `HALL_NOT_FOUND`** para ambos roles,
  también para un mesero asignado a otro salón.
- Layout de salón existente oculto o no asignado para `waiter`:
  **403 `HALL_FORBIDDEN`**. Un `id` mal formado se trata como inexistente.
- La ocultación es lógica (`hidden_at`); no se borra contenido ni historial.
  Este incremento no expone escrituras para ocultar o asignar.

## Límites

Sin CRUD de salones/mesas/paredes/grupos, sin pedidos, sin eventos RabbitMQ,
sin historial, sin versiones de layout/permisos en la respuesta, sin clientes
Flutter adaptados, sin WSS y sin revocación global. Un JWT local sigue siendo
válido hasta `exp`; logout/revocación no se propagan a operación en este
incremento. La consulta no sustituye la aceptación funcional completa de
RF-015/RF-016.
