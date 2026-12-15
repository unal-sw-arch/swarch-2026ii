ARG PYTHON_BASE_IMAGE=python:3.13-slim
FROM ${PYTHON_BASE_IMAGE}

ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 \
    HF_HUB_OFFLINE=1 HF_HUB_DISABLE_TELEMETRY=1 HF_HUB_DISABLE_PROGRESS_BARS=1
WORKDIR /app

COPY requirements.txt requirements-inference.txt ./
RUN pip install --no-cache-dir torch==2.14.0 --index-url https://download.pytorch.org/whl/cpu \
    && pip install --no-cache-dir -r requirements.txt -r requirements-inference.txt \
    && useradd --create-home --uid 10001 app

COPY requirements-state.txt ./
RUN pip install --no-cache-dir -r requirements-state.txt \
    && mkdir -p /var/lib/embeddings \
    && chown app:app /var/lib/embeddings

COPY --chown=app:app app ./app
COPY --chown=app:app models.json ./models.json
RUN mkdir -p /models && chown app:app /models
USER app

# Bake the pinned model into the image. Only this preparation command is online;
# validation and the running API use the offline environment above.
ARG EMBEDDING_MODEL_KEY=""
ENV EMBEDDING_MODEL_ROOT=/models EMBEDDING_MODEL_KEY=${EMBEDDING_MODEL_KEY}
RUN HF_HUB_OFFLINE=0 python -m app.prepare_models --model "${EMBEDDING_MODEL_KEY:-selected}" --model-root /models \
    && python -m app.validate_model

EXPOSE 8090
CMD ["python", "-m", "uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8090"]
