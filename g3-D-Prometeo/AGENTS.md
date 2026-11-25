# Reglas para asistentes de código

## Fuente de verdad y alcance

- Respeta `CONTRIBUTING.md`, `docs/requisitos/` y las decisiones de `docs/arquitectura/decisiones/`.
- La arquitectura objetivo aprobada es la de `diagrams/Components-and-connectors-view.png`: clientes Flutter, gateway NGINX, servicios locales C++/Drogon, PostgreSQL por dominio, MongoDB, RabbitMQ y WSS; Cloudflare exclusivamente para copias.
- La regla anterior de backend exclusivo `apps/cloud_api` queda sustituida. El código existente no significa que el objetivo esté implementado.
- El reemplazo es completo, sin obligación de conservar ejecutable el backend anterior ni diseñar convivencia progresiva. Esto no autoriza eliminar código, ejecutar migraciones o perder datos fuera del incremento aprobado.
- Conserva en lo posible las tablas existentes y prepara su separación por servicio; el reparto físico y las transformaciones requieren aprobación.
- No recrees `source/backend`, SQLite local, mDNS, mTLS ni emparejamiento QR sin autorización específica.

## Coordinación y decisiones

- Comunícate con el usuario en español. Explica alcance, motivos y cómo verificar cada propuesta.
- Antes de cada incremento presenta archivos previstos, aceptación y división en commits; espera aprobación para implementar.
- No conviertas una ambigüedad en una decisión: pregunta al usuario; lo no confirmado permanece propuesto.
- Usa workers de OpenCode mediante Orca cuando se solicite esa coordinación; no los sustituyas por subagentes internos.
- Cada encargo delimita objetivo, contexto, archivos permitidos, restricciones, dependencias y evidencia de finalización.
- Los workers consultan al coordinador por Orca; este traslada al usuario lo no resuelto. Usa mensajes y notificaciones, nunca instrucciones escritas en terminales ajenas ni bucles de sondeo.
- Revisa resultados y cambios antes de integrarlos; silencio o timeout no prueban finalización.
- No publiques, despliegues, hagas push ni ejecutes operaciones destructivas sin autorización explícita. No incluyas ni reviertas trabajo ajeno.
- Usa worktrees separados si las implementaciones pueden interferirse; separa también puertos, bases, volúmenes y servicios. Los archivos sin commit no se trasladan automáticamente.

## Código y contratos

- Antes de escribir, modificar, refactorizar o corregir código en este proyecto, carga la skill `ub-mode` y aplica sus principios; esta regla también alcanza a los workers. Si la skill no está disponible, informa el bloqueo antes de cambiar código.
- La skill no autoriza push, limpieza de worktrees, borrados, instalación de herramientas ni decisiones funcionales pendientes. Sus herramientas auxiliares y umbrales requieren comprobar compatibilidad y acordar su incorporación; no declares verificaciones aprobadas sin ejecutarlas.
- Ubica comportamiento en la feature y servicio propietarios, con un `README.md` de alcance y puntos de entrada.
- Separa transporte, reglas de negocio, persistencia y presentación. Mantén archivos de responsabilidad acotada y funciones de propósito único; evita anidamiento y complejidad innecesarios.
- Al superar unas 500–700 líneas evalúa una separación por responsabilidad, no una división artificial. Revisa también funciones difíciles de comprender aunque el archivo sea corto.
- Mantén nombres públicos de API y comportamiento observable durante refactors; identifica y acuerda los cambios exigidos por nuevos requisitos.
- Acuerda contratos HTTP, eventos, autenticación, consistencia, fallos y restauración antes de implementarlos. Los asuntos aplazados no están aprobados por defecto.
- Para D1 crea migraciones acumulativas nuevas; nunca edites una migración ya desplegada.

## Entrega

- Actualiza README, requisitos, trazabilidad y decisiones cuando corresponda. Cada requisito lleva identificador, descripción, prioridad, estado y aceptación verificable.
- Antes de entregar ejecuta `npm run cloud:typecheck`, `npm test`, `flutter analyze` y `flutter test` en ambos clientes mientras ese código permanezca; añade verificaciones para los componentes nuevos.
- Distingue pruebas aprobadas, fallidas y no ejecutadas, incluidos bloqueos de herramientas o dependencias.
- Usa la skill `git-conventional_commit` para commits pequeños y de un propósito, con pruebas y documentación aplicables. Revisa y añade rutas explícitas, no `git add .`.
- Solo crea commits del incremento aprobado; reporta hashes, propósito y verificaciones. No hagas squash, amend ni reescribas historial sin autorización.
