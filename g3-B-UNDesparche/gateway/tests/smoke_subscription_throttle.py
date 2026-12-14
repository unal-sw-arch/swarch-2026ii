"""Prueba no destructiva del Gateway vivo con un ID de evento inexistente."""

import asyncio
import os
from collections import Counter

import httpx


async def main() -> None:
    base_url = os.getenv("BASE_URL", "http://127.0.0.1:8000")
    async with httpx.AsyncClient(base_url=base_url, timeout=5) as client:
        responses = await asyncio.gather(
            *(
                client.post(
                    "/events/9999999999/subscribe/",
                    json={"email": f"smoke-{index}@example.com"},
                )
                for index in range(20)
            )
        )
        counts = Counter(response.status_code for response in responses)
        listing = await client.get("/events/")

    print(f"POST a evento inexistente: {dict(counts)}; GET /events/: {listing.status_code}")
    assert counts[429] >= 5, "El Gateway no rechazó el exceso esperado"
    assert all(response.headers.get("Retry-After") == "1" for response in responses if response.status_code == 429)
    assert listing.status_code == 200, "Las consultas de eventos deben continuar disponibles"


if __name__ == "__main__":
    asyncio.run(main())
