# Integración del recorrido de identidad

`test_identity_e2e.py` ejercita HTTPS → NGINX → Drogon → PostgreSQL reales.
Se requiere un entorno nuevo de desarrollo con las fixtures aprobadas, Python
estándar y OpenSSL. No inicia, destruye ni limpia infraestructura.

```sh
PROMETEO_IDENTITY_E2E=1 \
IDENTITY_TEST_ORIGIN=https://localhost:18443 \
IDENTITY_TEST_CA=/ruta/privada/ca/ca.crt \
IDENTITY_TEST_JWT_PRIVATE_KEY=/ruta/privada/jwt/private.pem \
python3 -B -m unittest discover -s scripts/tests -p 'test_identity_e2e.py' -v
```

La clave del emisor es exclusivamente la del entorno de prueba: permite crear
tokens firmados expirados o de emisor/destinatario incorrectos para comprobar
rechazo. Nunca usar claves de producción.

Las claves P-256 de instalaciones simuladas se generan temporalmente con
OpenSSL; las firmas y la verificación RS256 también usan OpenSSL. El auxiliar
solo adapta la representación ASN.1 de firmas a JWS y construye solicitudes.
No sustituye las pruebas del almacenamiento seguro ni una ejecución Flutter en
un dispositivo físico distinto.
