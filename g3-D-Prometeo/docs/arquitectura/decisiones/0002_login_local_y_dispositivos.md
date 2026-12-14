# 0002 — Login local y prueba de posesión por instalación

## Estado

Aprobada por el usuario para el primer incremento funcional, implementado y
verificado con los límites de [pruebas](../../development/testing.md#resultado-del-incremento-funcional-de-login). El [contrato](../../contratos/identidad.md)
centraliza rutas, cabeceras y formatos para evitar definiciones contradictorias.

## Decisiones confirmadas

- Un servidor PostgreSQL con tres bases separadas, para identidad, catálogo y operación.
- Base nueva de desarrollo; no importar ni borrar los datos anteriores en este incremento.
- Identidad local con C++/Drogon y gateway NGINX en `api_gateway/`, fuera de `services/`.
- JWT de acceso firmado con RS256 y validez fija de 12 horas, sin renovación silenciosa.
- Validación criptográfica local; no introspección remota obligatoria por solicitud.
- Varios dispositivos simultáneos por cuenta, con credenciales de acceso independientes.
- Solo administrador en el cliente administrativo y solo mesero en el operativo.
- Clave privada por instalación y prueba de posesión para impedir reutilizar solamente un JWT copiado; DPoP es el mecanismo del primer recorrido.
- Sin pantalla ni endpoint de registro del primer administrador.
- Conservar la apariencia de los logins; no rehacer la UI de los demás módulos.
- Entorno accesible en la misma red local mediante HTTPS y dirección explícita.
- Descubrimiento automático de dirección fuera del alcance; no introducir mDNS, QR ni mTLS.
- Usuarios de prueba solicitados: `admin`/`admin`, administrativo, y `daguilastro`/`1234567890@Bc`, operativo. Solo con opt-in de desarrollo.
- Cargar `ub-mode` antes de cambiar código, tanto coordinador como workers; las restricciones del proyecto prevalecen.

## Diseño del recorrido

Identidad verifica las credenciales contra su PostgreSQL y el rol contra el cliente
solicitado. El JWT acredita emisor, destinatario, usuario, rol y expiración, y liga
el acceso a la huella de la clave pública de instalación.

Flutter guarda token y clave de forma protegida. Al restaurar sesión demuestra
posesión de esa clave; ni un identificador de dispositivo ni decodificar el JWT
constituyen prueba suficiente.

Las pruebas de solicitud usan ES256/P-256; esto no cambia RS256 como algoritmo del
JWT de acceso. Método, URL, antigüedad, firma, hash de token y replay se comprueban
según el perfil explícito del contrato. El replay de identidad se registra en su
PostgreSQL con unicidad atómica.

NGINX verifica TLS hacia identidad; identidad verifica TLS hacia PostgreSQL.
El entorno de desarrollo genera CA, certificados y secretos locales fuera de Git.
La confianza de la CA en otros dispositivos se instala manualmente; nunca se
aceptan todos los certificados desde Flutter.

## Consecuencias y límites

- DPoP protege ante copia del token sin su clave, no ante control del dispositivo o robo conjunto de token y clave.
- Logout elimina token y clave del cliente. Este primer recorrido no demuestra revocación global anticipada; la futura gestión de cuentas debe resolver esa política.
- Las credenciales de prueba no son seguras para producción ni redes no confiables.
- No se habilita registro público ni administración de cuentas todavía.
- Las bases de catálogo y operación no reciben esquemas de negocio inventados.
- El login no hace funcionar catálogo, salones, pedidos, dashboard ni tiempo real aún no implementados.
- JWT, DPoP y sus algoritmos usan bibliotecas criptográficas; no se desarrollan primitivas propias.
- Los valores técnicos configurables de la prueba no son umbrales de disponibilidad o rendimiento aprobados.

## Verificación prevista

Se probarán ambos roles y su rechazo en el otro cliente; expiración a las 12 horas;
restauración; token copiado sin clave; clave diferente; proof alterada, repetida,
antigua o de otra ruta/método; separación de bases y HTTPS verificado.
Los resultados deben incluir comandos y distinguir ejecución real de pruebas
simuladas. La ejecución desde un dispositivo físico distinto no se presume por
pasar pruebas dentro del servidor.
