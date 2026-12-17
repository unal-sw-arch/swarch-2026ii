// Tour engine: slides made of steps; each step reveals a card and moves the visual (diagram focus, chart state).
const stage = document.getElementById("stage");
let slideIndex = 0;
let stepIndex = 0;
let current = null; // DOM and controllers of the slide on screen

function fitStage() {
  const scale = Math.min(window.innerWidth / 1280, window.innerHeight / 720) * 0.98;
  stage.style.transform = `translate(-50%, -50%) scale(${scale})`;
}

// ---------- diagrams ----------

function mountDiagram(visual, key) {
  const wrap = document.createElement("div");
  wrap.className = "diagram";
  wrap.style.opacity = 0;
  wrap.innerHTML = window.DIAGRAMS[key];
  visual.appendChild(wrap);
  const svg = wrap.querySelector("svg");
  svg.setAttribute("preserveAspectRatio", "xMidYMid meet");
  svg.dataset.full = svg.getAttribute("viewBox");
  const graph = svg.querySelector("g.graph");
  const match = /scale\(([\d.]+)[ ,]+([\d.]+)\).*translate\(([-\d.]+)[ ,]+([-\d.]+)\)/.exec(graph.getAttribute("transform"));
  wrap.transform = match ? match.slice(1).map(Number) : [1, 1, 0, 0];
  const caption = document.createElement("div");
  caption.className = "caption";
  wrap.appendChild(caption);
  requestAnimationFrame(() => (wrap.style.opacity = 1));
  return wrap;
}

function animateViewBox(svg, target) {
  const from = svg.getAttribute("viewBox").split(/\s+/).map(Number);
  const to = target.split(/\s+/).map(Number);
  const start = performance.now(), duration = 800;
  cancelAnimationFrame(svg.anim);
  function frame(now) {
    const p = Math.max(0, Math.min(1, (now - start) / duration));
    const e = p < 0.5 ? 4 * p * p * p : 1 - Math.pow(-2 * p + 2, 3) / 2;
    svg.setAttribute("viewBox", from.map((v, i) => v + (to[i] - v) * e).join(" "));
    if (p < 1) svg.anim = requestAnimationFrame(frame);
  }
  svg.anim = requestAnimationFrame(frame);
}

function focusDiagram(wrap, keys, caption) {
  const svg = wrap.querySelector("svg");
  const groups = [...svg.querySelectorAll("g[data-k]")];
  groups.forEach(g => g.classList.remove("hl"));
  const captionBox = wrap.querySelector(".caption");
  captionBox.textContent = caption || "";
  captionBox.classList.toggle("shown", Boolean(caption));

  if (!keys || !keys.length) {
    wrap.classList.remove("focus");
    animateViewBox(svg, svg.dataset.full);
    return;
  }
  const chosen = new Set(keys);
  // A connector junction (j1, j14...) is part of the focus when it links two chosen components.
  const neighbours = {};
  groups.filter(g => g.dataset.k.includes("->")).forEach(g => {
    const [a, b] = g.dataset.k.split("->").map(s => s.split(":")[0]);
    (neighbours[a] = neighbours[a] || new Set()).add(b);
    (neighbours[b] = neighbours[b] || new Set()).add(a);
  });
  Object.keys(neighbours).filter(n => /^j\d/.test(n)).forEach(j => {
    if ([...neighbours[j]].filter(n => chosen.has(n)).length >= 2) chosen.add(j);
  });

  const boxes = [];
  groups.forEach(g => {
    const k = g.dataset.k;
    let on = chosen.has(k);
    if (!on && k.includes("->")) {
      const [a, b] = k.split("->").map(s => s.split(":")[0]);
      on = chosen.has(a) && chosen.has(b);
    }
    if (on) {
      g.classList.add("hl");
      if (!k.includes("->")) boxes.push(g.getBBox());
    }
  });
  wrap.classList.add("focus");
  if (!boxes.length) return;

  const [sx, sy, tx, ty] = wrap.transform;
  let x1 = Math.min(...boxes.map(b => b.x)), y1 = Math.min(...boxes.map(b => b.y));
  let x2 = Math.max(...boxes.map(b => b.x + b.width)), y2 = Math.max(...boxes.map(b => b.y + b.height));
  [x1, x2] = [x1 * sx + tx, x2 * sx + tx];
  [y1, y2] = [y1 * sy + ty, y2 * sy + ty];
  const full = svg.dataset.full.split(/\s+/).map(Number);
  const pad = 50;
  let w = x2 - x1 + pad * 2, h = y2 - y1 + pad * 2;
  w = Math.max(w, full[2] * 0.3);
  h = Math.max(h, full[3] * 0.3);
  const ratio = wrap.clientWidth / wrap.clientHeight;
  if (w / h > ratio) h = w / ratio; else w = h * ratio;
  // Keep the window inside the diagram when it fits, so no empty margin shows.
  const place = (center, size, start, total) =>
    size >= total ? start + (total - size) / 2 : Math.min(Math.max(center - size / 2, start), start + total - size);
  const vx = place((x1 + x2) / 2, w, full[0], full[2]);
  const vy = place((y1 + y2) / 2, h, full[1], full[3]);
  animateViewBox(svg, `${vx} ${vy} ${w} ${h}`);
}

// ---------- slides ----------

function cardHtml(card) {
  const tag = card.tag ? `<span class="tag">${card.tag}</span>` : "";
  return `<h3>${tag}${card.title || ""}</h3>${card.html || ""}`;
}

function buildSlide(slide) {
  stage.className = `section-${slide.section || "intro"} layout-${slide.layout || "split"}`;
  stage.innerHTML = "";
  const head = document.createElement("div");
  head.className = "head";
  head.innerHTML = `<div class="kicker">${slide.kicker || ""}</div><h1>${slide.title || ""}</h1><img class="logo" src="img/logo.svg" alt="Kanasta">`;
  const body = document.createElement("div");
  body.className = "body";
  const foot = document.createElement("div");
  foot.className = "foot";
  foot.innerHTML = `<div class="dots">${SLIDES.map((s, i) => `<div class="dot" data-i="${i}" title="${s.title || "Portada"}"></div>`).join("")}</div>
    <div class="steps"></div><div class="hint">→ / espacio: avanzar · ← retroceder · F: pantalla completa</div>`;
  if (slide.layout !== "cover") stage.appendChild(head);
  stage.appendChild(body);
  stage.appendChild(foot);

  const state = { slide, cards: [], visual: null, diagram: null, diagramKey: null, chart: null, milestones: [], team: [] };

  if (slide.layout === "cover") {
    body.innerHTML = slide.cover;
    state.team = [...body.querySelectorAll(".team div")];
  } else {
    const cards = document.createElement("div");
    cards.className = "cards";
    body.appendChild(cards);
    slide.steps.forEach(step => {
      const card = document.createElement("div");
      if (step.card) {
        card.className = `card ${step.card.type || "info"}`;
        card.innerHTML = cardHtml(step.card);
        cards.appendChild(card);
      }
      state.cards.push(step.card ? card : null);
    });
    const visual = document.createElement("div");
    visual.className = "visual";
    body.appendChild(visual);
    state.visual = visual;
    const v = slide.visual || {};
    if (v.chart) state.chart = CHARTS[v.chart](visual);
    if (v.image) visual.innerHTML = `<div class="image-visual"><img src="${v.image}" alt=""></div>`;
    if (v.journey) {
      visual.innerHTML = `<div class="journey">${v.journey.map(m => `<div class="milestone${m.title ? "" : " banner"}" style="--c:${m.color}">${m.title ? `<h4>${m.title}</h4>` : ""}${m.html}</div>`).join("")}</div>`;
      state.milestones = [...visual.querySelectorAll(".milestone")];
    }
  }

  foot.querySelectorAll(".dot").forEach(dot => {
    const i = Number(dot.dataset.i);
    dot.classList.toggle("on", i === slideIndex);
    dot.classList.toggle("done", i < slideIndex);
    dot.addEventListener("click", event => { event.stopPropagation(); go(i, 0); });
  });
  const steps = foot.querySelector(".steps");
  steps.innerHTML = (slide.steps || []).map(() => '<div class="step-dot"></div>').join("");
  return state;
}

function applyStep() {
  const slide = SLIDES[slideIndex];
  const steps = slide.steps || [];
  const step = steps[stepIndex] || {};

  current.cards.forEach((card, i) => {
    if (!card) return;
    const wasShown = card.classList.contains("shown");
    card.classList.toggle("shown", i <= stepIndex);
    card.classList.toggle("past", i < stepIndex);
    card.classList.toggle("current", i === stepIndex);
    if (i <= stepIndex && !wasShown) {
      card.querySelectorAll("[data-count]").forEach(b => {
        const value = Number(b.dataset.count), suffix = b.dataset.suffix || "", decimals = Number(b.dataset.decimals || 0);
        if (i === stepIndex) countUp(b, value, suffix, decimals);
        else b.textContent = value.toLocaleString("es-CO", { minimumFractionDigits: decimals, maximumFractionDigits: decimals }) + suffix;
      });
    }
  });
  document.querySelectorAll(".step-dot").forEach((d, i) => d.classList.toggle("on", i <= stepIndex));

  if (current.visual) {
    let key = (slide.visual || {}).diagram || null;
    steps.slice(0, stepIndex + 1).forEach(s => { if (s.diagram) key = s.diagram; });
    if (key && key !== current.diagramKey) {
      if (current.diagram) current.diagram.remove();
      current.diagram = mountDiagram(current.visual, key);
      current.diagramKey = key;
    }
    if (current.diagram) setTimeout(() => focusDiagram(current.diagram, step.focus, step.caption), 60);
    let image = null;
    steps.slice(0, stepIndex + 1).forEach(s => { if (s.image) image = s.image; });
    const img = current.visual.querySelector(".image-visual img");
    if (img && image && !img.src.endsWith(image)) {
      img.style.opacity = 0;
      setTimeout(() => { img.src = image; img.style.opacity = 1; }, 250);
    }
    if (current.chart) current.chart.go(step.chart || {});
  }
  current.milestones.forEach((m, i) => m.classList.toggle("shown", i < (step.milestone || 0)));
  current.team.forEach((t, i) => t.classList.toggle("shown", i < (step.team || 0)));
  history.replaceState(null, "", `#${slideIndex + 1}-${stepIndex + 1}`);
}

function go(slide, step) {
  slide = Math.max(0, Math.min(SLIDES.length - 1, slide));
  if (slide !== slideIndex || !current) {
    slideIndex = slide;
    current = buildSlide(SLIDES[slideIndex]);
  }
  const count = Math.max(1, (SLIDES[slideIndex].steps || []).length);
  stepIndex = step === "last" ? count - 1 : Math.max(0, Math.min(count - 1, step));
  requestAnimationFrame(applyStep);
}

function next() {
  const count = Math.max(1, (SLIDES[slideIndex].steps || []).length);
  if (stepIndex < count - 1) go(slideIndex, stepIndex + 1);
  else if (slideIndex < SLIDES.length - 1) go(slideIndex + 1, 0);
}

function previous() {
  if (stepIndex > 0) go(slideIndex, stepIndex - 1);
  else if (slideIndex > 0) go(slideIndex - 1, "last");
}

document.addEventListener("keydown", event => {
  if (["ArrowRight", " ", "PageDown", "Enter"].includes(event.key)) { event.preventDefault(); next(); }
  if (["ArrowLeft", "PageUp", "Backspace"].includes(event.key)) { event.preventDefault(); previous(); }
  if (event.key === "Home") go(0, 0);
  if (event.key === "End") go(SLIDES.length - 1, "last");
  if (event.key.toLowerCase() === "f") {
    if (document.fullscreenElement) document.exitFullscreen(); else document.documentElement.requestFullscreen();
  }
});
stage.addEventListener("click", next);
document.addEventListener("contextmenu", event => { event.preventDefault(); previous(); });
window.addEventListener("resize", () => { fitStage(); if (current && current.diagram) focusDiagram(current.diagram, ((SLIDES[slideIndex].steps || [])[stepIndex] || {}).focus); });

fitStage();
const [s, k] = (location.hash.slice(1) || "1-1").split("-").map(Number);
go((s || 1) - 1, (k || 1) - 1);
