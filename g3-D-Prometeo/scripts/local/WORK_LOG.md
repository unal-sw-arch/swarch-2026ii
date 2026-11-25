# Registro del incremento de infraestructura local

## Alcance y decisiones

- Leídos AGENTS, CONTRIBUTING, contrato completo de identidad, decisión 0001 y
  requisitos no funcionales antes de escribir código; cargadas ub-mode y
  orchestration. Sin subworkers, stage, commits, fetch, push ni despliegues.
- Sustituido Compose cloud por PostgreSQL, identidad y gateway del recorrido;
  sin tocar código ni volúmenes anteriores. Namespace `prometeologin`, único
  volumen nuevo `identity_cluster_data`, único puerto al host HTTPS8443.
- Preparación de CA/servicios/JWT/secretos fuera de Git: sin confianza automática,
  sin descubrimiento IP ni fixtures predeterminadas.
- Consulta al coordinador por UID10001 del backend frente a secretos0600 del host:
  aprobó override UID/GID host **solo en Compose de desarrollo**, imagen sin
  cambios; preparación rechaza root y limita plataforma.
- Adoptada interfaz publicada por DB: contexto raíz, Dockerfile
  `database/postgres/Dockerfile`, TLS en `/run/tls_source:ro`, datos nuevos y
  tres pares de credenciales. Backend usa su propio contexto y archivos TLS/JWT.

## Secuencia TDD y comprobaciones

1. Suite de preparación antes del script: rojo esperado por script ausente
   (2 fallos, 4 errores, 1 prueba negativa aprobada).
2. Implementación mínima: 7 pruebas verdes con OpenSSL real.
3. Pruebas NGINX antes del Dockerfile: build rojo por Dockerfile ausente.
4. Gateway real, `nginx -t` y 5 tests HTTPS/CORS/DPoP/404/logs: verdes en
   `docker build --target config-test --tag prometeologin-gateway:config-test api_gateway`.
5. Nuevos tests UID/root e inyección de salto de línea en origen: rojo
   (2 fallos, 1 error); corregida validación del origen y plataforma/runtime.
6. La prueba negativa inicial reveló creación de un fixture propio `.local/`
   para un origen inválido. Se retiraron exclusivamente sus archivos conocidos,
   verificando manifiesto y lista exacta; se corrigieron todos los casos para
   usar destinos efímeros aislados en `/tmp/opencode`. No se retiró trabajo ajeno.
7. Tests para no alterar permisos ajenos y rechazar claves expuestas: rojo
   (2 fallos); preparación ahora falla sin chmod/regeneración implícitos.
8. Tests de contrato Compose usan `docker compose --env-file <efímero>/dev.env
   config --format json` sin exponer el resultado; no levantan servicios.
9. Comprobación final: `python3 -B -m unittest discover -s scripts/local -p
   'test_*.py' -v`: **18/18 aprobadas**, incluidas cinco de Compose renderizado,
   con path de material que contiene espacios.
10. `docker build --target runtime --tag prometeologin-gateway:dev api_gateway`:
    aprobado, imagen `1fdfe22e392f`; el builder disponible es legacy y también
    ejecutó la etapa anterior con **nginx -t y 5/5 tests aprobados**.
    La etapa runtime parte de base, no de config-test: no incorpora sus claves,
    Python, certificados efímeros ni tests. Docker avisó que el builder legacy
    está deprecado; no se instalaron buildx ni herramientas.
11. Verificación requerida del código todavía presente: `npm run cloud:typecheck`
    aprobado, `npm test` **13/13 aprobado**, `flutter analyze` sin problemas en
    ambos clientes y `flutter test` **39/39 aprobado en cada uno**.
    El test operativo de desconexión imprimió su excepción offline esperada y
    terminó aprobado; son snapshots del checkout compartido, no aceptación LAN.
12. `git diff --check` aprobado; revisadas rutas propias, sin alterar archivos de
    otros workers. El coordinador ya añadió `.local/`, `__pycache__/` y `*.pyc`
    al ignore; no se modificó `.gitignore` desde este worker.

No se ejecutaron herramientas opcionales crapper/dryer/mutator: no están
incorporadas ni aprobadas para este proyecto. Los puntos 1-12 acreditan
preparación y pruebas aisladas, no la aceptación funcional del recorrido.

## Cierre del incremento de login

## Cierre del incremento de login

13. El coordinador añadió `scripts/local/run_flutter.sh` para que el arranque del
    cliente no repita URL ni material de CA a mano. Verificación ejecutada:
    `bash -n` aprobado; `--dry-run` imprime la orden con `admin` y `operational`,
    oculta la CA y avisa en web; sin `.local` sale con código 1 y el comando de
    preparación; cliente desconocido sale con 1 y sin argumentos con 2; un
    `PUBLIC_API_ORIGIN` http se rechaza. Con un `flutter` sustituto en `PATH` se
    comprobó el flujo completo contra el servidor real: `/health` respondió,
    directorio `apps/admin_client` y define de origen y CA correctos.
    La interfaz quedó cubierta por `test_run_flutter.py` (9 pruebas) y la suite
    de `scripts/local` aprobó 28/28.
14. Entorno propio generado con `--host 192.168.0.41` y arrancado con Compose;
    `/health` devolvió `{"database":"ok","status":"ok"}` y las 4 pruebas reales
    de `device_auth` (login, restauración, logout y rechazo de rol cruzado)
    aprobaron contra NGINX → Drogon → PostgreSQL por HTTPS.
15. Las pruebas reales del punto 14 usan el mismo `IdentityClient` que los
    clientes Flutter, pero no automatizan pulsar el formulario: la comprobación
    visual del login en la ventana nativa queda manual.

## Pendiente de integración

- Elegir IP/DNS y orígenes web reales del usuario; preparar `.local/` definitivo.
- Mantener `.local/` ignorado por Git (ya incorporado por el coordinador).
- Autorizar arranque únicamente de este namespace y volumen nuevo; verificar
  TLS gateway→identidad→PostgreSQL, healthcheck y login DPoP de ambos clientes.
- Verificar confianza manual CA en dispositivos y navegador; no modificar sus
  truststores desde scripts.
- Consolidar integración y resultados de los otros workers; las verificaciones
  generales ejecutadas aquí ya se distinguen de la aceptación funcional.

El punto 14 del cierre completó el arranque, el healthcheck y el login DPoP de
ambos clientes con el volumen nuevo. La confianza de la CA en otros dispositivos
o navegadores y la comprobación visual del formulario siguen manuales.
