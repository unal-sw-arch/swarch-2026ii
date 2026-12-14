# Añadir una funcionalidad

## Punto de partida

Consulta los [requisitos](../requisitos/README.md), la [arquitectura objetivo](../arquitectura/README.md) y sus [decisiones](../arquitectura/decisiones/README.md).
El objetivo aprobado es un reemplazo completo por servicios locales; su implementación sigue pendiente.
El código anterior no define la arquitectura futura ni debe preservarse como backend ejecutable o como etapa de convivencia.

Este documento no crea una estructura física de servicios ni comandos de construcción todavía no acordados.
Tampoco autoriza ejecutar el reemplazo, migrar datos o desplegar componentes.

## Organización

1. Identifica la aplicación o el servicio propietario del comportamiento y comprueba que la responsabilidad está aprobada.
2. Crea o amplía la feature correspondiente y documenta su alcance y puntos de entrada en su `README.md`.
3. Mantén separados transporte, persistencia, reglas de negocio y UI; NGINX no contiene lógica de negocio.
4. Usa nombres `snake_case`, funciones de foco único y archivos de responsabilidad acotada; no dividas por una cifra arbitraria.
5. Limita los coordinadores de UI a estado y composición; separa flujos, diálogos y widgets de responsabilidad propia.
6. No cruces imports entre clientes Flutter, salvo la dependencia explícita del administrativo a la vista operativa.
7. No recrees `source/backend`, SQLite local, mDNS, mTLS ni emparejamiento QR sin aprobación específica.

## Contratos y datos

Durante un refactor conserva los nombres públicos y el comportamiento observable.
Si un requisito nuevo los cambia, identifica la aprobación y acuerda el contrato antes de modificar productores y consumidores.
La aprobación de roles mesero/admin o pagos mixtos no decide por sí misma sus identificadores ni esquemas técnicos.

El [mapa de datos](../arquitectura/datos.md) es una propuesta de distribución por dominio.
No implementes ese reparto como si estuviera aprobado ni interpretes la conservación de tablas como autorización para perder datos.
Si cambia D1, añade una migración nueva: no edites una ya desplegada.

El catálogo llega a operación por eventos, no mediante una llamada directa entre ambos servicios.
Antes de implementar integración o tiempo real, acuerda contratos, recursos y autorización.
Los mecanismos de consistencia y fallos están aplazados; no introduzcas outbox, idempotencia o recuperación como decisiones implícitas.
Evalúa actualizaciones acotadas y caché por recurso sin convertir el protocolo anterior en contrato obligatorio.

## Entrega

- Actualiza los requisitos, decisiones y README de las features cuando cambie su responsabilidad.
- Añade o actualiza pruebas cerca del comportamiento modificado.
- Ejecuta las [verificaciones aplicables](testing.md) y distingue comprobaciones realizadas de propuestas pendientes.
- No afirmes que existen servicios o garantías que solo estén documentados como objetivo.
