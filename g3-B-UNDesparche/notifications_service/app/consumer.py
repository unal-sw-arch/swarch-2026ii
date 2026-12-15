import asyncio
import logging

import aio_pika
from aio_pika import DeliveryMode, ExchangeType
from aio_pika.abc import AbstractIncomingMessage
from jinja2 import TemplateError
from pydantic import ValidationError

from . import catalog
from .config import Settings
from .leader_election import WarmSpareCoordinator
from .mailer import DeferredEmailError, Mailer, OutgoingEmail, TransientEmailError
from .rendering import render_email
from .schemas import NotificationMessage

logger = logging.getLogger(__name__)

# Topología (los productores solo necesitan EXCHANGE + SEND_KEY)
EXCHANGE = "notifications"
DLX = "notifications.dlx"
QUEUE = "notifications.email"
RETRY_QUEUE = "notifications.email.retry"
WAIT_QUEUE = "notifications.email.wait"
DEAD_QUEUE = "notifications.email.dead"
SEND_KEY = "email.send"
RETRY_KEY = "email.retry"
WAIT_KEY = "email.wait"
DEAD_KEY = "email.dead"


class NotificationConsumer:
    def __init__(self, settings: Settings, mailer: Mailer, coordinator: WarmSpareCoordinator):
        self._s = settings
        self._mailer = mailer
        self._coordinator = coordinator
        self._connection: aio_pika.abc.AbstractRobustConnection | None = None
        self._exchange: aio_pika.abc.AbstractExchange | None = None
        self._dlx: aio_pika.abc.AbstractExchange | None = None
        self._queue: aio_pika.abc.AbstractQueue | None = None
        self._consumer_tag: str | None = None
        self._ready = False
        self._stopping = asyncio.Event()

    @property
    def connected(self) -> bool:
        return bool(self._ready and self._connection and not self._connection.is_closed)

    async def run(self) -> None:
        while not self._stopping.is_set():
            try:
                await self._setup()
                await self._stopping.wait()
            except asyncio.CancelledError:
                raise
            except Exception:
                self._ready = False
                self._consumer_tag = None
                logger.exception("No se pudo conectar a RabbitMQ; reintentando en 5 s")
                try:
                    await asyncio.wait_for(self._stopping.wait(), timeout=5)
                except asyncio.TimeoutError:
                    pass

    async def stop(self) -> None:
        self._stopping.set()
        await self.stop_consuming()
        self._ready = False
        if self._connection and not self._connection.is_closed:
            await self._connection.close()

    async def _setup(self) -> None:
        self._connection = await aio_pika.connect_robust(self._s.rabbitmq_url)
        channel = await self._connection.channel()
        # Máximo 1 mensaje en vuelo para cumplir la tolerancia del Escenario 2
        await channel.set_qos(prefetch_count=1)

        self._exchange = await channel.declare_exchange(EXCHANGE, ExchangeType.DIRECT, durable=True)
        self._dlx = await channel.declare_exchange(DLX, ExchangeType.DIRECT, durable=True)

        self._queue = await channel.declare_queue(QUEUE, durable=True, arguments={
            "x-dead-letter-exchange": DLX, "x-dead-letter-routing-key": DEAD_KEY})
        await self._queue.bind(self._exchange, SEND_KEY)

        # Cola de espera por reintento: el mensaje reposa RETRY_DELAY_MS y vuelve a la cola principal.
        retry = await channel.declare_queue(RETRY_QUEUE, durable=True, arguments={
            "x-message-ttl": self._s.retry_delay_ms,
            "x-dead-letter-exchange": EXCHANGE, "x-dead-letter-routing-key": SEND_KEY})
        await retry.bind(self._exchange, RETRY_KEY)

        # Cola de espera por breaker abierto: reposa lo que dure el cooldown, sin contar como reintento.
        wait = await channel.declare_queue(WAIT_QUEUE, durable=True, arguments={
            "x-message-ttl": int(self._s.breaker_cooldown_s * 1000),
            "x-dead-letter-exchange": EXCHANGE, "x-dead-letter-routing-key": SEND_KEY})
        await wait.bind(self._exchange, WAIT_KEY)

        dead = await channel.declare_queue(DEAD_QUEUE, durable=True)
        await dead.bind(self._dlx, DEAD_KEY)

        self._ready = True
        logger.info("Conexión RabbitMQ lista en modo Warm (%s). Esperando rol de liderazgo...",
                    self._coordinator.instance_id)

        # Si ya tiene el liderazgo al reconectar, iniciar consumo inmediatamente
        if self._coordinator.is_leader:
            await self.start_consuming()

    async def start_consuming(self) -> None:
        """Llamado por WarmSpareCoordinator cuando esta instancia asume como Activa."""
        if self._consumer_tag is not None or self._queue is None:
            return
        self._consumer_tag = await self._queue.consume(self._on_message)
        logger.warning("Instancia %s PROMOVIDA a Activa: consumiendo cola %r (dry_run=%s, sandbox_to=%s)",
                       self._coordinator.instance_id, QUEUE, self._s.dry_run, self._s.sandbox_to)

    async def stop_consuming(self) -> None:
        """Llamado por WarmSpareCoordinator si esta instancia pierde el liderazgo."""
        if self._consumer_tag is not None and self._queue is not None:
            try:
                await self._queue.cancel(self._consumer_tag)
            except Exception:
                pass
            self._consumer_tag = None
            logger.warning("Instancia %s pasó a STANDBY (Warm Spare): consumo detenido",
                           self._coordinator.instance_id)

    async def publish(self, message: NotificationMessage) -> None:
        """Solo para el endpoint de desarrollo /dev/publish."""
        assert self._exchange is not None
        await self._exchange.publish(
            aio_pika.Message(body=message.model_dump_json().encode(), content_type="application/json",
                             delivery_mode=DeliveryMode.PERSISTENT, message_id=message.message_id),
            routing_key=SEND_KEY)

    async def _on_message(self, message: AbstractIncomingMessage) -> None:
        # Si por alguna condición de carrera ya no es líder, devolver el mensaje intacto a la cola
        if not self._coordinator.is_leader:
            await message.nack(requeue=True)
            return

        retries = int((message.headers or {}).get("x-retry-count", 0))
        try:
            notification = NotificationMessage.model_validate_json(message.body)

            # Idempotencia en failover: si el nodo anterior ya lo envió y guardó checkpoint antes del ACK
            if self._coordinator.last_checkpoint == notification.message_id:
                logger.info("Omitiendo envío duplicado tras failover para message_id=%s (ya en checkpoint)",
                            notification.message_id)
                await message.ack()
                return

            spec = catalog.get_spec(notification.type)
            catalog.validate_data(spec, notification.data)

            emails = []
            for r in notification.recipients:
                subject, html = render_email(spec, notification, r, self._s.frontend_url)
                headers = {"List-Unsubscribe": f"<{r.unsubscribe_url}>"} if r.unsubscribe_url else {}
                emails.append(OutgoingEmail(to=str(r.email), subject=subject, html=html, headers=headers))

            errors = await self._mailer.send_all(emails)

        except (ValidationError, catalog.InvalidMessage, TemplateError) as exc:
            logger.error("Mensaje inválido -> DLQ (%s): %s", message.message_id, exc)
            await message.reject(requeue=False)
            return
        except Exception as exc:
            logger.exception("Error inesperado procesando %s", message.message_id)
            await self._retry_or_dead(message, retries, exc)
            await message.ack()
            return

        # Resultado por destinatario: solo se reintenta a quienes fallaron
        pairs = list(zip(notification.recipients, errors))
        deferred = [(r, e) for r, e in pairs if isinstance(e, DeferredEmailError)]
        transient = [(r, e) for r, e in pairs if isinstance(e, TransientEmailError)]
        permanent = [(r, e) for r, e in pairs
                     if e is not None and not isinstance(e, (DeferredEmailError, TransientEmailError))]
        logger.info("Procesado %s type=%s enviados=%d diferidos=%d fallas_temporales=%d fallas_permanentes=%d",
                    notification.message_id, notification.type,
                    len(pairs) - len(deferred) - len(transient) - len(permanent),
                    len(deferred), len(transient), len(permanent))

        # Cada subconjunto de destinatarios sale por su propio camino; ninguno se duplica.
        if permanent:
            for r, e in permanent:
                logger.error("Falla permanente para %s: %s", r.email, e)
            await self._publish_dead(self._subset(notification, [r for r, _ in permanent]), message,
                                     "; ".join(f"{r.email}: {e}" for r, e in permanent))
        if transient:
            await self._retry_or_dead(message, retries, "; ".join(f"{r.email}: {e}" for r, e in transient),
                                      body=self._subset(notification, [r for r, _ in transient]))
        if deferred:
            logger.warning("Brevo no disponible: %d correos diferidos %d s sin contar como reintento",
                           len(deferred), self._s.breaker_cooldown_s)
            await self._defer(message, self._subset(notification, [r for r, _ in deferred]))

        # Guardar checkpoint en PostgreSQL antes de confirmar el mensaje en RabbitMQ
        await self._coordinator.save_checkpoint(notification.message_id)
        await message.ack()

    @staticmethod
    def _subset(notification: NotificationMessage, recipients: list) -> bytes:
        return notification.model_copy(update={"recipients": recipients}).model_dump_json().encode()

    async def _publish_dead(self, body: bytes, message: AbstractIncomingMessage, reason) -> None:
        assert self._dlx is not None
        await self._dlx.publish(
            aio_pika.Message(body=body, content_type="application/json",
                             delivery_mode=DeliveryMode.PERSISTENT, message_id=message.message_id,
                             headers={**(message.headers or {}), "x-failure-reason": str(reason)[:500]}),
            routing_key=DEAD_KEY)

    async def _retry_or_dead(self, message: AbstractIncomingMessage, retries: int, reason,
                             body: bytes | None = None) -> None:
        """Reintento con contador. No confirma el mensaje: lo hace quien llama."""
        body = body or message.body
        if retries >= self._s.max_retries:
            logger.error("Reintentos agotados (%d) -> DLQ (%s): %s", retries, message.message_id, reason)
            await self._publish_dead(body, message, reason)
            return
        logger.warning("Falla temporal (%s). Reintento %d/%d en %d ms",
                       reason, retries + 1, self._s.max_retries, self._s.retry_delay_ms)
        assert self._exchange is not None
        await self._exchange.publish(
            aio_pika.Message(body=body, content_type="application/json",
                             delivery_mode=DeliveryMode.PERSISTENT, message_id=message.message_id,
                             headers={**(message.headers or {}), "x-retry-count": retries + 1}),
            routing_key=RETRY_KEY)

    async def _defer(self, message: AbstractIncomingMessage, body: bytes) -> None:
        """Breaker abierto: reencola sin tocar x-retry-count. No confirma el mensaje."""
        assert self._exchange is not None
        await self._exchange.publish(
            aio_pika.Message(body=body, content_type="application/json",
                             delivery_mode=DeliveryMode.PERSISTENT, message_id=message.message_id,
                             headers={**(message.headers or {})}),
            routing_key=WAIT_KEY)
