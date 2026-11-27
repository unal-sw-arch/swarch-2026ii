# Documentación

- [Requisitos](requisitos/README.md): alcance funcional aprobado y asuntos pendientes.
- [Arquitectura](arquitectura/README.md): arquitectura objetivo aprobada, responsabilidades y conectores.
- [Datos](arquitectura/datos.md): preservación de información, propuesta de distribución por dominio y copias.
- [Tiempo real](arquitectura/tiempo_real.md): comunicación con clientes y eventos entre servicios.
- [Decisiones](arquitectura/decisiones/README.md): decisiones explícitas y límites de lo aprobado.
- [Contratos](contratos/README.md): interfaces acordadas para los recorridos implementados.
- [Desarrollo](development/adding-a-feature.md) y [verificación](development/testing.md): organización y comprobaciones.

## Estado de la documentación

La arquitectura objetivo sustituye completamente el backend anterior. Su núcleo
está implementado: identidad, catálogo administrativo, operación con pedidos,
cuentas, cobros e historial, reportes sobre MongoDB, tiempo real WSS, eventos
AMQP entre servicios, gateway, descubrimiento LAN y ambos clientes Flutter. Hay
E2E de transporte y UI Linux renderizada; no acredita UI web, keystore físico ni
aceptación en Android físico.
Siguen pendientes el sincronizador y las copias horarias a Cloudflare, el TLS
interno de MongoDB, el reintento de eventos perdidos, multi-instancia y la
restauración de copias.
El estado de ejecución se acredita mediante pruebas, no por la aprobación del objetivo.
El código que todavía existe sirve para identificar datos y comportamientos de origen, no para redefinir el objetivo.
No se propone mantener un backend anterior ejecutable ni una convivencia progresiva.

`arquitectura/` reemplaza la documentación anterior de `architecture/`; no se mantienen dos arquitecturas normativas.
El historial de documentos queda en Git, no en copias de respaldo dentro de `docs/`.
Los README cercanos al código que aún describan componentes anteriores no son una especificación del nuevo backend.
