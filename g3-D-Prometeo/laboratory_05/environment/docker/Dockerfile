# Imagen de herramientas del Lab 5 (P3): ejecuta start_stack.sh y los scripts de
# laboratory_05 sin instalar Python, OpenSSL ni Docker Compose en el servidor.
#
# Contiene la CLI de Docker (imagen oficial), el plugin Compose (binario oficial
# docker/compose-bin), Python 3, OpenSSL, git y bash. No contiene código del
# proyecto: el repositorio se monta en la misma ruta que tiene en el host (ver
# ../lab05-docker.sh), porque Compose resuelve los bind mounts del stack en el
# host a través del socket de Docker.
ARG DOCKER_CLI_IMAGE=docker:29-cli
ARG COMPOSE_BIN_IMAGE=docker/compose-bin:latest

FROM ${COMPOSE_BIN_IMAGE} AS compose

FROM ${DOCKER_CLI_IMAGE}
COPY --from=compose /docker-compose /usr/local/libexec/docker/cli-plugins/docker-compose

RUN apk add --no-cache bash coreutils git openssl python3 \
    && docker compose version \
    && python3 --version \
    && openssl version

ENV PYTHONDONTWRITEBYTECODE=1 \
    HOME=/tmp \
    GIT_CONFIG_COUNT=1 \
    GIT_CONFIG_KEY_0=safe.directory \
    GIT_CONFIG_VALUE_0=*

LABEL org.opencontainers.image.title="prometeo-lab05-tools" \
      org.opencontainers.image.description="Herramientas del Lab 5 de Prometeo (stack, datos, respaldo, monitoreo)"

CMD ["bash"]
