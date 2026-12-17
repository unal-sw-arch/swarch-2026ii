"""Summarizes one failover run: timeline, failed requests and lost writes.

Usage: python3 k8s/analizar-failover.py <run folder> <fault time ISO>
"""
import csv
import json
import sys
from datetime import datetime

folder, fault_text = sys.argv[1], sys.argv[2]


def parse(text):
    return datetime.fromisoformat(text.replace("Z", "+00:00"))


fault = parse(fault_text)
rows = list(csv.DictReader(open(f"{folder}/cliente.csv")))
events = [json.loads(line) for line in open(f"{folder}/monitor.log") if line.startswith("{")]
stored = {int(line) for line in open(f"{folder}/opiniones-en-bd.txt") if line.strip()}


def first_event(name):
    for event in events:
        if event["event"] == name and parse(event["time"]) >= fault:
            return parse(event["time"])
    return None


def seconds(moment):
    return f"{(moment - fault).total_seconds():6.2f} s" if moment else "   no ocurrió"


def finished(row):
    return datetime.fromtimestamp(parse(row["time"]).timestamp() + int(row["latency_ms"]) / 1000, fault.tzinfo)


def ok(row):
    return row["status"] == ("201" if row["operation"] == "write" else "200")


after = [r for r in rows if parse(r["time"]) >= fault]
failed = [r for r in after if not ok(r)]
first_failed = parse(failed[0]["time"]) if failed else None
last_failed = parse(failed[-1]["time"]) if failed else None
first_read = next((finished(r) for r in after if r["operation"] == "read" and ok(r) and (not last_failed or parse(r["time"]) > last_failed)), None)
first_write = next((finished(r) for r in after if r["operation"] == "write" and ok(r) and (not last_failed or parse(r["time"]) > last_failed)), None)

print(f"Falla inyectada:                         {fault_text}")
print(f"Primer chequeo fallido del monitor:      {seconds(first_event('primary_check_failed'))}")
print(f"Falla detectada (3 chequeos fallidos):   {seconds(first_event('failure_detected'))}")
print(f"Primario anterior aislado (fencing):     {seconds(first_event('old_primary_fenced'))}")
print(f"Réplica promovida:                       {seconds(first_event('standby_promoted'))}")
print(f"Service catalog-db apunta a la réplica:  {seconds(first_event('route_switched'))}")
print(f"Primera petición fallida del cliente:    {seconds(first_failed)}")
print(f"Última petición fallida del cliente:     {seconds(last_failed)}")
print(f"Primera lectura correcta (respuesta):    {seconds(first_read)}")
print(f"Primera escritura correcta (respuesta):  {seconds(first_write)}")
done = sorted(parse(r["time"]).timestamp() + int(r["latency_ms"]) / 1000 for r in rows if ok(r))
gap = max((b - a, a) for a, b in zip(done, done[1:]))
print(f"Mayor tiempo sin respuestas correctas:   {gap[0]:6.2f} s (desde {gap[1] - fault.timestamp():.2f} s)")
print()
reads = [r for r in rows if r["operation"] == "read"]
writes = [r for r in rows if r["operation"] == "write"]
print(f"Peticiones del cliente: {len(rows)} ({len(reads)} lecturas, {len(writes)} escrituras)")
print(f"Fallidas después de la falla: {len(failed)} "
      f"({sum(r['operation'] == 'read' for r in failed)} lecturas, {sum(r['operation'] == 'write' for r in failed)} escrituras)")
print()
acknowledged = {int(r["user_id"]) for r in writes if ok(r)}
not_acknowledged = {int(r["user_id"]) for r in writes if not ok(r)}
lost = acknowledged - stored
print(f"Escrituras confirmadas al cliente (201): {len(acknowledged)}")
print(f"Confirmadas que están en la base activa después de la falla: {len(acknowledged & stored)}")
print(f"Confirmadas PERDIDAS: {len(lost)} {sorted(lost)[:10]}")
print(f"Escrituras sin confirmar que igual quedaron guardadas: {len(not_acknowledged & stored)} (el cliente puede reintentarlas sin duplicar: una opinión por usuario)")
