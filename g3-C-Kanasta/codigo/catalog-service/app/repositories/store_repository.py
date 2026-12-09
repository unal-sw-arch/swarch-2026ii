from app.database import get_connection


def get_store():
    with get_connection() as conn:
        return conn.execute("SELECT * FROM store WHERE id = 1").fetchone()


def update_store(name, slogan, address, phone, email, delivery_area, opening_hours):
    with get_connection() as conn:
        return conn.execute(
            """UPDATE store SET name = %s, slogan = %s, address = %s, phone = %s, email = %s,
               delivery_area = %s, opening_hours = %s WHERE id = 1 RETURNING *""",
            [name, slogan, address, phone, email, delivery_area, opening_hours],
        ).fetchone()