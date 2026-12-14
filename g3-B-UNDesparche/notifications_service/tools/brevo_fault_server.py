"""Simulador de la API de Brevo para probar el circuit breaker. SOLO PRUEBAS, no va en producción.

Endpoints de Brevo (lo que usa notifications_service):
  POST /v3/smtp/email       responde según el modo actual

Endpoints de control (para el operador de la prueba):
  GET  /control/mode        modo actual
  POST /control/mode        {"mode": "ok" | "unavailable" | "rate_limited" | "slow"}
  GET  /control/stats       contadores por modo y código de respuesta
  GET  /control/log         registro de cada petición con timestamp (evidencia)
  POST /control/reset       borra el registro y vuelve a "ok"

Modos:
  ok            201 Created con messageId
  unavailable   503 Service Unavailable
  rate_limited  429 Too Many Requests
  slow          espera SLOW_DELAY_S antes de responder 201 (el cliente debería cortar por timeout)

El simulador no valida la api-key ni envía correos: solo registra el destinatario y el asunto.
"""
import asyncio
import itertools
from collections import Counter
from datetime import datetime, timezone

from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel

MODES = {"ok", "unavailable", "rate_limited", "slow"}
SLOW_DELAY_S = 10.0

state = {"mode": "ok"}
log: list[dict] = []
stats: Counter = Counter()
_ids = itertools.count(1)

app = FastAPI(title="Brevo fault simulator (solo pruebas)")


class ModeBody(BaseModel):
    mode: str


def _now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="milliseconds")


def _recipient(body: dict) -> str | None:
    try:
        return body["to"][0]["email"]
    except (KeyError, IndexError, TypeError):
        return None


@app.post("/v3/smtp/email")
async def send_email(request: Request):
    try:
        body = await request.json()
    except ValueError:
        body = {}

    mode = state["mode"]
    arrived = _now()
    if mode == "slow":
        await asyncio.sleep(SLOW_DELAY_S)

    if mode == "ok":
        code = 201
        response = JSONResponse({"messageId": f"<sim-{next(_ids)}@simulador>"}, status_code=201)
    elif mode == "slow":
        code = 201
        response = JSONResponse({"messageId": f"<sim-{next(_ids)}@simulador>"}, status_code=201)
    elif mode == "unavailable":
        code = 503
        response = JSONResponse({"code": "service_unavailable", "message": "simulated outage"}, status_code=503)
    else:  # rate_limited
        code = 429
        response = JSONResponse({"code": "too_many_requests", "message": "simulated rate limit"}, status_code=429)

    stats[(mode, code)] += 1
    log.append({
        "arrived_at": arrived,
        "responded_at": _now(),
        "mode": mode,
        "status": code,
        "to": _recipient(body),
        "subject": body.get("subject"),
        "api_key_present": bool(request.headers.get("api-key")),
    })
    return response


@app.get("/control/mode")
async def get_mode():
    return {"mode": state["mode"]}


@app.post("/control/mode")
async def set_mode(body: ModeBody):
    if body.mode not in MODES:
        raise HTTPException(status_code=400, detail=f"modo inválido; usar uno de {sorted(MODES)}")
    state["mode"] = body.mode
    log.append({"arrived_at": _now(), "event": "mode_changed", "mode": body.mode})
    return {"mode": state["mode"]}


@app.get("/control/stats")
async def get_stats():
    return {
        "total": sum(stats.values()),
        "by_mode_and_status": {f"{mode}/{code}": n for (mode, code), n in sorted(stats.items())},
    }


@app.get("/control/log")
async def get_log():
    return log


@app.post("/control/reset")
async def reset():
    state["mode"] = "ok"
    stats.clear()
    log.clear()
    return {"mode": state["mode"], "reset": True}
