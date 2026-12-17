# Contenedor del arnés de aceptación P1. No contiene secretos: la CA y las
# credenciales se montan read-only en tiempo de ejecución y pertenecen al UID
# del operador, que también ejecuta el contenedor.
FROM python:3.11-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

RUN useradd --uid 10001 --user-group --create-home \
        --shell /usr/sbin/nologin prometeo

WORKDIR /harness
COPY requirements.txt /harness/requirements.txt
RUN pip install --no-cache-dir --requirement /harness/requirements.txt
COPY . /harness/

USER prometeo
ENTRYPOINT ["python3", "-B", "-m", "unittest"]
