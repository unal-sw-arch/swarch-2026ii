# Bitácora del worker de identidad

## Alcance y decisiones

Solo `services/identity/**`; sin stage/commit/push, sin migrar bases, iniciar
stack ni publicar puertos. Leídos `AGENTS.md`, `CONTRIBUTING.md`, decisión 0001,
contrato completo y formato de passwords del origen; cargadas `ub-mode` y
`orchestration`. Las verificaciones de otras aplicaciones quedan a coordinación.

## Acciones y motivos

1. Comprobar Docker disponible y resolver tags con `git ls-remote`, sin fetch
   ni cambios al repositorio: dependencias reproducibles.
2. Escribir interfaces y pruebas de comportamiento antes del núcleo: reloj y
   repositorios inyectables, firmas reales RSA/EC generadas en pruebas.
3. Compilar en Docker y observar rojo por comportamiento ausente, no error de
   compilador: ocho grupos de seguridad fallaron con stubs.
4. Implementar dominio, JWT/DPoP con jwt-cpp, scrypt OpenSSL y orquestación
   de negocio; separar SQL, frontera HTTP y pool del núcleo.
5. Añadir CTest para configuración/TLS, pool acotado y contrato HTTP.
6. Detectar por lectura de Drogon que descartaba cabeceras repetidas; incorporar
   parche mínimo comprobado al build y prueba con el parser real, sin sockets.
7. Añadir prueba NumericDate posterior a 2038: pasó sin cambios correctivos;
   el nombre local `identity-numericdate-red.log` no implica que fallara.
8. Añadir integración PostgreSQL opt-in separada: compilada pero no ejecutada
   contra DB; CTest la declara omitida explícitamente.
9. Revisar manejo de errores, ausencia de logs sensibles, TLS requerido,
   consultas parametrizadas y límites del pool/contraseñas.

## Evidencia ejecutada

Todos los builds se lanzaron desde `services/identity`.

| Comando | Resultado observado |
|---|---|
| `docker version` | Cliente/servidor 29.10.0 disponibles |
| `git ls-remote https://github.com/drogonframework/drogon.git refs/tags/v1.9.14 'refs/tags/v1.9.14^{}'` | `3aae769cc405cf5abb9d477675c6430924f02c7c` |
| `git ls-remote https://github.com/Thalhammer/jwt-cpp.git refs/tags/v0.7.1 'refs/tags/v0.7.1^{}'` | `e71e0c2d584baff06925bbb3aad683f677e4d498` |
| Primer `docker build --target test -t prometeo-identity-worker-test .` | **ROJO**, exit 8 CTest; compilación correcta; ocho grupos fallaron por núcleo ausente o scrypt falso |
| Siguiente build mismo comando | **VERDE**, 3/3 CTest; seguridad 4.18 s, configuración 0.01 s, HTTP 0.86 s |
| Build extendido NumericDate/DB | **VERDE**, 3 aprobadas y 1 integración DB **Skipped**, 3.94 s |

Logs locales íntegros: `/tmp/opencode/identity-red.log`,
`/tmp/opencode/identity-green.log`, `/tmp/opencode/identity-numericdate-red.log`.
El primer intento adicional con `--progress=plain` falló antes de build (125)
porque este host no tiene buildx y usa builder clásico; se retiró esa opción.
Esto no cuenta como rojo TDD.

El build observado usa GCC 12.2.0, OpenSSL 3.0.22, libpq/PostgreSQL cliente 15.20,
Debian bookworm, Drogon v1.9.14 y jwt-cpp v0.7.1 fijados.

## Pendientes explícitos

Pruebas PostgreSQL real, replay entre reinicios, TLS por red en tres tramos,
Flutter/gateway, validación de secretos montados por Compose y revisión de
integración del coordinador. No se instalaron herramientas globales, no se
tocaron contenedores o volúmenes ajenos y no se declara aceptación end-to-end.
No se ejecutaron herramientas opcionales crapper/dryer/mutator: no disponibles
ni aprobadas como dependencias del proyecto.

## Cierre de integración por el coordinador

El worker se interrumpió por límite de uso sin emitir `worker_done`; Orca cerró
su dispatch como fallido tras perder la terminal. El coordinador no lo marcó como
exitoso y terminó directamente la revisión.

Se reprodujo SIGSEGV mediante solicitud HTTPS real y GDB: el binder de Drogon
guardaba por referencia la lambda local de `register_routes`. Se registran
handlers temporales propietarios. Las pruebas unitarias anteriores no recorrían
ese registro real; el E2E detectó la regresión.

Tras corregirlo, `docker build -t prometeologin-identity:dev services/identity`
aprobó tres grupos CTest y omitió explícitamente DB aislada; aprobó también
arranque sin root con UID 10001 y 65532. Después pasaron 12 pruebas HTTPS externas
con cliente OpenSSL y 4 pruebas de `IdentityClient` Flutter contra NGINX y
PostgreSQL reales. No se probó dispositivo físico ni carga.
