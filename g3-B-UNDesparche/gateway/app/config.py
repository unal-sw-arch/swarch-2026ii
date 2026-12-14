import os
from dotenv import load_dotenv

# Carga las variables de entorno del archivo .env
load_dotenv()

# URLs de los microservicios existentes (para el proxy)
USERS_SERVICE_URL = os.getenv("USERS_SERVICE_URL", "http://localhost:8001")
EVENTS_SERVICE_URL = os.getenv("EVENTS_SERVICE_URL", "http://localhost:8002")
INVENTORY_SERVICE_URL = os.getenv("INVENTORY_SERVICE_URL", "http://localhost:8003")

# Archivo de credenciales de Firebase (ya lo tienes en la raíz del gateway)
FIREBASE_CREDENTIALS_PATH = os.getenv("FIREBASE_CREDENTIALS_PATH", "firebase_credentials.json")

# Tiempo de vida del caché de usuarios (segundos).
USER_CACHE_TTL_SECONDS = int(os.getenv("USER_CACHE_TTL_SECONDS", "60"))

# Tiempo máximo de espera (segundos) por la respuesta de un microservicio
HTTP_TIMEOUT_SECONDS = float(os.getenv("HTTP_TIMEOUT_SECONDS", "30"))

# Límite global de suscripciones por segundo para el único proceso Gateway.
SUBSCRIPTION_RATE_LIMIT = int(os.getenv("SUBSCRIPTION_RATE_LIMIT", "15"))
SUBSCRIPTION_THROTTLE_ENABLED = os.getenv(
    "SUBSCRIPTION_THROTTLE_ENABLED", "true"
).strip().lower() in {"1", "true", "yes", "on"}

# Orígenes permitidos para CORS (separados por coma en el .env)
# Tokens de demostración/mock: desactivados por defecto por seguridad.
ALLOW_DEMO_AUTH = os.getenv("ALLOW_DEMO_AUTH", "false").strip().lower() in {
    "1",
    "true",
    "yes",
    "on",
}

# Orígenes permitidos para CORS (separados por coma en el .env) y regex para acceso LAN
cors_raw = os.getenv(
    "CORS_ORIGINS",
    "http://localhost:5172,http://localhost:3000,http://127.0.0.1:5172,http://127.0.0.1:3000",
)
CORS_ORIGINS = [o.strip() for o in cors_raw.split(",") if o.strip()]
DEFAULT_LAN_CORS_REGEX = (
    r"^https?://(?:10\.\d{1,3}\.\d{1,3}\.\d{1,3}"
    r"|172\.(?:1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3}"
    r"|192\.168\.\d{1,3}\.\d{1,3}):(?:5172|3000)$"
)
CORS_ORIGIN_REGEX = os.getenv("CORS_ORIGIN_REGEX", DEFAULT_LAN_CORS_REGEX).strip() or None


def validate_config():
    """Lanza un error claro si faltan configuraciones críticas al iniciar."""
    if not FIREBASE_CREDENTIALS_PATH:
        raise ValueError("FIREBASE_CREDENTIALS_PATH no está definido en el .env")
    if not os.path.exists(FIREBASE_CREDENTIALS_PATH):
        raise FileNotFoundError(
            f"No se encontró el archivo de credenciales de Firebase: {FIREBASE_CREDENTIALS_PATH}"
        )
    if SUBSCRIPTION_RATE_LIMIT <= 0:
        raise ValueError("SUBSCRIPTION_RATE_LIMIT debe ser mayor que cero")
