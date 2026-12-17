import os
from dataclasses import dataclass


def _bool(name: str, default: bool = False) -> bool:
    return os.getenv(name, str(default)).strip().lower() in {"1", "true", "yes", "on"}


@dataclass(frozen=True)
class Settings:
    rabbitmq_url: str
    prefetch: int
    max_retries: int
    retry_delay_ms: int
    # --- correo ---
    provider: str                 # "brevo" (principal) | "smtp" (respaldo)
    brevo_api_key: str | None
    brevo_base_url: str           # https://api.brevo.com en producción; servidor de simulación en pruebas
    brevo_timeout_s: float
    mail_from_email: str
    mail_from_name: str
    mail_reply_to: str | None
    smtp_host: str | None
    smtp_port: int
    smtp_user: str | None
    smtp_password: str | None
    smtp_starttls: bool
    sandbox_to: str | None
    dry_run: bool
    # --- circuit breaker de Brevo ---
    breaker_failure_threshold: int
    breaker_cooldown_s: float
    # --- otros ---
    frontend_url: str
    dev_endpoints: bool
    DATABASE_URL: str = os.getenv("DATABASE_URL", "postgresql://postgres:postgres@db:5432/undesparche")
    LEASE_TTL_SECONDS: int = int(os.getenv("LEASE_TTL_SECONDS", "6"))
    LEASE_CHECK_INTERVAL: float = float(os.getenv("LEASE_CHECK_INTERVAL", "2.0"))
    database_url: str = "postgresql://postgres:postgres@db:5432/undesparche"
    lease_ttl_seconds: int = 6
    lease_check_interval: float = 2.0


def load_settings() -> Settings:
    provider = os.getenv("MAIL_PROVIDER", "brevo").strip().lower()
    if provider not in {"brevo", "smtp"}:
        raise ValueError("MAIL_PROVIDER debe ser 'brevo' o 'smtp'")
    brevo_key = os.getenv("BREVO_API_KEY") or None
    smtp_host = os.getenv("SMTP_HOST") or None
    not_configured = (provider == "brevo" and brevo_key is None) or (provider == "smtp" and smtp_host is None)
    return Settings(
        rabbitmq_url=os.getenv("RABBITMQ_URL", "amqp://undesparche:undesparche@rabbitmq:5672/"),
        prefetch=int(os.getenv("PREFETCH", "10")),
        max_retries=int(os.getenv("MAX_RETRIES", "5")),
        retry_delay_ms=int(os.getenv("RETRY_DELAY_MS", "30000")),
        provider=provider,
        brevo_api_key=brevo_key,
        brevo_base_url=os.getenv("BREVO_BASE_URL", "https://api.brevo.com").rstrip("/"),
        brevo_timeout_s=float(os.getenv("BREVO_TIMEOUT_S", "5")),
        mail_from_email=os.getenv("MAIL_FROM_EMAIL", "no-reply@example.com"),
        mail_from_name=os.getenv("MAIL_FROM_NAME", "UNdesparche"),
        mail_reply_to=os.getenv("MAIL_REPLY_TO") or None,
        smtp_host=smtp_host,
        smtp_port=int(os.getenv("SMTP_PORT", "587")),
        smtp_user=os.getenv("SMTP_USER") or None,
        smtp_password=os.getenv("SMTP_PASSWORD") or None,
        smtp_starttls=_bool("SMTP_STARTTLS", True),
        sandbox_to=os.getenv("SANDBOX_TO") or None,
        dry_run=_bool("EMAIL_DRY_RUN", False) or not_configured,
        breaker_failure_threshold=int(os.getenv("BREAKER_FAILURE_THRESHOLD", "5")),
        breaker_cooldown_s=float(os.getenv("BREAKER_COOLDOWN_S", "60")),
        frontend_url=os.getenv("FRONTEND_URL", "http://localhost:5172").rstrip("/"),
        dev_endpoints=_bool("DEV_ENDPOINTS", False),
        database_url=os.getenv("DATABASE_URL", "postgresql://postgres:postgres@db:5432/undesparche"),
        lease_ttl_seconds=int(os.getenv("LEASE_TTL_SECONDS", "6")),
        lease_check_interval=float(os.getenv("LEASE_CHECK_INTERVAL", "2.0")),
    )
