/* Wiki knowledge graph — Obsidian-like local force graph (SVG). */
(function () {
  const root = document.getElementById("wiki-graph");
  if (!root) return;
  const data = JSON.parse(document.getElementById("wiki-graph-data").textContent);

  const GRAPH_COLORS = [
    { id: "blue", hex: "#5b7ce9", rgb: [0.357, 0.486, 0.914] },
    { id: "purple", hex: "#8b5cf6", rgb: [0.545, 0.361, 0.965] },
    { id: "green", hex: "#3ba77a", rgb: [0.231, 0.655, 0.478] },
    { id: "orange", hex: "#d99537", rgb: [0.851, 0.584, 0.216] },
    { id: "pink", hex: "#d65b9b", rgb: [0.839, 0.357, 0.608] },
    { id: "teal", hex: "#309eac", rgb: [0.188, 0.62, 0.675] },
    { id: "gray", hex: "#8590a5", rgb: [0.522, 0.565, 0.647] },
  ];
  const DEFAULT_SETTINGS = {
    nodeScale: 1,
    labelThreshold: 1,
    linkWidth: 1,
    arrows: false,
    repulsion: 42,
    linkStrength: 0.04,
    linkDistance: 18,
    centerStrength: 0.02,
  };

  const svg = root.querySelector("[data-graph-svg]");
  const listNav = root.querySelector("[data-graph-list]");
  const countEl = root.querySelector("[data-graph-count]");
  const zoomOut = root.querySelector("[data-zoom-out]");
  const zoomIn = root.querySelector("[data-zoom-in]");
  const zoomReset = root.querySelector("[data-zoom-reset]");
  const zoomLevel = root.querySelector("[data-zoom-level]");
  const settingsPanel = root.querySelector("[data-graph-settings]");
  const settingsToggle = root.querySelector("[data-settings-toggle]");
  const listToggle = root.querySelector("[data-list-toggle]");
  const stage = root.querySelector("[data-graph-stage]");

  let settings = { ...DEFAULT_SETTINGS };
  let view = { x: 0, y: 0, scale: 1 };
  let orphans = true;
  let centerPath = "";
  let openedPath = data.opened || "";
  let hover = null;
  let listView = false;
  let positions = new Map();
  let animating = false;
  let raf = null;
  let unit = 4;
  const gesture = { current: null };
  const suppressedClick = { current: null };
  const viewRef = { current: view };

  function graphViewport(width, height) {
    const u = Math.max(1, Math.min(width, height) / 100);
    return { unit: u, left: (width - u * 100) / 2, top: (height - u * 100) / 2 };
  }

  function graphShowsLabel(opts) {
    if (opts.hovered || opts.center) return true;
    if (opts.threshold !== undefined) return opts.zoom >= opts.threshold * (opts.count <= 18 ? 1 : 1.6);
    if (opts.count <= 18) return true;
    return opts.zoom >= 1.6;
  }

  function graphLabel(title, count) {
    const max = count <= 8 ? 16 : count <= 18 ? 10 : 6;
    const chars = Array.from(title);
    return chars.length <= max ? title : chars.slice(0, max - 1).join("") + "…";
  }

  function noteGraph() {
    const edges = data.edges.slice();
    const linked = new Set();
    edges.forEach((e) => {
      linked.add(e.from);
      linked.add(e.to);
    });
    const selected = data.nodes.filter((n) => {
      if (centerPath) {
        if (n.id === centerPath) return true;
        return edges.some(
          (e) =>
            (e.from === centerPath && e.to === n.id) || (e.to === centerPath && e.from === n.id)
        );
      }
      return linked.has(n.id) || orphans;
    });
    const ids = new Set(selected.map((n) => n.id));
    return {
      nodes: selected,
      edges: edges.filter((e) => ids.has(e.from) && ids.has(e.to)),
    };
  }

  function* graphLayoutFrames(paths, edges, forces) {
    const count = paths.length;
    if (!count) return;
    if (count === 1) {
      yield new Map([[paths[0], { x: 50, y: 50 }]]);
      return;
    }
    const golden = Math.PI * (3 - Math.sqrt(5));
    const points = paths.map((_, i) => {
      const radius = 28 * Math.sqrt((i + 0.5) / count);
      const angle = i * golden;
      return { x: 50 + radius * Math.cos(angle), y: 50 + radius * Math.sin(angle) };
    });
    const indexOf = new Map(paths.map((p, i) => [p, i]));
    const frames = [];
    for (let step = 0; step < 40; step++) {
      const force = points.map(() => ({ x: 0, y: 0 }));
      for (let i = 0; i < count; i++) {
        force[i].x += (50 - points[i].x) * (forces.centerStrength ?? 0.02);
        force[i].y += (50 - points[i].y) * (forces.centerStrength ?? 0.02);
        for (let j = i + 1; j < count; j++) {
          const dx = points[i].x - points[j].x;
          const dy = points[i].y - points[j].y;
          const dist = Math.hypot(dx, dy) || 0.01;
          const push = (forces.repulsion ?? 42) / (dist * dist);
          force[i].x += (dx / dist) * push;
          force[i].y += (dy / dist) * push;
          force[j].x -= (dx / dist) * push;
          force[j].y -= (dy / dist) * push;
        }
      }
      edges.forEach((edge) => {
        const i = indexOf.get(edge.from);
        const j = indexOf.get(edge.to);
        if (i == null || j == null) return;
        const dx = points[j].x - points[i].x;
        const dy = points[j].y - points[i].y;
        const dist = Math.hypot(dx, dy) || 0.01;
        const pull = (dist - (forces.linkDistance ?? 18)) * (forces.linkStrength ?? 0.04);
        force[i].x += (dx / dist) * pull;
        force[i].y += (dy / dist) * pull;
        force[j].x -= (dx / dist) * pull;
        force[j].y -= (dy / dist) * pull;
      });
      for (let i = 0; i < count; i++) {
        points[i].x += Math.max(-1.5, Math.min(1.5, force[i].x));
        points[i].y += Math.max(-1.5, Math.min(1.5, force[i].y));
      }
      frames.push(normalize(paths, points.map((p) => ({ ...p }))));
    }
    for (const frame of frames) yield frame;
  }

  function normalize(paths, points) {
    let minX = Infinity,
      maxX = -Infinity,
      minY = Infinity,
      maxY = -Infinity;
    points.forEach((p) => {
      minX = Math.min(minX, p.x);
      maxX = Math.max(maxX, p.x);
      minY = Math.min(minY, p.y);
      maxY = Math.max(maxY, p.y);
    });
    const spanX = maxX - minX || 1;
    const spanY = maxY - minY || 1;
    const placed = new Map();
    paths.forEach((path, i) => {
      placed.set(path, {
        x: Math.round((12 + ((points[i].x - minX) / spanX) * 76) * 100) / 100,
        y: Math.round((12 + ((points[i].y - minY) / spanY) * 76) * 100) / 100,
      });
    });
    return placed;
  }

  function clamp(scale) {
    return Math.min(3.5, Math.max(0.5, scale));
  }

  function zoomAt(clientX, clientY, factor) {
    const rect = svg.getBoundingClientRect();
    const { unit: u, left, top } = graphViewport(rect.width, rect.height);
    const px = (clientX - rect.left - left) / u;
    const py = (clientY - rect.top - top) / u;
    const current = viewRef.current;
    const scale = clamp(current.scale * factor);
    const gx = (px - current.x) / current.scale;
    const gy = (py - current.y) / current.scale;
    view = { scale, x: px - gx * scale, y: py - gy * scale };
    viewRef.current = view;
    draw();
  }

  function zoomBy(factor) {
    const rect = svg.getBoundingClientRect();
    zoomAt(rect.left + rect.width / 2, rect.top + rect.height / 2, factor);
  }

  function stopAnimation() {
    if (raf) cancelAnimationFrame(raf);
    raf = null;
    animating = false;
    const btn = root.querySelector("[data-animate]");
    if (btn) {
      btn.setAttribute("aria-busy", "false");
      btn.innerHTML = playIcon() + "播放布局";
    }
  }

  function playIcon() {
    return '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7"><polygon points="6 3 20 12 6 21 6 3"/></svg>';
  }
  function stopIcon() {
    return '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7"><rect x="6" y="6" width="12" height="12"/></svg>';
  }

  function animateLayout() {
    if (animating) {
      stopAnimation();
      return;
    }
    const raw = noteGraph();
    const frames = graphLayoutFrames(
      raw.nodes.map((n) => n.id),
      raw.edges,
      settings
    );
    const reduced = window.matchMedia?.("(prefers-reduced-motion: reduce)")?.matches;
    if (reduced) {
      let last = null;
      for (const frame of frames) last = frame;
      if (last) positions = last;
      draw();
      return;
    }
    animating = true;
    const btn = root.querySelector("[data-animate]");
    if (btn) {
      btn.setAttribute("aria-busy", "true");
      btn.innerHTML = stopIcon() + "停止";
    }
    const iter = frames;
    const tick = () => {
      const frame = iter.next();
      if (frame.done) {
        stopAnimation();
        draw();
        return;
      }
      positions = frame.value;
      draw();
      raf = requestAnimationFrame(tick);
    };
    raf = requestAnimationFrame(tick);
  }

  function ensurePositions(graph) {
    if (positions.size) return;
    const frames = graphLayoutFrames(
      graph.nodes.map((n) => n.id),
      graph.edges,
      settings
    );
    let last = new Map();
    for (const frame of frames) last = frame;
    positions = last;
  }

  function colorFor(_id) {
    // Default single blue accent; group colors only after user grouping.
    return GRAPH_COLORS[0];
  }

  function radius(node, count) {
    return (
      settings.nodeScale *
      ((node.id === openedPath ? 5 : 3.5) / unit) *
      Math.min(1, Math.sqrt(24 / Math.max(1, count)))
    );
  }

  function neighborsOf(graph) {
    const map = new Map();
    graph.edges.forEach((e) => {
      const a = map.get(e.from) || new Set();
      a.add(e.to);
      map.set(e.from, a);
      const b = map.get(e.to) || new Set();
      b.add(e.from);
      map.set(e.to, b);
    });
    return map;
  }

  function lit(path, neighbors) {
    if (!hover) return true;
    if (path === hover) return true;
    return neighbors.get(hover)?.has(path) ?? false;
  }

  function draw() {
    const query = (root.querySelector("[data-graph-search]")?.value || "").trim().toLowerCase();
    const raw = noteGraph();
    ensurePositions(raw);
    const nodes = raw.nodes
      .filter((n) => !query || n.title.toLowerCase().includes(query) || n.id.toLowerCase().includes(query))
      .map((n) => ({ ...n, ...(positions.get(n.id) || { x: 50, y: 50 }) }));
    const ids = new Set(nodes.map((n) => n.id));
    const edges = raw.edges.filter((e) => ids.has(e.from) && ids.has(e.to));
    const graph = { nodes, edges };
    const neighbors = neighborsOf(graph);
    const at = new Map(nodes.map((n) => [n.id, n]));

    if (countEl) countEl.textContent = `${graph.nodes.length} 个节点 · ${graph.edges.length} 条连接`;
    if (zoomLevel) zoomLevel.textContent = `${Math.round(view.scale * 100)}%`;
    root.classList.toggle("is-list", listView);
    root.classList.toggle("settings-open", !settingsPanel.hidden);

    if (listView) {
      listNav.innerHTML =
        "<ul>" +
        graph.nodes
          .map(
            (n) =>
              `<li><button type="button" data-open="${escapeAttr(n.id)}" ${
                n.id === openedPath ? 'aria-current="page"' : ""
              }><span class="title">${escapeHtml(n.title)}</span><span class="path">${escapeHtml(
                n.id
              )}</span></button></li>`
          )
          .join("") +
        "</ul>";
      svg.innerHTML = "";
      return;
    }

    listNav.innerHTML = "";
    const arrowId = "wiki-graph-arrow";
    const parts = [
      `<defs><marker id="${arrowId}" viewBox="0 0 8 8" refX="8" refY="4" markerWidth="6" markerHeight="6" orient="auto-start-reverse"><path d="M0 0 L8 4 L0 8 Z" fill="#8994a8"/></marker></defs>`,
      `<g transform="translate(${view.x} ${view.y}) scale(${view.scale})">`,
    ];
    edges.forEach((edge) => {
      const source = at.get(edge.from);
      const target = at.get(edge.to);
      if (!source || !target) return;
      const on = lit(edge.from, neighbors) && lit(edge.to, neighbors);
      parts.push(
        `<line x1="${source.x}" y1="${source.y}" x2="${target.x}" y2="${target.y}" stroke="${
          on ? "#a1a9b9" : "#efefef"
        }" stroke-width="${settings.linkWidth}" vector-effect="non-scaling-stroke" ${
          settings.arrows ? `marker-end="url(#${arrowId})"` : ""
        }/>`
      );
    });
    nodes.forEach((node) => {
      const current = node.id === openedPath;
      const on = lit(node.id, neighbors);
      const r = radius(node, nodes.length);
      const showLabel = graphShowsLabel({
        count: nodes.length,
        zoom: view.scale,
        hovered: hover === node.id,
        center: current,
        threshold: settings.labelThreshold,
      });
      const fill = current ? "#25345f" : colorFor(node.id).hex;
      const stroke = hover === node.id ? "#25345f" : "transparent";
      const label = hover === node.id ? node.title : graphLabel(node.title, nodes.length);
      parts.push(
        `<g role="button" tabindex="0" data-graph-node data-graph-path="${escapeAttr(node.id)}" aria-label="${escapeAttr(
          node.title
        )}" ${current ? 'aria-current="page"' : ""} opacity="${on ? 1 : 0.16}" class="cursor-pointer">
          <circle cx="${node.x}" cy="${node.y}" r="${r}" fill="${fill}" stroke="${stroke}" stroke-width="2" vector-effect="non-scaling-stroke"/>
          ${
            showLabel
              ? `<text x="${node.x}" y="${node.y + r + 15 / unit}" text-anchor="middle" font-size="${
                  12 / unit
                }" fill="#171717">${escapeXml(label)}</text>`
              : ""
          }
          <title>${escapeXml(node.title)}</title>
        </g>`
      );
    });
    parts.push("</g>");
    svg.innerHTML = parts.join("");
  }

  function escapeHtml(s) {
    return String(s)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }
  function escapeAttr(s) {
    return escapeHtml(s);
  }
  function escapeXml(s) {
    return escapeHtml(s);
  }

  function openNode(id) {
    const node = data.nodes.find((n) => n.id === id);
    if (node?.href) location.href = node.href;
  }

  function bindSettings() {
    const search = root.querySelector("[data-graph-search]");
    if (search) search.addEventListener("input", draw);
    root.querySelectorAll("[data-scope]").forEach((btn) => {
      btn.addEventListener("click", () => {
        centerPath = btn.getAttribute("data-scope") === "local" ? openedPath || centerPath : "";
        positions = new Map();
        view = { x: 0, y: 0, scale: 1 };
        viewRef.current = view;
        syncScopeButtons();
        draw();
      });
    });
    const orphan = root.querySelector("[data-orphans]");
    if (orphan)
      orphan.addEventListener("change", () => {
        orphans = orphan.checked;
        positions = new Map();
        draw();
      });
    root.querySelectorAll("[data-setting]").forEach((input) => {
      input.addEventListener("input", () => {
        const key = input.getAttribute("data-setting");
        const value = input.type === "checkbox" ? input.checked : Number(input.value);
        settings[key] = value;
        const out = root.querySelector(`[data-setting-out="${key}"]`);
        if (out) out.textContent = Number(value).toFixed(input.step >= 1 ? 0 : 2);
        if (["repulsion", "centerStrength", "linkDistance", "linkStrength"].includes(key)) {
          positions = new Map();
        }
        draw();
      });
    });
    root.querySelector("[data-animate]")?.addEventListener("click", animateLayout);
    root.querySelector("[data-reset-settings]")?.addEventListener("click", () => {
      stopAnimation();
      settings = { ...DEFAULT_SETTINGS };
      orphans = true;
      centerPath = "";
      view = { x: 0, y: 0, scale: 1 };
      viewRef.current = view;
      positions = new Map();
      const orphanEl = root.querySelector("[data-orphans]");
      if (orphanEl) orphanEl.checked = true;
      root.querySelectorAll("[data-setting]").forEach((input) => {
        const key = input.getAttribute("data-setting");
        if (input.type === "checkbox") input.checked = !!settings[key];
        else input.value = settings[key];
        const out = root.querySelector(`[data-setting-out="${key}"]`);
        if (out) out.textContent = Number(settings[key]).toFixed(input.step >= 1 ? 0 : 2);
      });
      syncScopeButtons();
      draw();
    });
    root.querySelector("[data-close-settings]")?.addEventListener("click", () => {
      settingsPanel.hidden = true;
      settingsToggle?.setAttribute("aria-expanded", "false");
      draw();
      settingsToggle?.focus();
    });
  }

  function syncScopeButtons() {
    root.querySelectorAll("[data-scope]").forEach((btn) => {
      const local = btn.getAttribute("data-scope") === "local";
      const pressed = local ? Boolean(centerPath) : !centerPath;
      btn.setAttribute("aria-pressed", pressed ? "true" : "false");
      btn.classList.toggle("is-pressed", pressed);
    });
  }

  settingsToggle?.addEventListener("click", () => {
    settingsPanel.hidden = !settingsPanel.hidden;
    settingsToggle.setAttribute("aria-expanded", settingsPanel.hidden ? "false" : "true");
    draw();
  });
  listToggle?.addEventListener("click", () => {
    listView = !listView;
    listToggle.setAttribute("aria-pressed", listView ? "true" : "false");
    draw();
  });
  zoomOut?.addEventListener("click", () => zoomBy(1 / 1.2));
  zoomIn?.addEventListener("click", () => zoomBy(1.2));
  zoomReset?.addEventListener("click", () => {
    view = { x: 0, y: 0, scale: 1 };
    viewRef.current = view;
    positions = new Map();
    draw();
  });

  root.addEventListener("click", (event) => {
    const open = event.target.closest("[data-open]");
    if (open) openNode(open.getAttribute("data-open"));
  });

  svg.addEventListener(
    "wheel",
    (event) => {
      event.preventDefault();
      zoomAt(event.clientX, event.clientY, event.deltaY < 0 ? 1.12 : 1 / 1.12);
    },
    { passive: false }
  );

  svg.addEventListener("pointerdown", (event) => {
    if (event.button !== 0) return;
    stopAnimation();
    suppressedClick.current = null;
    const target = event.target.closest?.("[data-graph-path]");
    const path = target?.getAttribute("data-graph-path");
    const at = noteGraph();
    ensurePositions(at);
    const node = path
      ? { path, ...(positions.get(path) || { x: 50, y: 50 }) }
      : null;
    gesture.current = {
      pointerId: event.pointerId,
      x: event.clientX,
      y: event.clientY,
      view: { ...viewRef.current },
      node,
      moved: false,
    };
    if (!node) svg.setPointerCapture?.(event.pointerId);
  });

  svg.addEventListener("pointermove", (event) => {
    const current = gesture.current;
    if (!current || current.pointerId !== event.pointerId) {
      const target = event.target.closest?.("[data-graph-path]");
      const next = target?.getAttribute("data-graph-path") || null;
      if (next !== hover) {
        hover = next;
        draw();
      }
      return;
    }
    const bounds = svg.getBoundingClientRect();
    const { unit: u } = graphViewport(bounds.width, bounds.height);
    unit = u;
    const dx = event.clientX - current.x;
    const dy = event.clientY - current.y;
    if (!current.moved && Math.hypot(dx, dy) > 3) {
      current.moved = true;
      svg.setPointerCapture?.(event.pointerId);
    }
    if (current.node) {
      positions.set(current.node.path, {
        x: current.node.x + dx / (u * current.view.scale),
        y: current.node.y + dy / (u * current.view.scale),
      });
      hover = current.node.path;
      draw();
    } else {
      view = { ...current.view, x: current.view.x + dx / u, y: current.view.y + dy / u };
      viewRef.current = view;
      draw();
    }
  });

  function endGesture(event) {
    const current = gesture.current;
    if (current?.node && current.moved) {
      suppressedClick.current = current.node.path;
      setTimeout(() => {
        suppressedClick.current = null;
      }, 0);
    }
    gesture.current = null;
    if (svg.hasPointerCapture?.(event.pointerId)) svg.releasePointerCapture(event.pointerId);
  }
  svg.addEventListener("pointerup", endGesture);
  svg.addEventListener("pointercancel", (event) => {
    const current = gesture.current;
    if (current?.node) positions.set(current.node.path, { x: current.node.x, y: current.node.y });
    else if (current) {
      view = current.view;
      viewRef.current = view;
    }
    endGesture(event);
    draw();
  });

  svg.addEventListener("click", (event) => {
    const target = event.target.closest?.("[data-graph-path]");
    if (!target) return;
    const path = target.getAttribute("data-graph-path");
    const suppressed = suppressedClick.current;
    suppressedClick.current = null;
    if (suppressed === path) return;
    if (event.metaKey || event.ctrlKey) {
      centerPath = centerPath === path ? "" : path;
      positions = new Map();
      syncScopeButtons();
      draw();
      return;
    }
    openNode(path);
  });

  svg.addEventListener("keydown", (event) => {
    if (event.target !== svg || event.altKey || event.ctrlKey || event.metaKey) return;
    const moves = { ArrowLeft: [5, 0], ArrowRight: [-5, 0], ArrowUp: [0, 5], ArrowDown: [0, -5] };
    const move = moves[event.key];
    if (move) {
      event.preventDefault();
      view = { ...view, x: view.x + move[0], y: view.y + move[1] };
      viewRef.current = view;
      draw();
    } else if (event.key === "+" || event.key === "=") {
      event.preventDefault();
      zoomBy(1.2);
    } else if (event.key === "-") {
      event.preventDefault();
      zoomBy(1 / 1.2);
    } else if (event.key === "0") {
      event.preventDefault();
      view = { x: 0, y: 0, scale: 1 };
      viewRef.current = view;
      positions = new Map();
      draw();
    }
  });

  const measure = () => {
    const bounds = svg.getBoundingClientRect();
    if (bounds.width > 0 && bounds.height > 0) unit = graphViewport(bounds.width, bounds.height).unit;
  };
  measure();
  if (typeof ResizeObserver !== "undefined") new ResizeObserver(measure).observe(svg);

  bindSettings();
  syncScopeButtons();
  draw();
})();
