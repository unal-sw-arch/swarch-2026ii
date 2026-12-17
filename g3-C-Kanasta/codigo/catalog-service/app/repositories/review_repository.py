from urllib.parse import unquote_plus

from app.database import get_connection


def list_reviews(product_id):
    with get_connection() as conn:
        return conn.execute(
            "SELECT id, user_id, user_name, rating, comment, created_at FROM reviews WHERE product_id = %s ORDER BY created_at DESC",
            [product_id],
        ).fetchall()


def save_review(product_id, user_id, user_name, rating, comment):
    with get_connection() as conn:
        return conn.execute(
            """INSERT INTO reviews (product_id, user_id, user_name, rating, comment)
               VALUES (%s, %s, %s, %s, %s)
               ON CONFLICT (product_id, user_id)
               DO UPDATE SET rating = EXCLUDED.rating, comment = EXCLUDED.comment, created_at = NOW()
               RETURNING id, user_id, user_name, rating, comment, created_at""",
            [product_id, user_id, unquote_plus(user_name or "Cliente"), rating, comment.strip()],
        ).fetchone()