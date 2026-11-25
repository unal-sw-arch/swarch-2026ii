# Scripts

- [local](local/README.md): preparación explícita de certificados y secretos del nuevo entorno, sin instalar confianza ni descubrir direcciones.
- [tests](tests/README.md): aceptación HTTPS del login contra gateway, identidad y PostgreSQL reales.
- `catalog/`: importadores del backend de origen; todavía no migrados a la arquitectura nueva y no deben ejecutarse contra ella.

Los scripts fallan de forma explícita si falta configuración. No deben usar datos,
puertos o recursos remotos de otro entorno por omisión ni guardar secretos en Git.
