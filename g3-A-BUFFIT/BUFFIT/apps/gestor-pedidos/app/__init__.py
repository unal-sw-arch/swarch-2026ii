from flask import Flask, jsonify
from sqlalchemy import text
from sqlalchemy.exc import OperationalError, InterfaceError

from app.config import Config
from app.database import db
from app.routes import orders_bp


def _ensure_schema():
    """Crea las tablas y agrega la columna de idempotencia en BDs que ya existían."""
    db.create_all()  # Crea las tablas automáticamente en la base de datos
    if db.engine.dialect.name == "postgresql":
        with db.engine.begin() as conn:
            conn.execute(text("ALTER TABLE orders ADD COLUMN IF NOT EXISTS idempotency_key VARCHAR(80)"))
            conn.execute(text(
                "CREATE UNIQUE INDEX IF NOT EXISTS ix_orders_idempotency_key ON orders (idempotency_key)"
            ))


def create_app():
    app = Flask(__name__)
    app.config.from_object(Config)

    db.init_app(app)

    with app.app_context():
        _ensure_schema()

    app.register_blueprint(orders_bp, url_prefix="/pedidos")

    @app.errorhandler(OperationalError)
    @app.errorhandler(InterfaceError)
    def db_unavailable(_error):
        # BD de pedidos caída o en plena promoción de la réplica (Lab 6): el cliente puede reintentar
        db.session.rollback()
        return jsonify({
            "error": "La base de datos de pedidos no está disponible en este momento. Intenta de nuevo.",
            "retryable": True,
        }), 503

    @app.route("/health", methods=["GET"])
    def health_check():
        return {"status": "ok", "service": "Gestor de Pedidos (Flask)"}, 200

    return app
