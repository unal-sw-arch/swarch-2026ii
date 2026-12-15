# Throttling de suscripciones

Este detalle complementa los diagramas generales del [README](../../README.md).
El control se aplica únicamente a `POST /events/{id}/subscribe/` y usa un
contador global en la memoria del único proceso Gateway del laboratorio.

## Vista C&C

```mermaid
flowchart LR
    Web[Cliente web] -->|POST subscribe| Gateway[API Gateway]
    Mobile[Cliente móvil] -->|POST subscribe| Gateway
    Gateway --> Limiter{Subscription Rate Limiter<br/>15 en cualquier segundo móvil}
    Limiter -->|admitida| Events[Events]
    Limiter -->|exceso: 429 + Retry-After| Web
    Limiter -->|exceso: 429 + Retry-After| Mobile
    Events -->|persistir| DB[(EventsDB)]
    Events -->|confirmación| Queue[[RabbitMQ]]
    Gateway -->|GET /events/ sin límite| Events
```

La respuesta `429` se produce antes de llamar a Events, por lo que el rechazo
no llega a PostgreSQL ni a RabbitMQ. No se añade un servicio o conector externo.

## Vista de descomposición

```mermaid
flowchart TB
    subgraph Presentation[Presentation Subsystem]
        Web[Web Client App]
        Mobile[Mobile Client App]
    end
    subgraph GatewaySubsystem[API & Gateway Subsystem]
        Limiter[Subscription Rate Limiter]
        Routing[API Routing & Auth Middleware]
    end
    subgraph EventSubsystem[Event Management Subsystem]
        Lifecycle[Event Lifecycle Engine]
    end
    Web --> Limiter
    Mobile --> Limiter
    Limiter -->|admitida| Routing
    Routing --> Lifecycle
```

El limitador es un módulo de infraestructura del Gateway. El ciclo de vida y
las reglas de suscripción continúan en Events.

## Vista de capas

```mermaid
flowchart TB
    Presentation[Presentation Layer: web y móvil]
    Gateway[API & Gateway Layer: Subscription Rate Limiter y enrutamiento]
    Core[Core Business Logic Layer: Events y EventsDB]
    Support[Support & Integration Layer: RabbitMQ y Notifications]
    Presentation --> Gateway --> Core --> Support
```

Los clientes muestran el `429` y el tiempo de espera. El Gateway controla la
demanda y Events conserva la validación y la persistencia.

## Vista de despliegue

```mermaid
flowchart LR
    Client[Clientes web y móvil]
    subgraph Host[Equipo local: Docker Compose]
        Gateway[Contenedor gateway:8000<br/>1 proceso + contador en memoria]
        Events[Contenedor events:8002]
        DB[(Contenedor db:5432)]
        Queue[[Contenedor rabbitmq:5672]]
        Notifications[Contenedor notifications]
    end
    Client --> Gateway --> Events
    Events --> DB
    Events --> Queue --> Notifications
```

No se crea un contenedor para el limitador. Reiniciar el Gateway vacía el
contador. Si se ejecutaran varias réplicas o procesos, sería necesario un
almacén compartido para mantener el límite global.

> **Nota.** Estos diagramas simplifican el camino hacia Events para centrarse en
> el throttling. En la topología actual el Gateway no alcanza Events
> directamente: envía a `events-lb` (HAProxy), que reparte entre dos instancias
> por un canal mTLS. El `429` se sigue produciendo en el Gateway antes de invocar
> al balanceador. El detalle está en la [guía de Load Balancer](load-balancer.md).

## Validación del escenario

1. Levantar la pila con un evento publicado y `EMAIL_DRY_RUN=true` en
   Notifications. Mantener `NOTIFICATIONS_ENABLED=true` en Events para observar
   la publicación en RabbitMQ sin enviar correos reales.
2. Ejecutar el plan Apache JMeter `gateway/tests/subscriptions-load.jmx` en modo
   no gráfico. Desde la raíz del repositorio, por ejemplo:

   ```sh
   jmeter -n -t gateway/tests/subscriptions-load.jmx \
     -JHOST=localhost -JPORT=8000 -JPROTOCOL=http -JEVENT_ID=1 \
     -l docs/performance/jmeter-results-2026-12-07.jtl
   ```

   El plan configura 30 usuarios virtuales concurrentes por 30 segundos con
   temporizador de 950 ms por usuario. La tasa observada también depende de
   las latencias. Un usuario consulta `GET /events/` en paralelo. Para el
   informe HTML, use una carpeta de salida nueva:
   ```sh
   jmeter -g docs/performance/jmeter-results-2026-12-07.jtl -o docs/performance/jmeter-html-report-2026-12-07
   ```

3. Guardar el JTL y el informe HTML de JMeter, además de los logs de `gateway`, `events`, `db`, `rabbitmq`
   y `notifications_service`. Observar la profundidad de la cola en RabbitMQ.
4. Comprobar que ninguna ventana móvil de un segundo supera 15 admisiones,
   que el p95 admitido es ≤ 1 s, el p95 de 429 es ≤ 250 ms, los `GET` siguen
   respondiendo y no hay errores inesperados ni iteraciones perdidas.
5. Contrastar el número de respuestas `201` con las suscripciones creadas y
   las confirmaciones publicadas. Los `429` deben carecer de ambos efectos.

El plan JMeter guarda las muestras en JTL. Separar las respuestas `201` y
`429` por `responseCode` para calcular sus p95, ya que son resultados esperados
con duraciones distintas. Generar el informe HTML con `jmeter -g resultados.jtl
-o reporte-html` en una carpeta de salida nueva.

Los resultados de la ejecución JMeter aislada del 2026-12-07 están en
[Evidencia del escenario de throttling](evidence-2026-12-07.md).


