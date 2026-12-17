// Small animated SVG charts used by the tour.
const NS = "http://www.w3.org/2000/svg";

function el(name, attrs, parent) {
  const node = document.createElementNS(NS, name);
  for (const key in attrs) node.setAttribute(key, attrs[key]);
  if (parent) parent.appendChild(node);
  return node;
}

function text(parent, x, y, value, cls, anchor) {
  const node = el("text", { x, y, class: cls || "lbl", "text-anchor": anchor || "middle" }, parent);
  node.textContent = value;
  return node;
}

function niceMax(value) {
  const step = Math.pow(10, Math.floor(Math.log10(value / 5)));
  for (const n of [1, 2, 5, 10]) if (n * step * 5 >= value) return n * step * 5;
  return value;
}

// Line chart with categorical X axis. go({ visible: [series names], band: [xFrom, xTo] })
function lineChart(container, spec) {
  const W = 760, H = 520, L = 76, R = 24, T = 52, B = 70;
  const svg = el("svg", { viewBox: `0 0 ${W} ${H}` }, container);
  const top = niceMax(Math.max(...spec.series.flatMap(s => s.values)) * 1.08);
  const x = i => L + (W - L - R) * i / (spec.xs.length - 1);
  const y = v => T + (H - T - B) * (1 - v / top);
  text(svg, W / 2, 28, spec.title, "title");
  for (let i = 0; i <= 5; i++) {
    const v = top * i / 5;
    el("line", { x1: L, x2: W - R, y1: y(v), y2: y(v), class: "grid" }, svg);
    text(svg, L - 10, y(v) + 4, v.toLocaleString("es-CO"), "lbl", "end");
  }
  spec.xs.forEach((value, i) => text(svg, x(i), H - B + 22, value));
  text(svg, (L + W - R) / 2, H - 22, spec.xLabel);
  const yl = text(svg, 18, (T + H - B) / 2, spec.yLabel);
  yl.setAttribute("transform", `rotate(-90 18 ${(T + H - B) / 2})`);
  el("line", { x1: L, x2: W - R, y1: H - B, y2: H - B, class: "axis" }, svg);

  const band = el("rect", { y: T, height: H - T - B, fill: "#90a4ae", opacity: 0, class: "fade" }, svg);
  const bandLabel = text(svg, 0, T + 16, "rodilla", "lbl");
  bandLabel.setAttribute("opacity", 0);
  bandLabel.classList.add("fade");

  const drawn = {};
  spec.series.forEach((s, n) => {
    const d = s.values.map((v, i) => `${i ? "L" : "M"}${x(i)},${y(v)}`).join(" ");
    const path = el("path", { d, class: "series", stroke: s.color }, svg);
    const length = path.getTotalLength ? path.getTotalLength() || 2000 : 2000;
    path.style.strokeDasharray = length;
    path.style.strokeDashoffset = length;
    const points = s.values.map((v, i) => {
      const c = el("circle", { cx: x(i), cy: y(v), r: 5, fill: s.color, class: "pt", opacity: 0 }, svg);
      const t = text(svg, x(i), y(v) + (n === 0 ? -12 : 22), i >= (spec.labelFrom || 0) ? (s.format ? s.format(v) : v) : "", "lbl");
      t.setAttribute("opacity", 0); t.classList.add("fade"); t.style.fill = s.color; t.style.fontWeight = 600;
      return [c, t];
    });
    const legend = el("g", { opacity: 0, class: "fade" }, svg);
    el("line", { x1: L + 10 + n * 300, x2: L + 40 + n * 300, y1: H - 8, y2: H - 8, stroke: s.color, "stroke-width": 4 }, legend);
    text(legend, L + 46 + n * 300, H - 4, s.name, "lbl", "start");
    drawn[s.name] = { path, length, points, legend };
  });

  return {
    go(state) {
      requestAnimationFrame(() => {
        spec.series.forEach(s => {
          const on = (state.visible || []).includes(s.name);
          const d = drawn[s.name];
          d.path.style.strokeDashoffset = on ? 0 : d.length;
          d.legend.setAttribute("opacity", on ? 1 : 0);
          d.points.forEach(([c, t], i) => {
            setTimeout(() => { c.setAttribute("opacity", on ? 1 : 0); t.setAttribute("opacity", on && state.labels ? 1 : 0); },
              on ? 1600 * i / s.values.length : 0);
          });
        });
        if (state.band) {
          const i1 = spec.xs.indexOf(state.band[0]), i2 = spec.xs.indexOf(state.band[1]);
          band.setAttribute("x", x(i1)); band.setAttribute("width", x(i2) - x(i1));
          bandLabel.setAttribute("x", (x(i1) + x(i2)) / 2);
        }
        band.setAttribute("opacity", state.band ? 0.18 : 0);
        bandLabel.setAttribute("opacity", state.band ? 1 : 0);
      });
    },
  };
}

// Horizontal bars. go({ visible: n })
function barChart(container, spec) {
  const W = 760, H = 520, L = 230, R = 90, T = 70;
  const svg = el("svg", { viewBox: `0 0 ${W} ${H}` }, container);
  text(svg, W / 2, 32, spec.title, "title");
  const rowH = Math.min(70, (H - T - 30) / spec.bars.length);
  const max = spec.max || Math.max(...spec.bars.map(b => b.value));
  const rows = spec.bars.map((b, i) => {
    const y = T + i * rowH;
    const label = text(svg, L - 12, y + rowH / 2 + 4, b.label, "lbl", "end");
    label.style.fontSize = "14px";
    el("rect", { x: L, y: y + 10, width: W - L - R, height: rowH - 20, fill: "#eceff1", rx: 6 }, svg);
    const bar = el("rect", { x: L, y: y + 10, width: 0, height: rowH - 20, fill: b.color, rx: 6, class: "bar" }, svg);
    const value = text(svg, L + 8, y + rowH / 2 + 5, "", "lbl", "start");
    value.style.fontWeight = 700; value.style.fontSize = "16px";
    return { b, bar, value };
  });
  return {
    go(state) {
      rows.forEach((r, i) => {
        const on = i < (state.visible ?? rows.length);
        const width = on ? (W - L - R) * r.b.value / max : 0;
        requestAnimationFrame(() => r.bar.setAttribute("width", width));
        r.value.setAttribute("x", L + Math.max(width, 0) + 8);
        if (on) countUp(r.value, r.b.value, r.b.suffix || "", r.b.decimals || 0);
        else r.value.textContent = "";
      });
    },
  };
}

// Failover timeline: each client request is a tick (green = ok, red = failed).
// go({ until: seconds, marks: [event names] })
function failoverChart(container, data) {
  const W = 760, H = 520, L = 60, R = 24, T = 60, B = 64;
  const svg = el("svg", { viewBox: `0 0 ${W} ${H}` }, container);
  const t0 = -8, t1 = 16;
  const x = t => L + (W - L - R) * (t - t0) / (t1 - t0);
  const maxLat = 3200;
  const y = ms => T + (H - T - B) * (1 - Math.min(ms, maxLat) / maxLat);
  text(svg, W / 2, 28, "Corrida 1: cada petición del cliente (lectura o escritura) y su latencia", "title");
  for (let s = t0; s <= t1; s += 2) {
    el("line", { x1: x(s), x2: x(s), y1: T, y2: H - B, class: "grid" }, svg);
    text(svg, x(s), H - B + 20, `${s > 0 ? "+" : ""}${s} s`);
  }
  [0, 1000, 2000, 3000].forEach(ms => text(svg, L - 8, y(ms) + 4, `${ms / 1000} s`, "lbl", "end"));
  text(svg, (L + W - R) / 2, H - 20, "segundos desde que se apaga el nodo de la base activa");
  el("line", { x1: L, x2: W - R, y1: H - B, y2: H - B, class: "axis" }, svg);

  const ticks = data.requests.map(([t, op, ok, ms]) => {
    const c = el("circle", { cx: x(t + ms / 1000), cy: y(ms), r: ok ? 2.6 : 6, fill: ok ? (op === "w" ? "#2e7d32" : "#66bb6a") : "#d32f2f", opacity: 0, class: "tick" }, svg);
    return { t, c };
  });

  const MARKS = {
    fault: [0, "#d32f2f", "falla"],
    failure_detected: [data.events.failure_detected, "#ef6c00", "detectada"],
    standby_promoted: [data.events.standby_promoted, "#6a1b9a", "promovida"],
    route_switched: [data.events.route_switched, "#1565c0", "ruta"],
  };
  const marks = {};
  Object.entries(MARKS).forEach(([name, [t, color, label]], i) => {
    const g = el("g", { opacity: 0, class: "fade" }, svg);
    el("line", { x1: x(t), x2: x(t), y1: T - 6, y2: H - B, stroke: color, "stroke-width": 2.5, "stroke-dasharray": "6 4" }, g);
    const lbl = text(g, x(t) + (i % 2 ? 4 : -4), T - 12 + (i > 1 ? 14 : 0), `${label} ${t.toFixed(1)} s`, "lbl", i % 2 ? "start" : "end");
    lbl.style.fill = color; lbl.style.fontWeight = 700;
    marks[name] = g;
  });

  let shownUntil = t0;
  return {
    go(state) {
      const until = state.until ?? t1;
      const from = shownUntil;
      ticks.forEach(({ t, c }) => {
        if (t <= until && t > from) setTimeout(() => c.setAttribute("opacity", 1), Math.max(0, (t - from) / (until - from)) * 1400);
        if (t > until) c.setAttribute("opacity", 0);
        if (t <= from && t <= until) c.setAttribute("opacity", 1);
      });
      shownUntil = until;
      Object.entries(marks).forEach(([name, g]) => g.setAttribute("opacity", (state.marks || []).includes(name) ? 1 : 0));
    },
  };
}

// Animates numbers written as <b data-count="4.7" data-suffix=" s">.
function countUp(node, target, suffix, decimals) {
  const start = performance.now(), duration = 1100;
  function frame(now) {
    const p = Math.max(0, Math.min(1, (now - start) / duration));
    const value = target * (1 - Math.pow(1 - p, 3));
    node.textContent = value.toLocaleString("es-CO", { minimumFractionDigits: decimals, maximumFractionDigits: decimals }) + suffix;
    if (p < 1) requestAnimationFrame(frame);
  }
  requestAnimationFrame(frame);
}
