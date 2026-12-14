#!/usr/bin/env python3
"""Render the existing C&C model with centered labels and collision checks."""

import ctypes as C
from ctypes.util import find_library
from functools import lru_cache
from html import escape
from pathlib import Path
import json
import math

BASE = Path(__file__).resolve().parent
SVG_DIR = Path("/tmp/opencode")  # SVG intermedio: fuera del repositorio
W, H = 6000, 5900
BG, FG = "#111111", "#ededed"
model = json.loads((BASE / "prometeo-cc-final.modelo.json").read_text())
nodes, ports, connections = model["nodes"], model["ports"], model["connectors"]
topology = [(c["id"], c["required"], c["provided"], c["type"], c["roles"]) for c in connections]


class FontMetrics:
    """Measure labels with the Pango font stack used by rsvg-convert."""
    def __init__(self):
        self.ca = C.CDLL(find_library("cairo"))
        self.pa = C.CDLL(find_library("pango-1.0"))
        self.pc = C.CDLL(find_library("pangocairo-1.0"))
        self.ca.cairo_image_surface_create.argtypes = [C.c_int, C.c_int, C.c_int]
        self.ca.cairo_image_surface_create.restype = C.c_void_p
        self.ca.cairo_create.argtypes = [C.c_void_p]
        self.ca.cairo_create.restype = C.c_void_p
        self.pc.pango_cairo_create_layout.argtypes = [C.c_void_p]
        self.pc.pango_cairo_create_layout.restype = C.c_void_p
        self.pa.pango_font_description_new.restype = C.c_void_p
        self.pa.pango_font_description_set_family.argtypes = [C.c_void_p, C.c_char_p]
        self.pa.pango_font_description_set_absolute_size.argtypes = [C.c_void_p, C.c_double]
        self.pa.pango_layout_set_font_description.argtypes = [C.c_void_p, C.c_void_p]
        self.pa.pango_layout_set_text.argtypes = [C.c_void_p, C.c_char_p, C.c_int]
        self.pa.pango_layout_get_pixel_size.argtypes = [C.c_void_p, C.POINTER(C.c_int), C.POINTER(C.c_int)]
        self.pa.pango_font_description_free.argtypes = [C.c_void_p]
        self.surface = self.ca.cairo_image_surface_create(0, 1, 1)
        self.context = self.ca.cairo_create(self.surface)
        self.layout = self.pc.pango_cairo_create_layout(self.context)

    @lru_cache(maxsize=None)
    def width(self, value, size):
        desc = self.pa.pango_font_description_new()
        self.pa.pango_font_description_set_family(desc, b"DejaVu Sans")
        self.pa.pango_font_description_set_absolute_size(desc, size * 1024.0)
        self.pa.pango_layout_set_font_description(self.layout, desc)
        self.pa.pango_layout_set_text(self.layout, value.encode(), -1)
        width, height = C.c_int(), C.c_int()
        self.pa.pango_layout_get_pixel_size(self.layout, C.byref(width), C.byref(height))
        self.pa.pango_font_description_free(desc)
        return width.value


metrics = FontMetrics()


def text(x, y, value, size=28, anchor="middle", color=FG, bold=False):
    return (f'<text x="{x:.2f}" y="{y:.2f}" text-anchor="{anchor}" '
            f'font-size="{size}" fill="{color}" font-weight="{700 if bold else 400}">'
            f'{escape(value)}</text>')


def label(cx, cy, value, size=28, pad=22):
    lines = value.split("\n")
    width = max(metrics.width(line, size) for line in lines) + 2 * pad
    height = len(lines) * (size + 12) + 16
    return dict(x=cx-width/2, y=cy-height/2, w=width, h=height,
                cx=cx, cy=cy, text=value, size=size)


def draw_label(item):
    x, y, w, h = (item[k] for k in ("x", "y", "w", "h"))
    out = [f'<rect x="{x:.2f}" y="{y:.2f}" width="{w:.2f}" height="{h:.2f}" fill="{BG}" rx="4"/>']
    lines = item["text"].split("\n")
    first = item["cy"] - (len(lines)-1) * (item["size"]+12) / 2
    for i, line in enumerate(lines):
        out.append(f'<text x="{item["cx"]:.2f}" y="{first+i*(item["size"]+12):.2f}" '
                   f'text-anchor="middle" dominant-baseline="central" '
                   f'font-size="{item["size"]}" fill="{FG}">{escape(line)}</text>')
    return "".join(out)


def overlaps(a, b, gap=0):
    return (a["x"] < b["x"]+b["w"]+gap and b["x"] < a["x"]+a["w"]+gap
            and a["y"] < b["y"]+b["h"]+gap and b["y"] < a["y"]+a["h"]+gap)


def segments(points):
    return list(zip(points, points[1:]))


def at_fraction(points, fraction):
    remaining = sum(math.dist(a, b) for a, b in segments(points)) * fraction
    for index, (a, b) in enumerate(segments(points)):
        length = math.dist(a, b)
        if remaining <= length or index == len(points)-2:
            t = remaining / length
            return (a[0]+(b[0]-a[0])*t, a[1]+(b[1]-a[1])*t,
                    0 if a[1] == b[1] else 90, index)
        remaining -= length
    raise AssertionError("Empty connector")


def segment_hits(a, b, box, gap=0):
    left, right = box["x"]-gap, box["x"]+box["w"]+gap
    top, bottom = box["y"]-gap, box["y"]+box["h"]+gap
    if a[0] == b[0]:
        return left < a[0] < right and max(min(a[1], b[1]), top) < min(max(a[1], b[1]), bottom)
    return top < a[1] < bottom and max(min(a[0], b[0]), left) < min(max(a[0], b[0]), right)


# Only geometry changes: names, types, ownership, roles and attachments are kept.
layout = {
    "operational": (1700,280,650,220), "administrative": (3100,280,650,220),
    "gateway": (1200,1200,1400,250), "realtime": (4500,1200,1050,250),
    "identity": (500,2100,800,260), "catalog": (1900,2100,800,260),
    "operation": (3300,2100,800,260), "reports": (4700,2100,800,260),
    "identity_db": (550,2720,700,260), "catalog_db": (1950,2720,700,260),
    "operation_db": (3350,2720,700,260), "reports_db": (4750,2720,700,260),
    "broker": (1800,3300,1600,340), "sync": (4500,3700,1250,520),
    "identity_copy": (550,4970,700,300), "catalog_copy": (1950,4970,700,300),
    "operation_copy": (3350,4970,700,300), "reports_copy": (4750,4970,700,300),
}
for key, values in layout.items():
    nodes[key].update(zip(("x","y","w","h"), values))


def place_port(key, side, offset, dx=0, dy=0):
    p = ports[key]
    for obsolete in ("lx", "ly", "anchor", "size"):
        p.pop(obsolete, None)
    n = nodes[p["owner"]]
    value = f'{p["name"]} [{p["role"]}]'
    width = metrics.width(value, 22)+28
    if side in ("top", "bottom"):
        x = n["x"]+offset
        y = n["y"] if side == "top" else n["y"]+n["h"]
        lx, ly = x, y-44 if side == "top" else y+44
    else:
        x = n["x"] if side == "left" else n["x"]+n["w"]
        y = n["y"]+offset
        lx = x-26-width/2 if side == "left" else x+26+width/2
        ly = y-32
    p.update(x=x, y=y, side=side, label=label(lx+dx, ly+dy, value, 22, 14))


for key, side, offset in [
    ("co_http","bottom",130), ("co_rt","bottom",500),
    ("ca_http","bottom",100), ("ca_rt","bottom",530),
    ("gw_co","top",350), ("gw_ca","top",950),
    ("rt_co","top",200), ("rt_ca","top",750),
    ("id_events","right",190), ("cat_events","right",190),
    ("op_events","left",190), ("rep_events","left",190),
    ("rt_events","right",140), ("broker_identity","left",100),
    ("broker_catalog","top",400), ("broker_operation","top",1200),
    ("broker_reports","right",150), ("broker_realtime","right",260),
    ("id_copy_read","bottom",350), ("cat_copy_read","left",220),
    ("op_copy_read","bottom",350), ("rep_copy_read","bottom",350),
    ("sync_identity","left",90), ("sync_catalog","left",210),
    ("sync_operation","left",330), ("sync_reports","top",900),
    ("sync_d1","bottom",100), ("sync_kv","bottom",1000),
]:
    place_port(key, side, offset)
for name, offset in [("identity",200), ("catalog",520), ("operation",840), ("reports",1160)]:
    place_port("gw_"+name, "bottom", offset)
    place_port(name+"_api", "top", 400)
    place_port(name+"_db", "bottom", 400)
    place_port(name+"_db_service", "top", 350)
for name in ["identity_copy","catalog_copy","operation_copy","reports_copy"]:
    place_port(name+"_api", "top", 350)

routes = {
    "C01": [(1830,850),(1550,850)],
    "C02": [(3200,700),(2150,700)],
    "C03": [(2200,1000),(4700,1000)],
    "C04": [(3630,650),(5250,650)],
    "C05": [(1400,1820),(900,1820)],
    "C06": [(1720,1900),(2300,1900)],
    "C07": [(2040,1700),(3700,1700)],
    "C08": [(2360,1580),(5100,1580)],
    "C14": [(1500,2290),(1500,3400)],
    "C15": [(2850,2290),(2850,3190),(2200,3190)],
    "C16": [(3150,2290),(3150,3070),(3000,3070)],
    "C17": [(4500,2290),(4500,3450)],
    "C18": [(5750,1340),(5750,3560)],
    "C19": [(900,3790)],
    "C20": [(1350,3910),(1350,2940)],
    "C21": [(3900,4030),(3900,3100),(3700,3100)],
    "C22": [(5400,3630),(5100,3630)],
    "C23": [(4600,4580),(900,4580)],
    "C24": [(4600,4580),(2300,4580)],
    "C25": [(4600,4580),(3700,4580)],
    "C26": [(5500,4595),(5100,4595)],
}
protocol_text = {
    "HTTPS / TLS": "«HTTPS(TLS)»", "WebSocket / WSS": "«WebSocket(WSS)»",
    "PostgreSQL / TLS": "«PostgreSQL / TLS»", "MongoDB Wire / TLS": "«MongoDB Wire / TLS»",
    "AMQP 0-9-1 / TLS": "«AMQP(TLS)»",
    "HTTPS / D1 REST API": "«HTTPS(TLS) / D1 REST API»",
    "HTTPS / Workers KV REST API": "«HTTPS(TLS)»\nWorkers KV REST API",
}
for c in connections:
    a, b = ports[c["required"]], ports[c["provided"]]
    c["points"] = [(a["x"],a["y"]), *routes.get(c["id"],[]), (b["x"],b["y"])]
    assert all(a[0] == b[0] or a[1] == b[1] for a,b in segments(c["points"])), c["id"]
    x, y, _, index = at_fraction(c["points"], 0.5)
    c.update(label=label(x,y,protocol_text[c["type"]]), label_fraction=0.5,
             middle_segment=index, group="d1" if c["id"] in ("C23","C24","C25") else None)


def find_collisions():
    problems = []
    for c in connections:
        box = c["label"]
        for key, n in nodes.items():
            if overlaps(box,n,14):
                problems.append(f'{c["id"]}: protocol overlaps node {key}')
        for key, p in ports.items():
            if overlaps(box,p["label"],12):
                problems.append(f'{c["id"]}: protocol overlaps port label {key}')
        a,b = segments(c["points"])[c["middle_segment"]]
        for other in connections:
            if other is c:
                continue
            for u,v in segments(other["points"]):
                shared = c["group"] and c["group"] == other["group"]
                collinear = a[0] == b[0] == u[0] == v[0] or a[1] == b[1] == u[1] == v[1]
                if shared and collinear:
                    continue
                if segment_hits(u,v,box,10):
                    problems.append(f'{c["id"]}: protocol overlaps wire {other["id"]}')
                    break
    for i,c in enumerate(connections):
        for d in connections[i+1:]:
            if overlaps(c["label"],d["label"],14):
                problems.append(f'{c["id"]}: protocol overlaps protocol {d["id"]}')
    items = list(ports.items())
    for i,(key,p) in enumerate(items):
        for other_key,q in items[i+1:]:
            if overlaps(p["label"],q["label"],12):
                problems.append(f'Port labels overlap: {key}, {other_key}')
        for node_key,n in nodes.items():
            if overlaps(p["label"],n,6):
                problems.append(f'Port {key}: label overlaps node {node_key}')
        for c in connections:
            if key in (c["required"],c["provided"]):
                continue
            if any(segment_hits(a,b,p["label"],8) for a,b in segments(c["points"])):
                problems.append(f'Port {key}: label overlaps wire {c["id"]}')
    return sorted(set(problems))


def choose_assemblies():
    used = []
    forbidden = list(nodes.values())+[p["label"] for p in ports.values()]+[c["label"] for c in connections]
    for c in connections:
        candidates = []
        if c["group"] == "d1":
            candidates.append((c["points"][-1][0],4775,90,0.95))
        for f in sorted([i/100 for i in range(8,93)], key=lambda x: abs(x-0.5)):
            x,y,angle,_ = at_fraction(c["points"],f)
            candidates.append((x,y,angle,f))
        for x,y,angle,fraction in candidates:
            box = dict(x=x-15,y=y-15,w=30,h=30)
            if any(overlaps(box,item,16) for item in forbidden):
                continue
            if any(math.dist((x,y),(a["x"],a["y"])) < 55 for a in used):
                continue
            if any(math.dist((x,y),p) < 35 for p in c["points"]):
                continue
            if any(
                segment_hits(a,b,box,14)
                for other in connections
                if other is not c and not (c["group"] and c["group"] == other["group"])
                for a,b in segments(other["points"])
            ):
                continue
            if c["group"] == "d1" and y == 4775:
                total = sum(math.dist(a,b) for a,b in segments(c["points"]))
                fraction = 1 - (c["points"][-1][1] - y) / total
            c["assembly"] = dict(x=x,y=y,angle=angle,path_fraction=fraction)
            used.append(c["assembly"])
            break
        else:
            raise AssertionError(f'No safe interface marker position for {c["id"]}')


assert len(nodes) == 18 and len(ports) == 48 and len(connections) == 25
assert topology == [(c["id"],c["required"],c["provided"],c["type"],c["roles"]) for c in connections]
collisions = find_collisions()
if collisions:
    print("\n".join(collisions))
    raise SystemExit(f"Layout rejected: {len(collisions)} label collisions.")
choose_assemblies()

svg = [
    f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}">',
    "<title>Prometeo — Componentes y conectores, revisión de legibilidad</title>",
    "<desc>Mismos 18 componentes. Protocolos en el punto medio de cada recorrido, "
    "puertos espaciados y etiquetas comprobadas geométricamente.</desc>",
    "<style>text{font-family:'DejaVu Sans',sans-serif}"
    "path,polyline,rect,ellipse,circle{vector-effect:non-scaling-stroke}</style>",
    f'<rect width="{W}" height="{H}" fill="{BG}"/>',
    text(90,75,"PROMETEO · COMPONENTES Y CONECTORES",44,"start",bold=True),
    text(90,126,"Arquitectura propuesta · servicios locales · RabbitMQ: publicación–suscripción y petición/respuesta · copia periódica a Cloudflare",29,"start","#bcbcbc"),
    '<rect x="60" y="170" width="5880" height="4270" fill="none" stroke="#ededed" stroke-width="1.6"/>',
    text(100,218,"RED LOCAL DEL RESTAURANTE",30,"start"),
    '<rect x="120" y="1050" width="5760" height="3290" fill="none" stroke="#777777" stroke-width="1.3" stroke-dasharray="10 8"/>',
    draw_label(label(650,1050,"Servidor local · componentes de ejecución",27)),
    '<rect x="60" y="4800" width="5880" height="800" fill="none" stroke="#ededed" stroke-width="1.6"/>',
    text(100,4850,"CLOUDFLARE · SOLO COPIAS",30,"start"),
]
for c in connections:
    coords = " ".join(f"{x},{y}" for x,y in c["points"])
    svg += [
        f'<polyline points="{coords}" fill="none" stroke="{BG}" stroke-width="10" stroke-linejoin="round"/>',
        f'<polyline points="{coords}" fill="none" stroke="{FG}" stroke-width="2.1" stroke-linejoin="round"/>',
    ]
for x in [900,2300,3700,4600]:
    svg.append(f'<circle cx="{x}" cy="4580" r="5" fill="{FG}"/>')
for c in connections:
    a = c["assembly"]
    svg.append(f'<g transform="translate({a["x"]:.2f},{a["y"]:.2f}) rotate({a["angle"]})">'
               f'<circle r="9" fill="{BG}" stroke="{FG}" stroke-width="1.7"/>'
               f'<path d="M0,-15 A15,15 0 0 1 0,15" fill="none" stroke="{FG}" stroke-width="1.7"/></g>')
for n in nodes.values():
    x,y,w,h = (n[k] for k in ("x","y","w","h"))
    cx = x+w/2
    if n["cylinder"]:
        r = 38
        svg += [
            f'<path d="M{x},{y+r} A{w/2},{r} 0 0 1 {x+w},{y+r} V{y+h-r} A{w/2},{r} 0 0 1 {x},{y+h-r} Z" fill="{BG}" stroke="{FG}" stroke-width="1.8"/>',
            f'<ellipse cx="{cx}" cy="{y+r}" rx="{w/2}" ry="{r}" fill="{BG}" stroke="{FG}" stroke-width="1.8"/>',
        ]
        start = y+(130 if h <= 260 else 150)
    else:
        svg.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{BG}" stroke="{FG}" stroke-width="1.8"/>')
        start = y+h/2-38
    svg += [text(cx,start,n["name"],34,bold=True),
            text(cx,start+47,f'«{n["type"]}»',28),
            text(cx,start+91,n["detail"],28,color="#c7c7c7")]
for p in ports.values():
    svg.append(f'<rect x="{p["x"]-12}" y="{p["y"]-12}" width="24" height="24" fill="{BG}" stroke="{FG}" stroke-width="1.8"/>')
for c in connections:
    svg.append(draw_label(c["label"]))
for p in ports.values():
    svg.append(draw_label(p["label"]))
svg += [
    text(170,4290,"Operación recibe el catálogo mediante eventos. No hay llamada directa Catálogo–Operación.",27,"start","#bcbcbc"),
    text(170,4340,"Toda comunicación entre servicios es solo RabbitMQ (AMQP 0-9-1/TLS), incluidas la validación de sesiones y los permisos como petición/respuesta.",27,"start","#bcbcbc"),
    text(170,4390,"No hay HTTP entre servicios ni mTLS. HTTPS y WSS son solo de clientes: HTTPS hacia el gateway y WSS directo al servicio de tiempo real.",27,"start","#bcbcbc"),
    text(110,5420,"D1: copias SQL con semántica SQLite. Workers KV: copia NoSQL clave–valor de documentos serializados.",28,"start"),
    text(110,5470,"Copia lógica unidireccional; no representa replicación nativa PostgreSQL/MongoDB ni ejecución del negocio en la nube.",28,"start"),
    text(110,5520,"Versiones, transformación de datos, consistencia de la copia y recuperación se detallan fuera de esta vista.",27,"start","#bcbcbc"),
    '<line x1="60" y1="5680" x2="5940" y2="5680" stroke="#888888" stroke-width="1"/>',
    text(90,5730,"CONVENCIONES",28,"start",bold=True),
    f'<rect x="95" y="5760" width="24" height="24" fill="{BG}" stroke="{FG}" stroke-width="1.8"/>',
    text(145,5782,"Puerto nombrado · P: provisto · R: requerido",27,"start"),
    f'<line x1="1330" y1="5774" x2="1500" y2="5774" stroke="{FG}" stroke-width="1.8"/>',
    f'<circle cx="1415" cy="5774" r="9" fill="{BG}" stroke="{FG}" stroke-width="1.7"/>',
    f'<path d="M1415,5759 A15,15 0 0 1 1415,5789" fill="none" stroke="{FG}" stroke-width="1.7"/>',
    text(1530,5782,"Interfaces ensambladas / attachment",27,"start"),
    text(3000,5782,"«tipo»: protocolo en el punto medio de su conexión",27,"start"),
    text(90,5835,"P/R indica dependencia de interfaz, no el sentido de cada mensaje. Los protocolos pueden ser bidireccionales.",27,"start","#bcbcbc"),
    text(90,5880,"Los cruces no conectan líneas. Solo puertos y uniones marcadas constituyen attachments. Puertos ≠ números TCP.",26,"start","#bcbcbc"),
    "</svg>",
]
model.update(canvas=dict(width=W,height=H),
             layout_checks=dict(protocol_midpoints=True,label_collisions=0,topology_preserved=True))
SVG_DIR.mkdir(exist_ok=True)
(SVG_DIR/"prometeo-cc-final.svg").write_text("\n".join(svg),encoding="utf-8")
(BASE/"prometeo-cc-final.modelo.json").write_text(json.dumps(model,ensure_ascii=False,indent=2),encoding="utf-8")
print("Generated 18 components, 48 ports and 25 connectors; topology preserved (no direct realtime-identity).")
print("All protocol labels are at path fraction 0.5; no label collisions detected.")
