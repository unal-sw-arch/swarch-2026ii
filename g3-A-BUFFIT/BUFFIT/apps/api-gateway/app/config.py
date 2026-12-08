from pydantic_settings import BaseSettings

class Settings(BaseSettings):
    PORT: int = 8000
    JWT_SECRET_KEY: str = "clave_secreta_super_segura_buffit"
    JWT_ALGORITHM: str = "HS256"

    # Microservicios conectados al Gateway según diagrama C&C
    USERS_SERVICE_URL: str = "http://localhost:8001"      # Gestor de Usuarios
    ORDERS_SERVICE_URL: str = "http://localhost:8002"     # Gestor de Pedidos
    INVENTORY_SERVICE_URL: str = "http://localhost:8003"  # Gestor de Inventario
    STATS_SERVICE_URL: str = "http://localhost:8005"      # Gestor de Estadisticas

    # Tiempos y control del Throttling
    THROTTLING_ENABLED: bool = True
    ORDER_USER_COOLDOWN_SEC: float = 1.0    # Envíos seguidos por estudiante
    ORDER_GLOBAL_RATE_PER_SEC: float = 20.0  # Pedidos/s
    ORDER_GLOBAL_BURST: int = 35            # Ráfaga máxima

    class Config:
        env_file = ".env"


settings = Settings()