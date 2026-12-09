import os

from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool

DATABASE_URL = os.getenv("DATABASE_URL", "postgresql://kanasta:kanasta@localhost:5432/catalog")

# Reuses connections instead of opening one per request.
pool = ConnectionPool(
    conninfo=DATABASE_URL,
    min_size=2,
    max_size=int(os.getenv("DB_POOL_MAX", "20")),
    kwargs={"row_factory": dict_row},
    open=True,
)


def get_connection():
    return pool.connection()
