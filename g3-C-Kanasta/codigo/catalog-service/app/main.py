import socket
from typing import Optional

import psycopg
from fastapi import FastAPI, Header, HTTPException
from pydantic import BaseModel, Field

from app.database import pool
from app.repositories import category_repository, product_repository, review_repository, store_repository
from app.services.catalog_service import check_product_unit

app = FastAPI(title="Kanasta Catalog Service")


# Shows which instance answered (useful behind a balancer or a Kubernetes Service).
@app.middleware("http")
async def add_served_by(request, call_next):
    response = await call_next(request)
    response.headers["X-Served-By"] = socket.gethostname()
    return response


class StoreIn(BaseModel):
    name: str = Field(min_length=1)
    slogan: str = ""
    address: str = ""
    phone: str = ""
    email: str = ""
    delivery_area: str = ""
    opening_hours: str = ""


class CategoryIn(BaseModel):
    name: str = Field(min_length=1)
    slug: str = Field(min_length=1)
    position: int = 50


class ProductIn(BaseModel):
    name: str = Field(min_length=1)
    description: str = ""
    price: int = Field(ge=0)
    unit: str = "unidad"
    stock: float = Field(ge=0)
    image: str = ""
    category_id: int


class StockRequest(BaseModel):
    quantity: float


class ReviewIn(BaseModel):
    rating: int = Field(ge=1, le=5)
    comment: str = ""


@app.get("/health")
def health():
    return {"status": "ok"}


@app.get("/health/live")
def health_live():
    return {"status": "ok"}


# Ready when the process can accept requests. It does not depend on the database,
# so a database outage does not take every replica out of the Service at once.
@app.get("/health/ready")
def health_ready():
    if pool.closed:
        raise HTTPException(status_code=503, detail="not ready")
    return {"status": "ready"}


# ---------- store settings ----------

@app.get("/api/catalog/store")
def get_store():
    return store_repository.get_store()


@app.put("/api/catalog/store")
def update_store(body: StoreIn):
    return store_repository.update_store(
        body.name, body.slogan, body.address, body.phone, body.email,
        body.delivery_area, body.opening_hours,
    )


# ---------- categories ----------

@app.get("/api/catalog/categories")
def list_categories():
    return category_repository.list_categories()


@app.post("/api/catalog/categories", status_code=201)
def create_category(body: CategoryIn):
    try:
        return category_repository.create_category(body.name, body.slug.lower(), body.position)
    except psycopg.errors.UniqueViolation:
        raise HTTPException(status_code=409, detail="Ya existe una categoría con ese identificador")


@app.delete("/api/catalog/categories/{category_id}")
def delete_category(category_id: int):
    try:
        category_repository.delete_category(category_id)
    except psycopg.errors.ForeignKeyViolation:
        raise HTTPException(status_code=409, detail="La categoría tiene productos; muévelos o elimínalos primero")
    return {"deleted": category_id}


# ---------- products ----------

@app.get("/api/catalog/products")
def list_products(search: str = "", category: str = ""):
    return product_repository.list_products(search, category)


@app.get("/api/catalog/products/{product_id}")
def get_product(product_id: int):
    product = product_repository.get_product(product_id)
    if product is None:
        raise HTTPException(status_code=404, detail="Producto no encontrado")
    return product


@app.post("/api/catalog/products", status_code=201)
def create_product(body: ProductIn):
    check_product_unit(body.unit)
    try:
        return product_repository.create_product(
            body.name, body.description, body.price, body.unit, body.stock, body.image, body.category_id
        )
    except psycopg.errors.ForeignKeyViolation:
        raise HTTPException(status_code=400, detail="La categoría no existe")


@app.put("/api/catalog/products/{product_id}")
def update_product(product_id: int, body: ProductIn):
    check_product_unit(body.unit)
    try:
        product = product_repository.update_product(
            product_id, body.name, body.description, body.price, body.unit,
            body.stock, body.image, body.category_id,
        )
    except psycopg.errors.ForeignKeyViolation:
        raise HTTPException(status_code=400, detail="La categoría no existe")
    if product is None:
        raise HTTPException(status_code=404, detail="Producto no encontrado")
    return product


@app.delete("/api/catalog/products/{product_id}")
def delete_product(product_id: int):
    row = product_repository.delete_product(product_id)
    if row is None:
        raise HTTPException(status_code=404, detail="Producto no encontrado")
    return {"deleted": product_id}


# ---------- stock (used by the Orders Service) ----------

@app.post("/api/catalog/products/{product_id}/reserve")
def reserve_stock(product_id: int, body: StockRequest):
    if body.quantity <= 0:
        raise HTTPException(status_code=400, detail="La cantidad debe ser mayor que cero")

    product = product_repository.reserve_stock(product_id, body.quantity)
    if product is None:
        raise HTTPException(status_code=409, detail="No hay cantidad suficiente")
    return product


@app.post("/api/catalog/products/{product_id}/release")
def release_stock(product_id: int, body: StockRequest):
    product = product_repository.release_stock(product_id, body.quantity)
    if product is None:
        raise HTTPException(status_code=404, detail="Producto no encontrado")
    return product


# ---------- reviews ----------

@app.get("/api/catalog/products/{product_id}/reviews")
def list_reviews(product_id: int):
    if product_repository.get_product(product_id) is None:
        raise HTTPException(status_code=404, detail="Producto no encontrado")
    return review_repository.list_reviews(product_id)


@app.post("/api/catalog/products/{product_id}/reviews", status_code=201)
def save_review(
    product_id: int,
    body: ReviewIn,
    x_user_id: Optional[int] = Header(default=None),
    x_user_name: Optional[str] = Header(default=None),
):
    if x_user_id is None:
        raise HTTPException(status_code=401, detail="Debes iniciar sesión para opinar")
    if product_repository.get_product(product_id) is None:
        raise HTTPException(status_code=404, detail="Producto no encontrado")
    return review_repository.save_review(product_id, x_user_id, x_user_name, body.rating, body.comment)