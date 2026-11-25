# Documentación

- [Requisitos](requisitos/README.md): alcance funcional aprobado y asuntos pendientes.
- [Arquitectura](arquitectura/README.md): arquitectura objetivo aprobada, responsabilidades y conectores.
- [Datos](arquitectura/datos.md): preservación de información, propuesta de distribución por dominio y copias.
- [Tiempo real](arquitectura/tiempo_real.md): comunicación con clientes y eventos entre servicios.
- [Decisiones](arquitectura/decisiones/README.md): decisiones explícitas y límites de lo aprobado.
- [Contratos](contratos/README.md): interfaces acordadas para los recorridos implementados.
- [Desarrollo](development/adding-a-feature.md) y [verificación](development/testing.md): organización y comprobaciones.

## Estado de la documentación

La arquitectura objetivo sustituye completamente el backend anterior. Login y catálogo administrativo están implementados y probados, incluido E2E de transporte Flutter headless contra NGINX/Drogon/PostgreSQL reales; no acredita renderizado UI/web ni almacenamiento seguro físico. Operación, reportes, tiempo real, eventos y copias siguen pendientes.
El estado de ejecución se acredita mediante pruebas, no por la aprobación del objetivo.
El código que todavía existe sirve para identificar datos y comportamientos de origen, no para redefinir el objetivo.
No se propone mantener un backend anterior ejecutable ni una convivencia progresiva.

`arquitectura/` reemplaza la documentación anterior de `architecture/`; no se mantienen dos arquitecturas normativas.
El historial de documentos queda en Git, no en copias de respaldo dentro de `docs/`.
Los README cercanos al código que aún describan componentes anteriores no son una especificación del nuevo backend.
