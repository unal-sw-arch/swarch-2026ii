#!/usr/bin/env python3
"""Compara ventas cerradas en PostgreSQL con las proyectadas en MongoDB (Lab 6).

Es la comprobación de estado del repuesto frío: ningún ``order.closed`` debe
perderse durante el failover. Para una ventana ``[--from, --to)`` en UTC lee
los ids de pedidos cerrados de ``prometeo_operation`` (fuente de verdad) y los
``_id`` de ``prometeo_reports.sales`` (la venta usa el id del pedido), y los
compara. Con ``--wait`` repite la lectura hasta que coinciden o se agota el
tiempo, y registra cuánto tardó en converger y la profundidad de la cola
``prometeo.reports.operation.q``.

Trabaja con ``docker exec`` dentro de los contenedores del stack: PostgreSQL
por su socket local como ``postgres`` y MongoDB con el usuario de la aplicación
de reportes que ya tiene el contenedor. No imprime secretos. Ejemplo:

    python3 -B laboratory_06/cold_spare/compare_sales.py \
        --from 2026-12-14T15:00:00Z --to 2026-12-14T15:10:00Z --wait 60
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import re
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
from lab06_common import (  # noqa: E402
    EventLog, Lab05Error, Stack, add_stack_arguments, compose_containers,
    private_log_path, run,
)

TIMESTAMP = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$")
QUEUE = "prometeo.reports.operation.q"
VHOST = "prometeo-operation-lab"


def checked_timestamp(value: str) -> str:
    """Solo RFC3339 UTC sin fracción: se interpola en SQL y JavaScript."""
    if not TIMESTAMP.match(value):
        raise argparse.ArgumentTypeError("use el formato YYYY-MM-DDTHH:MM:SSZ (UTC)")
    return value


def postgres_sql(start: str, end: str) -> str:
    return ("SELECT id FROM public.orders WHERE status='closed' "
            f"AND closed_at >= '{start}' AND closed_at < '{end}' ORDER BY id")


def mongo_script(start: str, end: str) -> str:
    window = json.dumps({"$gte": start, "$lt": end})
    return ("print(JSON.stringify(db.sales.find({closedAt: " + window + "}, {_id: 1})"
            ".toArray().map(function (sale) { return sale._id; })))")


def parse_ids(text: str) -> set[int]:
    return {int(line) for line in text.split() if line.strip().isdigit()}


def compare(closed: set[int], projected: set[int]) -> dict:
    return {"closed_in_postgres": len(closed), "sales_in_mongo": len(projected),
            "missing_in_reports": sorted(closed - projected),
            "unexpected_in_reports": sorted(projected - closed),
            "consistent": closed == projected}


class StackData:
    """Lecturas de solo consulta dentro de los contenedores del stack."""

    def __init__(self, project: str):
        self.project = project

    def container(self, service: str) -> str:
        running = [item for item in compose_containers(self.project, service)
                   if item["state"] == "running"]
        if len(running) != 1:
            raise Lab05Error(f"se esperaba un contenedor {service} en ejecución")
        return running[0]["id"]

    def closed_orders(self, start: str, end: str) -> set[int]:
        output = run(["docker", "exec", "-u", "postgres", self.container("postgres"),
                      "psql", "-X", "-A", "-t", "-v", "ON_ERROR_STOP=1",
                      "-d", "prometeo_operation", "-c", postgres_sql(start, end)]).stdout
        return parse_ids(output.decode("utf-8"))

    def projected_sales(self, start: str, end: str) -> set[int]:
        # El script viaja como $0 de sh: las credenciales se expanden dentro del
        # contenedor y nunca pasan por la línea de órdenes del host.
        shell = ('mongosh --quiet --host 127.0.0.1 --username "$REPORTS_MONGO_USER" '
                 '--password "$REPORTS_MONGO_PASSWORD" '
                 '--authenticationDatabase "$REPORTS_MONGO_DATABASE" '
                 '"$REPORTS_MONGO_DATABASE" --eval "$0"')
        output = run(["docker", "exec", self.container("mongo"), "sh", "-c", shell,
                      mongo_script(start, end)]).stdout.decode("utf-8").strip()
        return {int(value) for value in json.loads(output.splitlines()[-1])}

    def queue_depth(self) -> dict | None:
        result = run(["docker", "exec", self.container("rabbitmq"), "rabbitmqctl", "-q",
                      "list_queues", "-p", VHOST, "name", "messages", "consumers"], check=False)
        for line in result.stdout.decode("utf-8").splitlines():
            parts = line.split()
            if len(parts) == 3 and parts[0] == QUEUE:
                return {"messages": int(parts[1]), "consumers": int(parts[2])}
        return None


def converge(data, start: str, end: str, log: EventLog, *, wait: float, interval=5.0,
             sleep=time.sleep, monotonic=time.monotonic) -> dict:
    started = monotonic()
    while True:
        result = compare(data.closed_orders(start, end), data.projected_sales(start, end))
        result["elapsed_s"] = round(monotonic() - started, 3)
        result["queue"] = data.queue_depth()
        log.write("comparison", window={"from": start, "to": end}, **result)
        if result["consistent"] or monotonic() - started >= wait:
            return result
        sleep(interval)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    add_stack_arguments(parser)
    parser.add_argument("--from", dest="start", type=checked_timestamp, required=True)
    parser.add_argument("--to", dest="end", type=checked_timestamp, required=True)
    parser.add_argument("--wait", type=float, default=0.0,
                        help="Segundos máximos esperando a que reportes converja")
    parser.add_argument("--interval", type=float, default=5.0)
    parser.add_argument("--log", type=Path, help="Archivo JSONL (por defecto, en .local/lab06)")
    args = parser.parse_args(argv)
    if args.start >= args.end:
        parser.error("--from debe ser anterior a --to")
    try:
        stack = Stack(args.stack_dir, args.local_dir)
        log = EventLog(args.log or private_log_path(stack, "compare-sales"))
        result = converge(StackData(stack.project), args.start, args.end, log,
                          wait=args.wait, interval=args.interval)
        return 0 if result["consistent"] else 1
    except Lab05Error as error:
        print(f"Error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
