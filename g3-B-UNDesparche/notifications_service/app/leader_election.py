import asyncio
import logging
import os
import socket
from datetime import datetime, timedelta, timezone
from typing import Awaitable, Callable

import psycopg

logger = logging.getLogger("notifications.leader")


class WarmSpareCoordinator:
    """
    Coordina el rol Activo vs. Warm Spare mediante un lease con TTL en PostgreSQL
    y mantiene sincronizado el último checkpoint procesado.
    """

    def __init__(
        self,
        db_dsn: str,
        lease_ttl_seconds: int = 6,
        check_interval: float = 2.0,
    ) -> None:
        self.db_dsn = db_dsn
        self.lease_ttl = lease_ttl_seconds
        self.check_interval = check_interval
        # Identificador único de esta réplica/contenedor (útil en Docker y Kubernetes)
        self.instance_id = f"{socket.gethostname()}-{os.getpid()}"
        self.is_leader: bool = False
        self.current_leader_id: str | None = None
        self.last_checkpoint: str | None = None
        self._running: bool = False

    async def init_db(self) -> None:
        """Crea la tabla de control del lease y la fila semilla si no existen."""
        for attempt in range(1, 11):
            try:
                async with await psycopg.AsyncConnection.connect(self.db_dsn) as conn:
                    await conn.execute(
                        """
                        CREATE TABLE IF NOT EXISTS notification_worker_lease (
                            id INT PRIMARY KEY,
                            leader_id TEXT NOT NULL,
                            lease_expires_at TIMESTAMPTZ NOT NULL,
                            last_checkpoint_id TEXT,
                            updated_at TIMESTAMPTZ NOT NULL
                        );
                        """
                    )
                    await conn.execute(
                        """
                        INSERT INTO notification_worker_lease (
                            id, leader_id, lease_expires_at, last_checkpoint_id, updated_at
                        )
                        VALUES (1, 'none', NOW() - INTERVAL '1 minute', NULL, NOW())
                        ON CONFLICT (id) DO NOTHING;
                        """
                    )
                    await conn.commit()
                logger.info(
                    f"[INIT] Coordinador WarmSpare listo para instancia={self.instance_id}"
                )
                return
            except Exception as exc:
                logger.warning(
                    f"[INIT] Esperando PostgreSQL (intento {attempt}/10): {exc}"
                )
                await asyncio.sleep(2)
        raise RuntimeError("No fue posible inicializar la tabla notification_worker_lease")

    async def try_acquire_or_renew(self) -> bool:
        """
        Intenta adquirir el lease (si nadie lo tiene o si el activo expiró)
        o renovarlo (si esta instancia ya es el líder).
        Si otra instancia es líder, sincroniza el último checkpoint en modo Warm Spare.
        """
        now = datetime.now(timezone.utc)
        expires = now + timedelta(seconds=self.lease_ttl)

        async with await psycopg.AsyncConnection.connect(self.db_dsn) as conn:
            # Operación atómica: solo actualiza si yo soy el líder o si el lease anterior expiró
            cur = await conn.execute(
                """
                UPDATE notification_worker_lease
                SET leader_id = %s,
                    lease_expires_at = %s,
                    updated_at = %s
                WHERE id = 1
                  AND (leader_id = %s OR lease_expires_at < %s)
                RETURNING leader_id, last_checkpoint_id;
                """,
                (self.instance_id, expires, now, self.instance_id, now),
            )
            row = await cur.fetchone()
            await conn.commit()

            if row is not None:
                self.current_leader_id = row[0]
                self.last_checkpoint = row[1]
                if not self.is_leader:
                    logger.warning(
                        f"[FAILOVER/PROMOTION] {now.isoformat()} | "
                        f"Instancia {self.instance_id} asumió rol ACTIVO. "
                        f"Último checkpoint recuperado: {self.last_checkpoint}"
                    )
                self.is_leader = True
                return True

            # Si no ganó el UPDATE, otra instancia tiene el lease vigente -> modo Warm Spare
            cur = await conn.execute(
                """
                SELECT leader_id, last_checkpoint_id, lease_expires_at
                FROM notification_worker_lease
                WHERE id = 1;
                """
            )
            state = await cur.fetchone()
            if state is not None:
                active_leader, remote_checkpoint, _ = state
                self.current_leader_id = active_leader
                if remote_checkpoint != self.last_checkpoint:
                    self.last_checkpoint = remote_checkpoint
                    logger.info(
                        f"[WARM SPARE SYNC] {now.isoformat()} | "
                        f"Instancia {self.instance_id} en STANDBY (activo={active_leader}). "
                        f"Checkpoint sincronizado: {self.last_checkpoint}"
                    )

            if self.is_leader:
                logger.warning(
                    f"[DEMOTION] {now.isoformat()} | "
                    f"Instancia {self.instance_id} perdió el liderazgo."
                )
            self.is_leader = False
            return False

    async def save_checkpoint(self, message_id: str) -> None:
        """
        Registra el message_id recién procesado en la base de datos.
        Debe llamarse después de enviar el correo por Brevo y antes de hacer ACK en RabbitMQ.
        """
        if not self.is_leader:
            return

        now = datetime.now(timezone.utc)
        async with await psycopg.AsyncConnection.connect(self.db_dsn) as conn:
            await conn.execute(
                """
                UPDATE notification_worker_lease
                SET last_checkpoint_id = %s,
                    updated_at = %s
                WHERE id = 1 AND leader_id = %s;
                """,
                (message_id, now, self.instance_id),
            )
            await conn.commit()

        self.last_checkpoint = message_id
        logger.info(
            f"[CHECKPOINT] {now.isoformat()} | "
            f"Activo {self.instance_id} guardó checkpoint message_id={message_id}"
        )

    def is_already_processed(self, message_id: str) -> bool:
        """
        Evita reenviar un mensaje que ya fue despachado a Brevo justo antes de un crash
        (antes de que el nodo caído alcanzara a enviar el ACK a RabbitMQ).
        """
        if not message_id or not self.last_checkpoint:
            return False
        return message_id == self.last_checkpoint

    async def release_lease(self) -> None:
        """Libera explícitamente el lease si el contenedor se apaga de forma ordenada (SIGTERM)."""
        if not self.is_leader:
            return
        now = datetime.now(timezone.utc)
        async with await psycopg.AsyncConnection.connect(self.db_dsn) as conn:
            await conn.execute(
                """
                UPDATE notification_worker_lease
                SET lease_expires_at = %s
                WHERE id = 1 AND leader_id = %s;
                """,
                (now - timedelta(seconds=1), self.instance_id),
            )
            await conn.commit()
        self.is_leader = False
        logger.info(f"[SHUTDOWN] {self.instance_id} liberó el lease ordenadamente.")

    async def run_loop(
        self,
        on_promote: Callable[[], Awaitable[None]],
        on_demote: Callable[[], Awaitable[None]],
    ) -> None:
        """Bucle periódico de heartbeat (activo) y sincronización (warm spare)."""
        self._running = True
        await self.init_db()

        while self._running:
            try:
                was_leader = self.is_leader
                now_leader = await self.try_acquire_or_renew()

                if now_leader and not was_leader:
                    await on_promote()
                elif not now_leader and was_leader:
                    await on_demote()
            except Exception as exc:
                logger.error(f"[LEADER LOOP ERROR] {exc}")

            await asyncio.sleep(self.check_interval)

    def stop(self) -> None:
        self._running = False