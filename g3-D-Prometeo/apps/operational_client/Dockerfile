# Build web del cliente operativo (Flutter) servido por nginx.
#
# Flutter compila a HTML/JS/CSS/WASM estáticos; no es un servidor Node. Por eso
# usamos un multi-stage: un stage con el SDK de Flutter compila el build web y
# un stage ligero de nginx sirve los archivos resultantes.
#
# La URL del backend se fija en tiempo de compilación con --dart-define, por lo
# que se pasa como build arg (una imagen = un entorno de API).
# Contexto requerido: apps/ (incluye el paquete compartido device_auth).

# ---------- Stage 1: build ----------
FROM debian:bookworm-slim AS build

ARG FLUTTER_VERSION=3.44.7
# URL del backend que el NAVEGADOR del usuario debe alcanzar (no la red interna
# de Docker). Debe coincidir con PUBLIC_API_ORIGIN del gateway local.
ARG RESTAURANT_API_URL=https://localhost:8443

ENV DEBIAN_FRONTEND=noninteractive \
    FLUTTER_HOME=/opt/flutter \
    PATH=/opt/flutter/bin:/opt/flutter/bin/cache/dart-sdk/bin:$PATH

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        git curl unzip xz-utils ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# Instalar una versión fija de Flutter desde el canal estable.
RUN git clone --depth 1 --branch "${FLUTTER_VERSION}" \
        https://github.com/flutter/flutter.git "${FLUTTER_HOME}" \
    && git config --global --add safe.directory "${FLUTTER_HOME}" \
    && flutter --version \
    && flutter config --no-analytics \
    && flutter precache --web

WORKDIR /workspace
COPY operational_client ./operational_client
COPY packages/device_auth ./packages/device_auth
WORKDIR /workspace/operational_client

RUN flutter pub get \
    && flutter build web --release \
        --dart-define=RESTAURANT_API_URL="${RESTAURANT_API_URL}"

# ---------- Stage 2: serve ----------
FROM nginx:1.27-alpine AS serve

COPY operational_client/nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /workspace/operational_client/build/web /usr/share/nginx/html

EXPOSE 80
CMD ["nginx", "-g", "daemon off;"]
