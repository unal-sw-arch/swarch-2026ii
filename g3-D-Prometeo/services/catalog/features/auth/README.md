# Seguridad de catálogo

`security.cpp` valida localmente JWT RS256 con clave **pública** montada,
issuer/kid fijos, perfil de identidad (12 h), `aud=admin`, `role=admin` y
`cnf.jkt`. No consulta identidad, no firma tokens y no acepta Bearer.

DPoP ES256 valida JWK pública P-256, firma, typ, htm, htu externo, ath,
iat y thumbprint RFC 7638. `HttpController` consume después la prueba en
`public.dpop_replays` de la base catálogo, con unicidad atómica `(jkt,jti)`.
El registro no depende de memoria del proceso. Un error posterior de negocio
consume igualmente la prueba; un reintento requiere nueva prueba y nuevo jti.

Las primitivas y el parche de cabeceras conservan el perfil fijado en identidad;
esta es una copia independiente, no una dependencia del servicio identidad.
