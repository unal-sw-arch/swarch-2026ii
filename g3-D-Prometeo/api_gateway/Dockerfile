FROM nginx:1.28-alpine AS base
COPY nginx.conf /etc/nginx/nginx.conf
COPY default.conf.template /etc/nginx/templates/default.conf.template
ENV NGINX_ENVSUBST_FILTER=^PUBLIC_API_AUTHORITY$

# Verificación aislada en build: no hay backend falso ni puertos publicados.
FROM base AS config-test
RUN apk add --no-cache openssl python3
COPY tests/test_gateway.py /tests/test_gateway.py
RUN mkdir -p /run/tls /etc/nginx/cors \
    && openssl req -x509 -newkey rsa:2048 -nodes -days 1 \
       -keyout /run/tls/gateway.key -out /run/tls/gateway.crt \
       -subj /CN=localhost -addext subjectAltName=DNS:localhost 2>/dev/null \
    && cp /run/tls/gateway.crt /run/tls/ca.crt \
    && printf '%s\n' '"https://web.test:9443" "https://web.test:9443";' > /etc/nginx/cors/origins.conf \
    && printf '\n127.0.0.1 identity catalog\n' >> /etc/hosts \
    && PUBLIC_API_AUTHORITY=localhost:8443 /docker-entrypoint.d/20-envsubst-on-templates.sh \
    && python3 /tests/test_gateway.py

FROM base AS runtime
RUN ln -s /dev/stdout /var/log/nginx/safe_access.log
