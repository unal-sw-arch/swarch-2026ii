FROM python:3.12-slim-bookworm AS test
WORKDIR /app
COPY responder.py ./
COPY tests/test_responder.py ./
RUN python3 -B -m unittest -v test_responder.py

FROM python:3.12-slim-bookworm AS runtime
WORKDIR /app
COPY responder.py ./
USER 65534:65534
EXPOSE 5354/udp
ENTRYPOINT ["python3", "-B", "/app/responder.py"]
