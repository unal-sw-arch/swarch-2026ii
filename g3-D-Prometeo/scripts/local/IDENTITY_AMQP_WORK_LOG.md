# P2b-1 — topología y provisión de laboratorio

## 2026-11-25 — task_88665e1efe04

### Alcance y acciones

- Leídos AGENTS/CONTRIBUTING, plan de reanudación, contrato de identidad,
  ADR 0004/0006, provisión P1 y pruebas de provisión/Compose; cargadas
  `ub-mode` y `orchestration`.
- Consultado al coordinador porque `service_definitions.json` no existía y
  faltaba concretar colas, routing, ACL y archivo de credenciales.
  Su respuesta `msg_b4390b661d2e` confirmó la propuesta de laboratorio.
- Escrito primero un test que falló por ausencia del módulo, seguido de una
  implementación inicial. Se detectaron reemplazos concurrentes de las tres
  rutas nuevas y se pausaron las escrituras para no sobrescribir trabajo ajeno.
  El test actual tiene mtime `2026-11-25 14:54:55 -0500`; provisión y JSON,
  `14:55:54 -0500`. No se identificó al otro escritor ni se iniciaron helpers.
- El coordinador autorizó conservar, revisar y probar la versión actual
  (`msg_b3e6ef8a47e3`, ratificada en `msg_45976b85038b`). Se conserva como
  **trabajo concurrente, sin atribución de autoría exclusiva**; desde esa
  autorización no se modificaron los tres archivos.
- Verificada la red `messaging` ya existente. Compose sigue montando solo
  `definitions.json` de P1; no se modifica esa topología. El nuevo JSON
  independiente se importa explícitamente por el provisionador.

### Estado revisado

`infrastructure/rabbitmq/service_definitions.json` declara únicamente el
vhost `prometeo-p2b-lab`, request direct, reply topic, dos colas durables,
binding request `prometeo.p2b.session.query` y reply
`prometeo.p2b.session.#`. No incluye usuarios ni secretos.

`provision_identity_amqp.py` exige `--credentials-file` regular, no simbólico,
0600, con exactamente `PROMETEO_P2B_CLIENT_USER/PASSWORD` y
`PROMETEO_P2B_WORKER_USER/PASSWORD`. Valida nombres fijos y secretos distintos
hexadecimales de 32 caracteres. Los envía al contenedor solo por stdin;
no reproduce stdout/stderr del broker en errores. No genera credenciales,
no reutiliza las de P1 y rechaza material incompleto antes de llamar a Docker.

La importación también llega por stdin, se escribe a un temporal privado
del contenedor y se importa con `rabbitmqctl import_definitions`; se elimina
solo ese temporal. Esto evita asumir soporte de `-` como entrada estándar.
La convergencia repite la importación aditiva, sincroniza contraseña solo ante
fallo de autenticación código 70 y ping posterior correcto, vacía tags y
aplica ACL acotadas. No elimina guest ni modifica usuarios/vhosts P1.
Dry-run es offline; códigos 0/2/4. Las regex son equivalentes a la propuesta
confirmada, aunque factorizadas. Consumidor identidad limitado a una instancia
según propuesta del coordinador; este incremento no implementa consumidores.

### Verificación ejecutada

Todos los siguientes comandos finalizaron con **exit 0**:

| Comando | Resultado |
|---|---|
| `python3 -B scripts/local/test_provision_identity_amqp.py` | 13/13; apply dos veces, dry-run sin broker, topología, ACL, credenciales, tags, stdin y errores |
| `python3 -B -m unittest discover -s scripts/local -p 'test_provision_rabbitmq.py'` | 24 aprobados, 1 integración omitida sin opt-in |
| `python3 -B scripts/local/test_compose.py` | 23/23; renderiza configuración, no levanta servicios |
| `npm run cloud:typecheck` | Aprobado |
| `npm test` | 13/13 |
| `flutter analyze --no-pub` en ambos clientes | Sin incidencias |
| `flutter test --no-pub` en administrativo / operativo | 47/47 y 39/39 |
| `git diff --check` | Sin errores |

Operativo imprime la excepción offline esperada de un test y termina aprobado.
La corrida intermedia contra archivos concurrentes incompatibles falló
(6/13), antes de la autorización de conservar la versión actual; no se presenta
como resultado final. Las pruebas actuales usan runner falso y secretos
efímeros de fixture, no credenciales ni usuarios reales.

### Límites y continuación

No se ejecutó provisión contra broker real ni se comprobó su disponibilidad:
no hubo opt-in ni autorización para reutilizar recursos conservados.
Creación efectiva de usuarios/ACL/topología e idempotencia en RabbitMQ real
siguen pendientes de aceptación en un proyecto nuevo aislado con credenciales
propias. Los tests verifican el contrato esperado mediante simulación, no
compatibilidad real de `rabbitmqctl` ni garantías de entrega.

Sin instalaciones, arranques, limpieza, commits, staging ni push. Se preservó
el cambio ajeno en `docs/desarrollo/incrementos_tiempo_real_operacion.md`.
No se ejecutaron crapper/dryer/mutator: no se acordó incorporación ni
compatibilidad. Este incremento no modifica identidad, catálogo, realtime
ni recursos de P1; no acredita sesiones AMQP completas, WSS, posesión,
propagación de logout, outbox ni entrega garantizada.
