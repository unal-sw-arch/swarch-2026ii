FROM postgres:17-bookworm

RUN apt-get update \
    && apt-get install -y --no-install-recommends python3 openssl \
    && rm -rf /var/lib/apt/lists/*

ENV PYTHONDONTWRITEBYTECODE=1
COPY database/postgres/ /opt/prometeo/postgres/
COPY database/postgres/container/pg_hba.conf /etc/prometeo/pg_hba.conf
COPY database/postgres/container/10_prometeo.sh /docker-entrypoint-initdb.d/10_prometeo.sh
RUN chmod 0444 /etc/prometeo/pg_hba.conf \
    && chmod 0755 /docker-entrypoint-initdb.d/10_prometeo.sh

ENTRYPOINT ["python3", "-B", "/opt/prometeo/postgres/container_entrypoint.py"]
CMD ["postgres"]
