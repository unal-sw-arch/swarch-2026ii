import os

from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool

DATABASE_URL = os.getenv("DATABASE_URL", "postgresql://kanasta:kanasta@localhost:5432/catalog")

# Reuses connections instead of opening one per request.
# Short timeouts and a check before each use let the service recover quickly
# when the database moves to another host (failover).
pool = ConnectionPool(
    conninfo=DATABASE_URL,
    min_size=2,
    max_size=int(os.getenv("DB_POOL_MAX", "20")),
    kwargs={"row_factory": dict_row, "connect_timeout": 3, "tcp_user_timeout": 3000},
    check=ConnectionPool.check_connection,
    timeout=5,
    open=True,
)


def get_connection():
    return pool.connection()
