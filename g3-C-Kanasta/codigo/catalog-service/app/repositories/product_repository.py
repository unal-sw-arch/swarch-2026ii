from app.database import get_connection

PRODUCT_QUERY = """
    SELECT p.id, p.name, p.description, p.price, p.unit, p.stock, p.image,
           p.category_id, c.slug AS category, c.name AS category_name,
           COALESCE(ROUND(AVG(r.rating), 1), 0) AS rating, COUNT(r.id) AS reviews
    FROM products p
    JOIN categories c ON c.id = p.category_id
    LEFT JOIN reviews r ON r.product_id = p.id
"""
PRODUCT_GROUP = " GROUP BY p.id, c.slug, c.name, c.position"


def find_product(conn, product_id):
    return conn.execute(
        PRODUCT_QUERY + " WHERE p.id = %s" + PRODUCT_GROUP, [product_id]
    ).fetchone()


def get_product(product_id):
    with get_connection() as conn:
        return find_product(conn, product_id)


def list_products(search="", category=""):
    query = PRODUCT_QUERY + " WHERE 1 = 1"
    params = []
    if search:
        query += " AND (p.name ILIKE %s OR p.description ILIKE %s)"
        params += [f"%{search}%", f"%{search}%"]
    if category:
        query += " AND c.slug = %s"
        params.append(category)
    query += PRODUCT_GROUP + " ORDER BY c.position, p.name"

    with get_connection() as conn:
        return conn.execute(query, params).fetchall()


def create_product(name, description, price, unit, stock, image, category_id):
    with get_connection() as conn:
        row = conn.execute(
            """INSERT INTO products (name, description, price, unit, stock, image, category_id)
               VALUES (%s, %s, %s, %s, %s, %s, %s) RETURNING id""",
            [name, description, price, unit, stock, image, category_id],
        ).fetchone()
        return find_product(conn, row["id"])


def update_product(product_id, name, description, price, unit, stock, image, category_id):
    with get_connection() as conn:
        row = conn.execute(
            """UPDATE products SET name = %s, description = %s, price = %s, unit = %s, stock = %s,
               image = %s, category_id = %s WHERE id = %s RETURNING id""",
            [name, description, price, unit, stock, image, category_id, product_id],
        ).fetchone()
        if row is None:
            return None
        return find_product(conn, product_id)


def delete_product(product_id):
    with get_connection() as conn:
        return conn.execute(
            "DELETE FROM products WHERE id = %s RETURNING id", [product_id]
        ).fetchone()


def reserve_stock(product_id, quantity):
    with get_connection() as conn:
        return conn.execute(
            "UPDATE products SET stock = stock - %s WHERE id = %s AND stock >= %s RETURNING id, name, stock",
            [quantity, product_id, quantity],
        ).fetchone()


def release_stock(product_id, quantity):
    with get_connection() as conn:
        return conn.execute(
            "UPDATE products SET stock = stock + %s WHERE id = %s RETURNING id, name, stock",
            [quantity, product_id],
        ).fetchone()