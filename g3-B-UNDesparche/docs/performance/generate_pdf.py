#!/usr/bin/env python3
"""Build the autonomous Spanish Lab 5 throttling report from shared evidence."""
from __future__ import annotations

import csv
import os
import re
from datetime import datetime, timedelta, timezone
from html import escape
from pathlib import Path

from reportlab.lib import colors
from reportlab.lib.enums import TA_CENTER, TA_JUSTIFY, TA_LEFT
from reportlab.lib.pagesizes import letter
from reportlab.lib.styles import ParagraphStyle, getSampleStyleSheet
from reportlab.lib.units import inch
from reportlab.platypus import (
    Image, KeepTogether, PageBreak, Paragraph, Preformatted, SimpleDocTemplate,
    Spacer, Table, TableStyle,
)

ROOT = Path(__file__).resolve().parents[2]
EVIDENCE = ROOT / "docs" / "performance" / "evidence"
OUT = ROOT / "output" / "pdf" / "undesparche-lab-05-throttling.pdf"
COMMON = EVIDENCE / "sweep-summary-common.csv"
RAW_SUMMARY = EVIDENCE / "sweep-summary.csv"
PILOT = EVIDENCE / "jmeter-results-2026-12-07.jtl"
PR_FILE = ROOT / "docs" / "performance" / "pr-url.txt"
EXCLUDED = EVIDENCE / "excluded-runs.csv"

BLUE = colors.HexColor("#203B57")
GREEN = colors.HexColor("#24734B")
PALE = colors.HexColor("#EAF0F5")
GRID = colors.HexColor("#B9C3CC")
TEXT = colors.HexColor("#202833")
MUTED = colors.HexColor("#596675")

styles = getSampleStyleSheet()
styles.add(ParagraphStyle(
    name="Inst", fontName="Times-Bold", fontSize=11, leading=15,
    alignment=TA_CENTER, textColor=BLUE,
))
styles.add(ParagraphStyle(
    name="InstSmall", fontName="Times-Roman", fontSize=9, leading=12,
    alignment=TA_CENTER, textColor=MUTED,
))
styles.add(ParagraphStyle(
    name="BodyLab", parent=styles["BodyText"], fontName="Times-Roman",
    fontSize=9, leading=12.3, alignment=TA_JUSTIFY, textColor=TEXT,
    spaceAfter=5,
))
styles.add(ParagraphStyle(
    name="SmallLab", parent=styles["BodyText"], fontName="Times-Roman",
    fontSize=7.3, leading=9.2, textColor=TEXT, spaceAfter=3,
))
styles.add(ParagraphStyle(
    name="TinyLab", parent=styles["BodyText"], fontName="Times-Roman",
    fontSize=6.1, leading=7.4, textColor=TEXT,
))
styles.add(ParagraphStyle(
    name="CaptionLab", parent=styles["Italic"], fontName="Times-Italic",
    fontSize=7.7, leading=9.5, alignment=TA_CENTER, textColor=MUTED,
    spaceBefore=3, spaceAfter=6,
))
styles.add(ParagraphStyle(
    name="SectionLab", parent=styles["Heading1"], fontName="Times-Bold",
    fontSize=13, leading=16, textColor=BLUE, spaceBefore=4, spaceAfter=3,
))
styles.add(ParagraphStyle(
    name="SubLab", parent=styles["Heading2"], fontName="Times-Bold",
    fontSize=10, leading=12, textColor=BLUE, spaceBefore=5, spaceAfter=3,
))
styles.add(ParagraphStyle(
    name="CoverTitle", parent=styles["Title"], fontName="Times-Bold",
    fontSize=20, leading=25, alignment=TA_CENTER, textColor=TEXT,
    spaceBefore=10, spaceAfter=7,
))
styles.add(ParagraphStyle(
    name="CoverSub", parent=styles["Heading2"], fontName="Times-Italic",
    fontSize=13, leading=17, alignment=TA_CENTER, textColor=MUTED,
))
styles.add(ParagraphStyle(
    name="CodeLab", fontName="Courier", fontSize=7.3, leading=9.2,
    leftIndent=5, rightIndent=4, borderColor=GRID, borderWidth=.5,
    borderPadding=6, backColor=colors.HexColor("#F5F7F9"),
    spaceBefore=4, spaceAfter=6,
))
styles.add(ParagraphStyle(
    name="DraftBanner", fontName="Times-Bold", fontSize=9, leading=12,
    alignment=TA_CENTER, textColor=colors.HexColor("#9B1C1C"),
    backColor=colors.HexColor("#FDECEC"), borderColor=colors.HexColor("#B42318"),
    borderWidth=.8, borderPadding=7, spaceBefore=5, spaceAfter=7,
))


def P(text: str, style: str = "BodyLab") -> Paragraph:
    return Paragraph(text, styles[style])


def read_csv(path: Path) -> list[dict[str, str]]:
    if not path.exists():
        return []
    with path.open(encoding="utf-8-sig", newline="") as stream:
        return list(csv.DictReader(stream))


def get_pr_url() -> str | None:
    url = os.environ.get("LAB5_PR_URL", "").strip()
    if not url and os.environ.get("LAB5_DRAFT") == "1":
        return None
    if not url and PR_FILE.exists():
        url = PR_FILE.read_text(encoding="utf-8").strip()
    if not re.fullmatch(r"https://github\.com/[^\s]+/pull/\d+", url):
        raise SystemExit(
            "Final mode requires a real Lab 5 PR URL in LAB5_PR_URL or docs/performance/pr-url.txt. Use LAB5_DRAFT=1 only for a visibly watermarked review draft."
        )
    return url


def display_url(url: str) -> str:
    # Insert visual line breaks after slashes while preserving the full clickable URL.
    visible = escape(url).replace("/", "/<br/>")
    return f'<link href="{escape(url, quote=True)}" color="#203B57">{visible}</link>'


def date_range() -> str:
    cot = timezone(timedelta(hours=-5), name="COT")
    common_groups = {
        (r.get("profile", ""), r.get("variant", ""), r.get("post_threads", ""),
         r.get("target_posts_per_second", ""), r.get("ramp_seconds", ""),
         r.get("stable_seconds", ""))
        for r in read_csv(COMMON)
    }
    excluded_ids = {r.get("run_id") for r in read_csv(EXCLUDED)}
    valid_ids = set()
    for r in read_csv(RAW_SUMMARY):
        key = (r.get("profile", ""), r.get("variant", ""), r.get("post_threads", ""),
               r.get("target_posts_per_second", ""), r.get("ramp_seconds", ""),
               r.get("stable_seconds", ""))
        if (key in common_groups
                and r.get("run_id") not in excluded_ids
                and str(r.get("end_to_end_reconciled", "")).lower() == "true"
                and r.get("jmeter_exit", "0") == "0"):
            valid_ids.add(r.get("run_id"))
    stamps = []
    ends = []
    import json
    for run_id in valid_ids:
        if not run_id:
            continue
        path = EVIDENCE / f"{run_id}-manifest.json"
        try:
            item = json.loads(path.read_text(encoding="utf-8-sig"))
            if item.get("jmeter_test_start_epoch_ms"):
                stamps.append(int(item["jmeter_test_start_epoch_ms"]))
                ends.append(int(item.get("reference_window_end_epoch_ms", item["jmeter_test_start_epoch_ms"])))
        except (ValueError, OSError, TypeError):
            continue
    if not stamps:
        return "Fecha de ejecución: no registrada"
    start = datetime.fromtimestamp(min(stamps) / 1000, timezone.utc).astimezone(cot)
    end = datetime.fromtimestamp(max(ends) / 1000, timezone.utc).astimezone(cot)
    if start.date() == end.date():
        return f"Ejecuciones JMeter válidas: {start:%d/%m/%Y %H:%M} - {end:%H:%M} COT ({len(stamps)} corridas)"
    return f"Ejecuciones JMeter válidas: {start:%d/%m/%Y %H:%M} - {end:%d/%m/%Y %H:%M} COT ({len(stamps)} corridas)"


def draft_label(pr_url: str | None):
    if pr_url:
        return P("<b>Pull Request del Lab 5</b><br/>" + display_url(pr_url), "SmallLab")
    return P("<b>BORRADOR — pendiente de URL del PR del Lab 5</b>", "DraftBanner")


def table(rows, widths, font_size=7.4, header=True, repeat=1):
    cooked = []
    body_cell_style = ParagraphStyle(
        "TableBody", parent=styles["SmallLab"], fontName="Times-Roman",
        fontSize=font_size, leading=font_size + 1.5,
    )
    header_cell_style = ParagraphStyle(
        "TableHeader", parent=styles["SmallLab"], fontName="Times-Bold",
        fontSize=font_size, leading=font_size + 1.5, textColor=BLUE,
    )
    for r_i, row in enumerate(rows):
        cooked.append([
            cell if isinstance(cell, (Paragraph, Image)) else Paragraph(
                str(cell), header_cell_style if r_i == 0 and header else body_cell_style
            )
            for cell in row
        ])
    t = Table(cooked, colWidths=widths, repeatRows=repeat if header else 0, hAlign="LEFT")
    commands = [
        ("GRID", (0, 0), (-1, -1), .35, GRID),
        ("VALIGN", (0, 0), (-1, -1), "TOP"),
        ("LEFTPADDING", (0, 0), (-1, -1), 4),
        ("RIGHTPADDING", (0, 0), (-1, -1), 4),
        ("TOPPADDING", (0, 0), (-1, -1), 4),
        ("BOTTOMPADDING", (0, 0), (-1, -1), 4),
        ("ROWBACKGROUNDS", (0, 1 if header else 0), (-1, -1), [colors.white, colors.HexColor("#F6F8FA")]),
    ]
    if header:
        commands.extend([
            ("BACKGROUND", (0, 0), (-1, 0), PALE),
            ("TEXTCOLOR", (0, 0), (-1, 0), BLUE),
            ("FONTNAME", (0, 0), (-1, 0), "Times-Bold"),
        ])
    t.setStyle(TableStyle(commands))
    return t


def architecture_diagram():
    """ReportLab-native comparative C&C view, optimized for print size."""
    from reportlab.graphics.shapes import Drawing, Line, Polygon, Rect, String
    import math

    d = Drawing(500, 260)

    def box(x, y, w, h, label, fill="#F6F8FA", stroke="#405060", fs=8):
        d.add(Rect(x, y, w, h, rx=5, ry=5, fillColor=colors.HexColor(fill),
                   strokeColor=colors.HexColor(stroke), strokeWidth=.9))
        lines = label.split("\n")
        for i, line in enumerate(lines):
            d.add(String(x + w / 2, y + h / 2 + (len(lines) - 1) * 4 - i * 9,
                         line, fontName="Helvetica", fontSize=fs,
                         textAnchor="middle", fillColor=TEXT))

    def arrow(x1, y1, x2, y2, color="#405060", dash=None):
        d.add(Line(x1, y1, x2, y2, strokeColor=colors.HexColor(color),
                   strokeWidth=1.2, strokeDashArray=dash))
        a = math.atan2(y2 - y1, x2 - x1)
        r = 4.2
        pts = [x2, y2, x2-r*math.cos(a-.48), y2-r*math.sin(a-.48),
               x2-r*math.cos(a+.48), y2-r*math.sin(a+.48)]
        d.add(Polygon(pts, fillColor=colors.HexColor(color), strokeColor=colors.HexColor(color)))

    d.add(String(2, 239, "ANTES - flujo de suscripción sin limitador", fontName="Helvetica-Bold", fontSize=9, fillColor=BLUE))
    box(2, 199, 62, 24, "JMeter")
    box(108, 199, 82, 24, "Gateway")
    box(232, 199, 65, 24, "Events")
    box(365, 211, 105, 22, "EventsDB")
    box(365, 175, 105, 20, "RabbitMQ", fs=7)
    box(365, 139, 105, 20, "Notifications", fs=7)
    arrow(64, 211, 108, 211); arrow(190, 211, 232, 211)
    arrow(297, 213, 365, 222); arrow(297, 207, 365, 185)
    arrow(417, 175, 417, 159)
    d.add(String(2, 140, "DESPUÉS - Throttling en Gateway; GET /events/ conserva su flujo", fontName="Helvetica-Bold", fontSize=8.4, fillColor=BLUE))
    box(2, 89, 62, 27, "JMeter")
    box(108, 78, 82, 48, "Gateway\nLimitador 15/s", fill="#E7F3EB", stroke="#24734B", fs=7.5)
    box(232, 91, 65, 25, "Events")
    box(365, 107, 105, 22, "EventsDB")
    box(365, 70, 105, 20, "RabbitMQ", fs=7)
    box(365, 34, 105, 20, "Notifications", fs=7)
    arrow(64, 109, 108, 109)
    arrow(64, 96, 108, 96, color="#64748B", dash=[2, 2])
    arrow(190, 109, 232, 109)
    arrow(190, 96, 232, 96, color="#64748B", dash=[2, 2])
    arrow(297, 107, 365, 118); arrow(297, 99, 365, 80)
    arrow(417, 70, 417, 54)
    arrow(149, 78, 149, 45, color="#B42318")
    box(113, 19, 72, 23, "429 directo", fill="#FCE8E8", stroke="#B42318", fs=7)
    d.add(String(74, 115, "POST", fontName="Helvetica", fontSize=6, fillColor=GREEN))
    d.add(String(74, 87, "GET", fontName="Helvetica", fontSize=6, fillColor=MUTED))
    d.add(String(195, 115, "POST", fontName="Helvetica", fontSize=6, fillColor=GREEN))
    d.add(String(195, 87, "GET /events/", fontName="Helvetica", fontSize=6, fillColor=MUTED))
    d.scale(1, .92)
    d.height = 239
    return d


def footer(canvas, doc):
    canvas.saveState()
    w, _ = letter
    canvas.setStrokeColor(GRID)
    canvas.setLineWidth(.5)
    canvas.line(.65*inch, .53*inch, w-.65*inch, .53*inch)
    canvas.setFont("Times-Roman", 7.5)
    canvas.setFillColor(MUTED)
    canvas.drawString(.65*inch, .36*inch, "UNDesparche (g3-B) | Lab 5: Throttling | Arquitectura de Software 2026-II")
    canvas.drawRightString(w-.65*inch, .36*inch, f"Página {doc.page}")
    canvas.restoreState()


def metric_value(row, key):
    median = row.get(f"{key}_median", "")
    low = row.get(f"{key}_min", "")
    high = row.get(f"{key}_max", "")
    if median == "":
        return "n/d"
    return f"{median} [{low}-{high}]"


def inverse_percent_value(row, key):
    median = row.get(f"{key}_median", "")
    low = row.get(f"{key}_min", "")
    high = row.get(f"{key}_max", "")
    if median == "":
        return "n/d"
    try:
        return f"{100-float(median):.3f} [{100-float(high):.3f}-{100-float(low):.3f}]"
    except ValueError:
        return "n/d"


def result_rows(summary: list[dict[str, str]]):
    rows = [[
        "Variante", "Hilos\nPOST", "Rampa /\nestable", "n",
        "Media / p95 POST; p95 201/429 (ms)", "Intentos/s\n(mediana [rango])",
        "201/s\n(mediana [rango])", "% 429", "% fallos\ninesperados", "GET 200 / fallos (%)",
    ]]
    entries = [r for r in summary if r.get("profile") == "concurrency-sweep"]
    entries.sort(key=lambda r: (int(r.get("post_threads") or 0),
                                0 if r.get("variant") == "baseline" else 1))
    for r in entries:
        rows.append([
            r.get("variant", ""), r.get("post_threads", ""),
            f"{r.get('ramp_seconds','')} s / {r.get('stable_seconds','')} s",
            r.get("repetitions", ""),
            f"{metric_value(r,'mean_post_ms')} / {metric_value(r,'p95_post_ms')}; "
            f"{metric_value(r,'p95_201_ms')} / {metric_value(r,'p95_429_ms')}",
            metric_value(r, "attempts_per_second"),
            metric_value(r, "admitted_201_per_second"),
            metric_value(r, "rejected_percent"),
            metric_value(r, "unexpected_percent"),
            f"{metric_value(r,'get_200_percent')} / {inverse_percent_value(r,'get_200_percent')}",
        ])
    return rows


def target_rate_rows(summary: list[dict[str, str]]):
    rows = [["Variante", "Hilos POST", "Rampa / estable", "n",
             "Media / p95 POST (ms)", "p95 201 / 429 (ms)",
             "Intentos/s", "201/s", "% 429", "% fallos", "GET 200 / fallos (%)"]]
    entries = [r for r in summary if r.get("profile") == "target-30-post-s"]
    entries.sort(key=lambda r: 0 if r.get("variant") == "baseline" else 1)
    for r in entries:
        rows.append([
            r.get("variant", ""), r.get("post_threads", ""),
            f"{r.get('ramp_seconds','')} s / {r.get('stable_seconds','')} s",
            r.get("repetitions", ""),
            f"{metric_value(r,'mean_post_ms')} / {metric_value(r,'p95_post_ms')}",
            f"{metric_value(r,'p95_201_ms')} / {metric_value(r,'p95_429_ms')}",
            metric_value(r, "attempts_per_second"),
            metric_value(r, "admitted_201_per_second"),
            metric_value(r, "rejected_percent"), metric_value(r, "unexpected_percent"),
            f"{metric_value(r,'get_200_percent')} / {inverse_percent_value(r,'get_200_percent')}",
        ])
    return rows


def add_figure(story, path: Path, width=6.85*inch):
    if not path.exists():
        return False
    natural = Image(str(path))
    height = width * natural.imageHeight / natural.imageWidth
    img = Image(str(path), width=width, height=height)
    img.hAlign = "CENTER"
    story.append(img)
    return True


def build():
    pr_url = get_pr_url()
    results = read_csv(COMMON)
    if not results:
        raise SystemExit(f"Missing shared Lab 5 results: {COMMON}")
    doc = SimpleDocTemplate(
        str(OUT), pagesize=letter, rightMargin=.68*inch, leftMargin=.68*inch,
        topMargin=.62*inch, bottomMargin=.70*inch,
        title="UNDesparche - Lab 5 Throttling",
        author="Equipo g3-B UNDesparche",
        subject="Rendimiento y escalabilidad de suscripciones a eventos",
    )
    story = []

    # Portada compacta siguiendo la composición institucional del Lab 4.
    story += [Spacer(1, .38*inch), P("UNIVERSIDAD NACIONAL DE COLOMBIA - SEDE BOGOTÁ", "Inst"),
              P("Facultad de Ingeniería · Departamento de Ingeniería de Sistemas e Industrial", "InstSmall"),
              P("Arquitectura de Software · Semestre 2026-II", "InstSmall"), Spacer(1, .15*inch)]
    story.append(Table([[""]], colWidths=[6.95*inch], rowHeights=[1], style=TableStyle([("LINEBELOW", (0,0),(-1,-1),.8,BLUE)])))
    story += [Spacer(1, .25*inch), P("Informe de rendimiento y escalabilidad", "CoverTitle"),
              P("Throttling de suscripciones en UNDesparche", "CoverSub"),
              Spacer(1, .12*inch), P("Laboratorio 5 - Grupo g3-B", "InstSmall"),
              Spacer(1, .20*inch), P("<b>Integrantes</b>", "SmallLab")]
    for name in [
        "Deibyd Santiago Barragán Gaitán", "Jacobo Alzate Corredor",
        "Víctor Camilo Cañón Castellanos", "David Santiago Velásquez Gómez",
    ]:
        story.append(P(f"• {name}", "SmallLab"))
    story += [Spacer(1, .13*inch), P("<b>Resumen</b>", "SubLab"), P(
        "Este informe documenta la aplicación del patrón Throttling en el API Gateway y evalúa su efecto sobre las solicitudes de suscripción, el servicio Events, la persistencia en PostgreSQL y la cadena asíncrona de notificaciones. La línea base se reconstruye con el middleware omitido en el montaje de laboratorio; la variante activa admite hasta 15 solicitudes coincidentes en una ventana móvil de un segundo.",
        "BodyLab"), P(
        "Los resultados comparan siete niveles de concurrencia y una ráfaga de tasa objetivo independiente. Se hicieron tres repeticiones por variante entre 1 y 30 hilos; a 50 hilos se detuvo la escalada por CPU sostenida de Events y se conserva una corrida de referencia por variante. La lectura distingue los rechazos de la saturación observada.",
        "BodyLab"), P(f"{escape(date_range())}.", "CaptionLab"),
        draft_label(pr_url), PageBreak()]

    # 1. Equipo y entrega; 2. arquitectura y escenario.
    story += [P("1. Equipo y entrega", "SectionLab"), P(
        "Proyecto UNDesparche, grupo g3-B. Curso: Arquitectura de Software, Universidad Nacional de Colombia, 2026-II. Patrón evaluado: Throttling. Rama de trabajo del Lab 5: codex/lab-05-subscription-throttling. La presente memoria está destinada a Classroom. El enlace del PR corresponde al Lab 5.", "BodyLab"),
        draft_label(pr_url),
        P("Integrantes: Deibyd Santiago Barragán Gaitán, Jacobo Alzate Corredor, Víctor Camilo Cañón Castellanos y David Santiago Velásquez Gómez.", "BodyLab"),
        P("2. Arquitectura C&amp;C", "SectionLab"), architecture_diagram(),
        P("Figura 1. Comparación de los flujos C&C antes y después. El rechazo 429 se genera en Gateway antes de Events; las admisiones siguen a EventsDB y a RabbitMQ/Notifications. GET /events/ mantiene su ruta pública por Gateway.", "CaptionLab"),
        P("La vista posterior añade el limitador dentro del proceso Gateway. La ruta de confirmación asíncrona se conserva: Events publica el evento de suscripción en RabbitMQ y Notifications lo procesa. El detalle arquitectónico, más las vistas de capas, descomposición y despliegue, se enlaza desde docs/performance/README.md.", "BodyLab"),
        P("3. Patrón y táctica", "SectionLab"), P(
        "Throttling administra la admisión de trabajo en el punto de entrada común para reducir la carga que alcanza Events, PostgreSQL y RabbitMQ. El riesgo de sobrecarga motiva la táctica, pero por sí solo no demuestra que alguno de esos componentes sea un cuello de botella. Esa conclusión requiere una tendencia reproducible en latencia, caudal, errores o recursos al aumentar la carga.", "BodyLab"), P(
        "El rechazo temprano evita consultas, escrituras y publicaciones posteriores; su costo es que el intento se pierde y el cliente debe esperar Retry-After antes de reintentar. El contador en memoria es global dentro de un único proceso Gateway; no coordina réplicas ni sobrevive reinicios.", "BodyLab"),
        P("4. Escenario de calidad", "SectionLab")]
    story.append(table([
        ["Parte", "Definición del escenario"],
        ["Fuente", "Personas que intentan suscribirse a un evento público recién difundido, representadas por JMeter."],
        ["Estímulo", "Objetivo de 30 POST/s durante 30 s, con una consulta pública concurrente."],
        ["Artefacto", "Gateway, Events, EventsDB y cadena de notificaciones RabbitMQ → Notifications."],
        ["Entorno", "Docker Compose de laboratorio aislado, un proceso Gateway y un evento publicado."],
        ["Respuesta", "Admitir hasta 15 solicitudes en una ventana móvil de un segundo; responder 429 con Retry-After al exceso."],
        ["Medida", "p95 de 201 ≤ 1 s; p95 de 429 ≤ 250 ms; GET públicos exitosos; persistencia y notificaciones verificadas."],
    ], [1.0*inch, 5.95*inch], font_size=7.2))
    story.append(PageBreak())

    # 5. Implementación, 6. extractos y decisiones.
    story += [P("5. Implementación y guía reproducible", "SectionLab"),
              P("Prerrequisitos: Docker Compose, Apache JMeter 5.5 y archivos .env locales sin versionar. El override docs/performance/docker-compose.lab5.yml crea un proyecto y volúmenes aislados, expone Gateway en 8100 y fija cuotas de recursos. La pila mantiene NOTIFICATIONS_ENABLED=true y EMAIL_DRY_RUN=true para verificar la cola sin enviar correos reales.", "BodyLab"),
              P("Preparación y ejecución", "SubLab"), Preformatted(
        "$compose = @('-f','docker-compose.yml','-f','docs/performance/docker-compose.lab5.yml')\ndocker compose -p throttle_lab @compose up -d --build --scale frontend=0\ndocker compose -p throttle_lab @compose ps\n\n# Evento publicado: usar el flujo autenticado de administración\n$base = 'http://localhost:8100'\ncurl.exe $base/events/\ncurl.exe -X POST $base/events/1/subscribe/ `\n  -H 'Content-Type: application/json' `\n  -d '{\"email\":\"lab5-smoke-uuid@example.com\"}'\ndocker compose -p throttle_lab @compose exec -T events `\n  python manage.py shell -c 'from events.models import Subscription; print(Subscription.objects.filter(event_id=1).count())'\ndocker compose -p throttle_lab @compose logs --since 5m `\n  gateway events notifications_service rabbitmq\n\ndocker compose -p throttle_lab @compose down",
        styles["CodeLab"]),
              P("Antes de medir, verificar GET /events/ → 200, una suscripción externa POST /events/{id}/subscribe/ → 201, la fila de EventsDB y la confirmación procesada en dry-run. El flujo externo envía el correo en el JSON (por ejemplo, {\"email\":\"jmeter-uuid@example.com\"}); la autenticación es opcional para este flujo. Con el limitador activo, validar además que Retry-After sea un entero positivo igual a retry_after_seconds. El fixture restaura el mismo evento publicado/en curso y elimina sus suscripciones de laboratorio antes de cada corrida.", "BodyLab"),
              P("6. Código y decisiones", "SectionLab"),
              P("El registro condicional de SubscriptionThrottleMiddleware está en gateway/app/main.py. gateway/app/config.py define SUBSCRIPTION_RATE_LIMIT=15 y valida un entero positivo; SUBSCRIPTION_THROTTLE_ENABLED permite reconstruir la base desactivando únicamente el registro durante las mediciones. El middleware coincide solo con POST /events/{id}/subscribe/, mantiene timestamps monotónicos en una deque bajo un lock asíncrono y retorna 429 antes de llamar a Events. GET /events/ no coincide con la regla.", "BodyLab"),
              Preformatted(
        "if request.method != \"POST\" or not SUBSCRIBE_PATH.fullmatch(request.url.path):\n    return await call_next(request)\n\n# Ventana móvil de un segundo y límite por proceso\nif not admitted:\n    return JSONResponse(\n        status_code=429,\n        headers={\"Retry-After\": str(retry_after)},\n        content={\"retry_after_seconds\": retry_after},\n    )",
        styles["CodeLab"]),
              P("La ubicación en Gateway protege varios recursos aguas abajo y deja intacta la lógica de negocio de Events. En la variante base el Gateway reenvía todos los POST válidos; en la activa solo los admitidos llegan al servicio, mientras los excedentes reciben una respuesta corta y explícita. El contador es local al proceso, por lo que una futura réplica requiere un almacén compartido si se quiere preservar el límite agregado.", "BodyLab"),
              P("Fuentes de código: gateway/app/main.py, gateway/app/config.py, gateway/app/subscription_throttle.py y gateway/app/routers/events.py.", "SmallLab"), PageBreak()]

    # 7. Método JMeter y reproducibilidad.
    story += [P("7. Método de medición JMeter", "SectionLab"), P(
        "Se empleó JMeter 5.5 en modo no gráfico, con JTL y reporte HTML independientes por corrida y sin listeners pesados. El plan de concurrencia versionado conserva POST /events/{id}/subscribe/ y un hilo GET separado; expone hilos, rampa, duración, pacing, prefijo de correo y ruta de salida como propiedades. El perfil de ráfaga usa control de tasa compartido para apuntar a 30 POST/s sin multiplicar la tasa por el número de hilos.", "BodyLab"),
        P("El barrido compara el mismo código y despliegue con dos configuraciones del Gateway: línea base reconstruida, que omite solamente el middleware, y variante activa con límite 15. Cada pareja mantiene topología, recursos, evento publicado y modo dry-run. El orden se intercala por repetición. En el barrido de concurrencia JMeter corre en un contenedor con 2 CPU y 2 GiB (heap 1 GiB), mientras Events se limita a 1 CPU. Para la ráfaga objetivo se aumentaron por igual los recursos de ambas variantes: JMeter 4 CPU/4 GiB (heap 2 GiB) y Events 2 CPU. Esta diferencia de capacidad se conserva como parte del protocolo y las dos pruebas se analizan separadas.", "BodyLab"),
        P("Niveles del barrido: 1, 10, 15, 20, 25, 30 y 50 hilos POST más un hilo GET. Cada corrida usa 10 s de rampa, 10 s de estabilización y una ventana medida de 30 s; hay tres repeticiones por variante hasta 30 hilos. A 50 hilos se obtuvo una corrida por variante y se detuvo la escalada al observar Events entre 95% y 101% del límite de 1 CPU. Los caudales se calculan dentro de los mismos 30 s. La ráfaga objetivo se presenta aparte, con intentos por segundo sobre la ventana completa y tolerancia de 29-31 POST/s de media.", "BodyLab"),
        P("La medición de 50 hilos no dejó margen para avanzar a 200/500, por lo que esos niveles no se ejecutaron. Cada archivo está etiquetado por perfil, variante, nivel y repetición; los manifiestos registran timestamps exactos. Los artefactos crudos están en docs/performance/evidence/.", "BodyLab"),
        P("Métricas", "SubLab"),
        P("Latencia media y p95 de POST se calculan por corrida; p95 de 201 y p95 de 429 se separan para que los rechazos rápidos no oculten las altas. Intentos/s y 201/s son conteos sobre 30 s. El porcentaje 429 usa todos los POST como denominador y considera válidos los 429 solo con el middleware activo; el porcentaje de fallos inesperados también usa todos los POST. El porcentaje GET 200 y el complemento de fallos GET usan las consultas GET como denominador y se presentan aparte. La tabla informa mediana y rango de las tres repeticiones.", "BodyLab"),
        P("La reconciliación de extremo a extremo usa el total de la corrida completa en las tres fuentes: respuestas 201 de JMeter, filas de EventsDB y confirmaciones dry-run. La tabla de rendimiento usa la ventana estable, cuya cuenta puede ser menor que el total persistido al incluir el arranque y la estabilización.", "BodyLab"), PageBreak()]

    # 8. Resultados y curvas comunes.
    story += [P("8. Resultados", "SectionLab"), P(
        "La tabla y las figuras se generan a partir del resumen común de docs/performance/evidence/sweep-summary-common.csv. Cada fila representa una combinación de perfil, variante y nivel; el número de repeticiones y los rangos hacen visibles las diferencias entre corridas.", "BodyLab"),
        P("Piloto activo anterior al barrido (7 de diciembre de 2026). La corrida disponible registró 853 POST en aproximadamente 30 s: 406 respuestas 201, 447 respuestas 429 y 29/29 consultas GET con HTTP 200. El p95 fue 233 ms para 201 y 2 ms para 429; no hubo fallos inesperados. Las 406 altas coincidieron con EventsDB y con las notificaciones procesadas en dry-run. Este piloto ilustra el comportamiento con el limitador activo, pero no se incorpora a la comparación antes/después ni ubica por sí solo un punto de inflexión.", "SmallLab")]
    result_table = result_rows(results)
    if len(result_table) > 1:
        widths = [.65*inch, .36*inch, .63*inch, .28*inch, 1.25*inch,
                  .90*inch, .90*inch, .57*inch, .75*inch, .75*inch]
        story.append(table(result_table, widths, font_size=6.2))
    else:
        story.append(P("El resumen común todavía no contiene filas del barrido; no se agregan cifras hasta que existan repeticiones válidas.", "BodyLab"))
    story.append(PageBreak())

    story += [P("8.1 Latencia p95 de las altas", "SubLab")]
    if add_figure(story, EVIDENCE / "p95-201-by-threads.png"):
        story.append(P("Figura 2. p95 de las respuestas 201 frente a los hilos POST activos; ambas variantes comparten unidades y escala. Las barras muestran el rango entre repeticiones.", "CaptionLab"))
    else:
        story.append(P("La figura se añadirá al producirse el resumen común de las corridas.", "BodyLab"))
    story += [P("8.2 Intentos y altas por segundo", "SubLab")]
    if add_figure(story, EVIDENCE / "attempts-and-201-per-second.png"):
        story.append(P("Figura 3. Mediana de intentos y altas 201 por segundo frente a los hilos POST. La diferencia activa entre intentos y altas representa rechazos 429 válidos cuando no hay fallos inesperados.", "CaptionLab"))
    story.append(PageBreak())

    story += [P("8.3 p95 de los rechazos y ráfaga objetivo", "SubLab")]
    if add_figure(story, EVIDENCE / "p95-429-by-threads.png"):
        story.append(P("Figura 4. p95 de HTTP 429 en la variante activa, reportado aparte de la latencia de alta.", "CaptionLab"))
    rate_plot = EVIDENCE / "target-rate-per-second.png"
    if add_figure(story, rate_plot, width=6.5*inch):
        story.append(P("Figura 5. Ráfaga de 30 POST/s: mediana por segundo de intentos y respuestas 201; la franja marca 29-31 POST/s.", "CaptionLab"))
    rate_rows = [r for r in results if r.get("profile") == "target-30-post-s"]
    if rate_rows:
        story.append(table(target_rate_rows(results),
                           [.55*inch, .42*inch, .63*inch, .25*inch, .97*inch,
                            .75*inch, .72*inch, .68*inch, .44*inch, .55*inch,
                            .70*inch], font_size=6.4))
        story.append(P("La tasa objetivo se informa separada del barrido de concurrencia. Las seis corridas válidas alcanzaron una media de 30.30 POST/s; los intentos crudos por segundo variaron entre 28 y 32 y su mediana entre 29 y 31. En activa, las admisiones crudas variaron entre 12 y 15 por segundo y la mediana por segundo entre 14 y 15; en la ventana de 30 s fueron 433-434 respuestas 201 y 475-476 respuestas 429. No hubo errores POST inesperados ni fallos GET. La reconciliación JMeter/EventsDB/dry-run fue 3/3 en ambas variantes. Para sostener la tasa se ampliaron por igual los recursos de Events y del generador en base y activa.", "SmallLab"))
        story.append(P("El primer intento del perfil de tasa (fixture-v4) alcanzó 25 POST/s en la ventana y registró 23 POST inesperados (32 en el JTL completo) y un GET fallido. La reconciliación E2E no coincidió: JMeter contó 1,189 respuestas 201 frente a 1,221 en EventsDB y dry-run. Se excluyó y repitió después de ampliar el generador y Events por igual. El inventario contiene 19 registros excluidos de preparación, corridas incompletas o no reconciliadas, documentados con su motivo en docs/performance/evidence/excluded-runs.csv; no forman parte del resumen común.", "SmallLab"))
    else:
        story.append(P("El resumen aún no contiene repeticiones válidas del perfil de tasa objetivo; la ráfaga no se mezcla con el barrido.", "BodyLab"))
    story.append(PageBreak())

    # 9. Discusión y 10. recomendaciones.
    story += [P("9. Discusión y limitaciones", "SectionLab"), P(
        "Observado en el barrido: la base mantiene p95-201 entre 78 y 85 ms hasta 25 hilos, y luego sube a 491 ms [156-825] a 30; su inflexión queda entre 25 y 30 hilos. En activa el p95-201 aumenta de 74 ms [73-94] a 130 ms [114-198] al pasar de 20 a 25 y continúa a 282 ms [211-285] a 30; la inflexión comienza entre 20 y 25 y el crecimiento continúa hasta 30. En activa, las altas por segundo se mantienen cerca de 14.2 mientras los rechazos pasan de 30.59% a 43.73% y luego 52.57%. En base las altas siguen el caudal de intentos: 20.1/s a 20 hilos, 24.93/s a 25 y 28.07/s a 30. El GET logró 100% HTTP 200 en las corridas válidas.", "BodyLab"),
        P("Observado por separado en la corrida de 50 hilos: Events sostuvo 95-101% de su límite de 1 CPU; la escalada se detuvo y no se ejecutaron 200/500 porque el servicio ya no tenía margen. En ese nivel solo hay una corrida por variante (n=1), por lo que los p95 son referencia y no una comparación con tres repeticiones. El perfil a 30 POST/s sí sostuvo la tasa solicitada tras ampliar por igual Events y el generador; sus resultados no se mezclan con el barrido por concurrencia.", "BodyLab"),
        P("Las 38 corridas de concurrencia incluidas quedaron reconciliadas entre JMeter, EventsDB y dry-run; en el nivel de 50 hilos hubo una corrida por variante. En la ráfaga objetivo, la reconciliación fue 3/3 por variante.", "BodyLab"),
        P("Interpretación: los rechazos tempranos reducen el trabajo admitido hacia Events y mantienen una meseta de altas cercana al límite configurado. La CPU observada cerca del máximo en el nivel de 50 sugiere saturación de Events bajo esta asignación local, pero no permite generalizar a otros recursos o topologías. En el piloto inicial, los rechazos rápidos tampoco deben confundirse con latencia de altas: p95-429 fue 2 ms frente a 233 ms para 201.", "BodyLab"),
        P("Limitaciones: una sola instancia Gateway, servicio Events limitado a 1 CPU en el barrido y generador en contenedor del mismo equipo, con posible interferencia. El contador Throttling solo es global dentro de ese proceso. El perfil de tasa objetivo usó una asignación mayor (Events 2 CPU; JMeter 4 CPU/4 GiB, heap 2 GiB). El modo dry-run valida la ruta de notificación y la cola, no el envío por proveedor. A 50 hilos n=1; 200 y 500 no se probaron por falta de margen. Los registros excluidos (19 entradas) se detallan en excluded-runs.csv.", "BodyLab"),
        P("Las latencias, caudales, códigos HTTP, GET y CPU mencionados son observaciones registradas. La relación causal entre un aumento de latencia y el límite de CPU es compatible con la evidencia del nivel de 50 hilos, pero la contribución específica de Events, PostgreSQL y la cola requiere analizar cada serie de recursos.", "BodyLab"),
        P("10. Recomendaciones", "SectionLab"),
        P("1. Ajustar SUBSCRIPTION_RATE_LIMIT con evidencia de p95 de 201, proporción de rechazos y profundidad/tiempo de drenaje de la cola. Verificar cada ajuste repitiendo el mismo barrido antes/después, confirmando GET, persistencia y notificaciones.", "BodyLab"),
        P("2. Usar un contador compartido cuando se necesiten varias réplicas Gateway y conservar un límite global. Verificar con dos procesos concurrentes que la admisión agregada respeta la ventana y medir disponibilidad y comportamiento ante fallo del almacén compartido.", "BodyLab"),
        P("Referencias y trazabilidad", "SubLab"),
        P("Guía del Lab 5: docs/performance/README.md. Detalle arquitectónico existente: docs/performance/subscription-throttling.md. Código: gateway/app/subscription_throttle.py, gateway/app/main.py y gateway/app/config.py. Planes: gateway/tests/subscriptions-load.jmx y gateway/tests/subscriptions-rate.jmx. Evidencia cruda, resúmenes y curvas: docs/performance/evidence/.", "SmallLab"),
        draft_label(pr_url)]

    doc.build(story, onFirstPage=footer, onLaterPages=footer)
    print(OUT)


if __name__ == "__main__":
    build()
