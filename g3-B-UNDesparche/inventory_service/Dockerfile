FROM python:3.12-slim

WORKDIR /app

ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1

RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    libpq-dev \
    && rm -rf /var/lib/apt/lists/*

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY . .

EXPOSE 8003

# El canal seguro (TLS/mTLS) se configura vía docker-compose montando los certs y
# pasando --ssl-* a uvicorn. Este CMD por defecto sirve la app ASGI sin TLS para
# usos sin Compose; Compose lo sobrescribe con los flags TLS.
CMD ["sh", "-c", "python manage.py migrate && exec uvicorn inventory_service.asgi:application --host 0.0.0.0 --port 8003"]
