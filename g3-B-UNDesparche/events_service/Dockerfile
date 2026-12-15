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

EXPOSE 8002

# Compose passes TLS/mTLS options to Gunicorn for both Events replicas.
# This default keeps local development on plain HTTP; Compose runs migrations separately.
CMD ["sh", "-c", "exec gunicorn events_service.wsgi:application --bind 0.0.0.0:8002 --workers \"${EVENTS_GUNICORN_WORKERS:-2}\" --worker-class \"${EVENTS_GUNICORN_WORKER_CLASS:-gthread}\" --threads \"${EVENTS_GUNICORN_THREADS:-4}\" --timeout \"${EVENTS_GUNICORN_TIMEOUT:-30}\" --access-logfile - --error-logfile -"]
