from app.database import get_connection


def list_categories():
    with get_connection() as conn:
        return conn.execute(
            "SELECT id, name, slug, position FROM categories ORDER BY position, name"
        ).fetchall()


def create_category(name, slug, position):
    with get_connection() as conn:
        return conn.execute(
            "INSERT INTO categories (name, slug, position) VALUES (%s, %s, %s) RETURNING *",
            [name, slug, position],
        ).fetchone()


def delete_category(category_id):
    with get_connection() as conn:
        conn.execute("DELETE FROM categories WHERE id = %s", [category_id])