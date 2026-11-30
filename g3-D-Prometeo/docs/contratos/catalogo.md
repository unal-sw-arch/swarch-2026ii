# Contrato local de catálogo

Incremento aprobado: lecturas y mutaciones administrativas; implementación
`services/catalog`. El contrato se define por los servicios locales y sus
pruebas; el backend Cloudflare/D1 anterior fue retirado y sus rutas quedan solo
como referencia histórica en Git.

## Transporte y autorización

- HTTPS vía gateway, upstream catálogo TLS `8080`; nunca HTTP directo ni mTLS.
- Todas las rutas de negocio requieren `Authorization: DPoP <JWT>` y una única
  cabecera `DPoP: <proof>`; Bearer y cabeceras duplicadas se rechazan.
- JWT RS256: pública montada `JWT_PUBLIC_KEY_FILE`, `JWT_KEY_ID` y `JWT_ISSUER`
  fijos; `typ=JWT`, subject entero positivo, `aud=admin`, `role=admin`, iat no
  futuro, exp no vencido, duración 43200 s y `cnf.jkt` SHA-256.
- DPoP ES256/P-256 pública, `typ=dpop+jwt`, firma, thumbprint RFC 7638 coincidente
  con cnf.jkt; `htm` método real (HEAD no se trata como GET), `htu` origen HTTPS
  externo configurado + path original sin query/fragment, y `ath` SHA-256 del JWT.
  No se confía en Host/Forwarded. iat no futuro y antigüedad <=60 s por defecto;
  `jti` no vacío <=256 bytes. Sin nonce adicional.
- Replay atómico persistente propio en base `prometeo_catalog`,
  `public.dpop_replays(jkt,jti,expires_at)` con PK `(jkt,jti)`; no se consulta
  identidad. Tras validar criptografía se consume incluso si luego falla JSON
  o dominio. Un reintento exige proof/jti nuevos.
- Errores JSON `{ "error": "CODIGO" }`; 401 `INVALID_SESSION` /
  `INVALID_DPOP_PROOF` y `WWW-Authenticate: DPoP`; 400 `INVALID_JSON`;
  503 `DATABASE_UNAVAILABLE`; 500 `INTERNAL_ERROR`, sin secretos/SQL/excepciones.
  Respuestas `Cache-Control: no-store`.

## Lecturas

| Método y ruta | Respuesta |
|---|---|
| GET `/api/v1/catalog` | `{menus, ingredients, ingredientCategories}` |
| GET `/api/v1/catalog/menus` | `{menus}` |
| GET `/api/v1/catalog/menus/:id` | `{menu}`, 404 `MENU_NOT_FOUND` |
| GET `/health` | Sin auth; SELECT 1; 200 `{status:"ok",database:"ok"}`, o 503 |

El gateway expone `/api/v1/catalog/health` reescribiendo a `/health`; el servicio
no interpreta esa ruta pública como su probe interno.

Menú: `{id,name,hallAssignments:[{hallId,isPrimary}],categories:[...]}`.
Categoría: `{id,name,menuId,parentCategoryId,isSpecial,products,subcategories}`.
Producto: `{id,name,description,value,menuId,categoryId,isActive,ingredientIds,hallIds}`.
Ingrediente: `{id,name,description,categoryId}`. Categoría de ingredientes:
`{id,name,ingredients}`. Colecciones vacías son arrays; descripciones ausentes
son null. Producto inactivo no aparece en snapshot. Árbol/posiciones y orden
de nombres conservan la lectura fuente; snapshot consistente en una transacción.

## Comandos

Todas las rutas de la tabla llevan prefijo `/api/v1/catalog/admin`.

| Método/ruta | Cuerpo | Éxito |
|---|---|---|
| POST `/ingredient-categories` | `{name}` | 201 `{category:{id,name,ingredients:[]}}` |
| POST `/ingredients` | `{name,description?,categoryId}` | 201 `{ingredient}` |
| POST `/menus` | `{name,hallAssignments:[{hallId,isPrimary}]}` | 201 `{menu}` |
| POST `/menus/:id/categories` | `{name,parentCategoryId?,isSpecial?}` | 201 `{category}` |
| POST `/menus/:id/products` | `{name,description?,value,categoryId,ingredientIds,hallIds}` | 201 `{product}` |
| PUT `/halls/:hallId/menus` | `{primaryMenuId,secondaryMenus:[{menuId,productIds}]}` | 200 mismo objeto normalizado |
| PUT `/menus/:id/category-order` | `{parentCategoryId?,categoryIds}` | 200 `{categoryIds}` |
| PUT `/categories/:id/product-order` | `{productIds}` | 200 `{productIds}` |
| PATCH `/categories/:id` | `{name}` | 200 `{category:{id,menuId,name}}` |
| PATCH `/products/:id` | Campos completos de producto, categoría fija actual | 200 `{product}` |
| DELETE `/products/:id` | Sin cuerpo | 204, baja lógica; repetición 404 |

Nombres trim: 2..80 ingredientes/menús/categorías de ingrediente, 2..60
categorías de menú y 2..100 productos. Descripción opcional: 500 ingredientes,
1000 productos. `value` son pesos enteros no negativos <=9007199254740991,
persistidos BIGINT y emitidos como entero JSON, sin centavos ni cambio de moneda.
IDs generados por PostgreSQL integer identity; listas sin repetidos.

Errores fuente:

- 404 `MENU_NOT_FOUND`, `CATEGORY_NOT_FOUND`, `PRODUCT_NOT_FOUND`,
  `HALL_NOT_FOUND` (solo ID de salón inválido; no se comprueba existencia).
- 422 `INVALID_INGREDIENT_CATEGORY`, `INVALID_INGREDIENT`, `INVALID_MENU`,
  `INVALID_CATEGORY`, `INVALID_PARENT_CATEGORY`, `INVALID_PRODUCT`,
  `INVALID_MENU_ASSIGNMENTS`, `INVALID_CATEGORY_ORDER`, `INVALID_PRODUCT_ORDER`.
- 409 `INGREDIENT_CATEGORY_NAME_TAKEN`, `INGREDIENT_NAME_TAKEN`,
  `MENU_NAME_TAKEN`, `PRIMARY_MENU_TAKEN`.

## Reglas y consistencia

Hall IDs positivos sin FK ni validación de existencia en operación; semillas
sin asignaciones. Un primario por salón; secundarios distintos del primario y
productos activos pertenecientes al menú secundario. Producto solo se asigna
a salones donde su menú es secundario; ingredientes deben existir.
Categoría/producto del mismo menú era una **regla de aplicación D1**, no una FK
compuesta D1; aquí se mantiene validación y se refuerza además con FK PostgreSQL.
Subcategoría hereda `isSpecial` del padre de su mismo menú. PATCH de producto
no cambia categoría/menú. Reordenación exige la permutación completa de hermanos
o productos activos. DELETE no destruye histórico ni producto físicamente.

Creación, validación y reordenación son atómicas y serializadas entre instancias
del servicio mediante bloqueo asesor transaccional de base catálogo. Posiciones
se cambian en dos fases sin colisiones transitorias; error revierte todo el
comando. Timeout/saturación devuelve 503, sin reintentos implícitos.

`Idempotency-Key` no implementa deduplicación, almacenamiento ni garantía:
su envío no vuelve idempotente ningún comando. No reintentar mutaciones a ciegas
ante respuesta perdida. No hay outbox, lectura operativa de salones por HTTP ni
contrato de réplica en este incremento.

## Eventos de producto para operación

Catálogo publica eventos de producto para la proyección local de operación,
descrita en [pedidos](pedidos.md#proyección-de-catálogo-en-operación):

- Exchange `prometeo.catalog.events` (topic, durable), vhost
  `prometeo-operation-lab`, routing key `prometeo.catalog.product`.
- Cuerpo `product.upserted` con el producto y sus `hallIds` efectivos. Incluye
  `description` (máx. 500 bytes en el evento), `categoryName` (ruta con ` › `),
  `categorySpecial` e `ingredients:[{id,name}]` ordenados por id. Los eventos
  antiguos sin estos campos se aceptan con `null`, `''`, `false` y `[]`.
- Publicación best-effort después del COMMIT en alta, actualización, baja
  lógica y reasignación de menús a salones. Un fallo del broker no altera la
  respuesta HTTP.
- Bootstrap al arrancar con todos los productos, incluidos inactivos.
- Sin outbox ni reintento: la proyección se reconstruye con el siguiente
  bootstrap o evento.
