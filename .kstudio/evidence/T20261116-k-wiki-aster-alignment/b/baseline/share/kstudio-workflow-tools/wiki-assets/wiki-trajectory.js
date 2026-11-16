/* Wiki task trajectory — analysis map, inspector, playback, timeline. */
(function () {
  const root = document.getElementById("wiki-trajectory");
  if (!root) return;
  const data = JSON.parse(document.getElementById("wiki-trajectory-data").textContent);
  const events = Array.isArray(data.events) ? data.events.slice() : [];

  const COLORS = {
    prompt: "#3f6b45",
    plan: "#4c6fff",
    implement: "#3ba77a",
    verify: "#3f6b45",
    artifact: "#3f6b45",
    evidence: "#5b35d4",
    error: "#b42318",
    note: "#8a8a8a",
    role: "#5b35d4",
    read: "#4c6fff",
    edit: "#e07848",
    tool: "#8a8a8a",
    llm: "#3f6b45",
    mcp: "#5b35d4",
  };

  let filter = "all";
  let selected = events[0]?.id || null;
  let playing = false;
  let speed = 1;
  let axis = "step";
  let timelineCollapsed = false;
  let timer = null;
  let hoverId = null;

  const metricsEl = root.querySelector("[data-traj-metrics]");
  const filtersEl = root.querySelector("[data-traj-filters]");
  const mapEl = root.querySelector("[data-traj-map]");
  const inspectorEl = root.querySelector("[data-traj-inspector]");
  const playbackEl = root.querySelector("[data-traj-playback]");
  const timelinePanel = root.querySelector("[data-traj-timeline-panel]");
  const timelineWrap = root.querySelector("[data-traj-timeline-wrap]");
  const timeRef = root.querySelector("[data-traj-time]");
  const stepRef = root.querySelector("[data-traj-step]");

  function visible() {
    return events.filter((e) => filter === "all" || e.kind === filter);
  }

  function selectedIndex(list) {
    return list.findIndex((e) => e.id === selected);
  }

  function formatMs(ms) {
    if (ms == null || Number.isNaN(ms)) return "—";
    const s = Math.max(0, Math.round(ms / 1000));
    const m = Math.floor(s / 60);
    const r = s % 60;
    return m ? `${m}m ${String(r).padStart(2, "0")}s` : `${r}s`;
  }

  function sessionSpan(list) {
    const times = list.map((e) => e.t).filter((t) => t != null);
    if (times.length < 2) return null;
    return Math.max(...times) - Math.min(...times);
  }

  function eventColor(e) {
    if (e.kind === "error") return COLORS.error;
    return COLORS[e.kind] || COLORS.note;
  }

  function escapeHtml(s) {
    return String(s ?? "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  function renderMetrics() {
    const vis = visible();
    const roles = new Set(vis.map((e) => e.role).filter(Boolean));
    const errors = vis.filter((e) => e.kind === "error").length;
    const artifacts = vis.filter((e) => e.kind === "artifact" || e.kind === "evidence").length;
    const span = sessionSpan(events);
    const rows = [
      ["事件", String(vis.length)],
      ["席位", String(roles.size || "—")],
      ["产物", String(artifacts)],
      ["错误", String(errors), errors > 0],
      ["跨度", formatMs(span)],
    ];
    metricsEl.innerHTML = rows
      .map(
        ([label, value, danger]) =>
          `<div class="wiki-traj-metric"><dt>${escapeHtml(label)}</dt><dd class="${
            danger ? "is-danger" : ""
          }">${escapeHtml(value)}</dd></div>`
      )
      .join("");
  }

  function renderFilters() {
    const kinds = ["all", ...Array.from(new Set(events.map((e) => e.kind)))];
    filtersEl.innerHTML = kinds
      .map((k) => {
        const count = k === "all" ? events.length : events.filter((e) => e.kind === k).length;
        const pressed = filter === k;
        const color = k === "all" ? null : COLORS[k] || COLORS.note;
        return `<button type="button" class="wiki-traj-filter${pressed ? " is-active" : ""}" data-filter="${escapeHtml(
          k
        )}" aria-pressed="${pressed}" ${!pressed && count === 0 ? "disabled" : ""}>
          ${color ? `<span class="wiki-traj-filter-dot" style="background:${color}"></span>` : ""}
          ${escapeHtml(k === "all" ? "全部" : k)}
          ${k !== "all" ? `<span class="wiki-traj-filter-count">${count}</span>` : ""}
        </button>`;
      })
      .join("");
  }

  function renderMap() {
    const vis = visible();
    const count = Math.max(1, vis.length);
    const cx = 50;
    const cy = 50;
    const R = 34;
    const dots = vis
      .map((e, i) => {
        const angle = -Math.PI / 2 + (i / count) * Math.PI * 2;
        const x = cx + Math.cos(angle) * R;
        const y = cy + Math.sin(angle) * R;
        const selectedNow = e.id === selected;
        const dimmed = hoverId && hoverId !== e.id;
        return `<g data-event="${escapeHtml(e.id)}" class="wiki-traj-map-node${selectedNow ? " is-selected" : ""}${
          dimmed ? " is-dimmed" : ""
        }" transform="translate(${x} ${y})">
          <title>${escapeHtml(e.title || e.kind)}</title>
          <circle r="${selectedNow ? 2.4 : 1.5}" fill="${eventColor(e)}" stroke="${
          selectedNow ? "#171717" : "#fff"
        }" stroke-width="${selectedNow ? 0.45 : 0.25}"/>
        </g>`;
      })
      .join("");
    mapEl.innerHTML = `
      <div class="wiki-traj-map-canvas" aria-label="资源图">
        <svg viewBox="0 0 100 100" role="img">
          <circle cx="50" cy="50" r="3" fill="#171717"/>
          <text x="50" y="58" text-anchor="middle" font-size="2.6" fill="#8a8a8a">任务</text>
          ${dots}
        </svg>
      </div>
      <div class="wiki-traj-map-list" role="list">
        ${vis
          .map(
            (e, i) => `<button type="button" role="listitem" class="wiki-traj-event${
              e.id === selected ? " is-active" : ""
            }" data-event="${escapeHtml(e.id)}">
            <span class="wiki-traj-dot" style="background:${eventColor(e)}"></span>
            <span class="wiki-traj-event-body">
              <strong>${escapeHtml(e.title)}</strong>
              <span>${escapeHtml([e.kind, e.role, e.at].filter(Boolean).join(" · "))}</span>
            </span>
            <span class="wiki-traj-index">${i + 1}</span>
          </button>`
          )
          .join("")}
      </div>`;
  }

  function renderInspector() {
    const event = events.find((e) => e.id === selected);
    if (!event) {
      inspectorEl.innerHTML = `<div class="wiki-traj-empty">无选中事件</div>`;
      return;
    }
    const index = events.findIndex((e) => e.id === event.id);
    const span = sessionSpan(events);
    const first = Math.min(...events.map((e) => e.t).filter((t) => t != null));
    const elapsed = event.t != null && Number.isFinite(first) ? event.t - first : null;
    const href = event.href
      ? `<p class="wiki-traj-inspector-link"><a href="${escapeHtml(event.href)}">${escapeHtml(
          event.href_label || "打开产物"
        )}</a></p>`
      : "";
    inspectorEl.innerHTML = `
      <header class="wiki-traj-inspector-header">
        <p class="wiki-traj-mono">步骤 ${index + 1} / ${events.length}${
      span != null && elapsed != null ? ` · ${formatMs(elapsed)} / ${formatMs(span)}` : ""
    }</p>
        <h3><span class="wiki-traj-status-dot" style="background:${eventColor(event)}"></span>${escapeHtml(
          event.title
        )}</h3>
      </header>
      <dl class="wiki-traj-inspector-grid">
        <div><dt>类型</dt><dd>${escapeHtml(event.kind)}</dd></div>
        <div><dt>席位</dt><dd>${escapeHtml(event.role || "—")}</dd></div>
        <div><dt>时间</dt><dd>${escapeHtml(event.at || "—")}</dd></div>
        <div><dt>说明</dt><dd>${escapeHtml(event.detail || "—")}</dd></div>
      </dl>
      ${href}`;
  }

  function renderPlayback() {
    const vis = visible();
    const idx = selectedIndex(vis);
    const scopeIdx = selectedIndex(events);
    const span = sessionSpan(events);
    const first = Math.min(...events.map((e) => e.t).filter((t) => t != null));
    const selectedEvent = events.find((e) => e.id === selected);
    const elapsed =
      selectedEvent?.t != null && Number.isFinite(first) ? selectedEvent.t - first : null;
    if (stepRef) stepRef.textContent = `步骤 ${scopeIdx + 1} / ${events.length}`;
    if (timeRef) {
      timeRef.textContent =
        span != null ? `${elapsed != null ? formatMs(elapsed) : "—"} / ${formatMs(span)}` : "—";
    }
    playbackEl.querySelectorAll("[data-axis]").forEach((btn) => {
      btn.setAttribute("aria-pressed", btn.getAttribute("data-axis") === axis ? "true" : "false");
      btn.classList.toggle("is-pressed", btn.getAttribute("data-axis") === axis);
    });
    playbackEl.querySelectorAll("[data-speed]").forEach((btn) => {
      btn.setAttribute("aria-pressed", Number(btn.getAttribute("data-speed")) === speed ? "true" : "false");
      btn.classList.toggle("is-pressed", Number(btn.getAttribute("data-speed")) === speed);
    });
    const playBtn = playbackEl.querySelector("[data-traj-play]");
    if (playBtn) {
      playBtn.setAttribute("aria-pressed", playing ? "true" : "false");
      playBtn.classList.toggle("is-playing", playing);
      playBtn.innerHTML = playing
        ? '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7"><rect x="6" y="4" width="4" height="16"/><rect x="14" y="4" width="4" height="16"/></svg>暂停'
        : '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7"><polygon points="6 3 20 12 6 21 6 3"/></svg>播放';
      playBtn.disabled = vis.length < 2;
    }
    const prev = playbackEl.querySelector("[data-traj-prev]");
    const next = playbackEl.querySelector("[data-traj-next]");
    if (prev) prev.disabled = idx <= 0;
    if (next) next.disabled = idx < 0 || idx >= vis.length - 1;
    const collapse = playbackEl.querySelector("[data-traj-collapse]");
    if (collapse) {
      collapse.setAttribute("aria-expanded", timelineCollapsed ? "false" : "true");
      collapse.innerHTML = timelineCollapsed
        ? '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7"><polyline points="18 15 12 9 6 15"/></svg>'
        : '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7"><polyline points="6 9 12 15 18 9"/></svg>';
    }
  }

  function renderTimeline() {
    if (timelinePanel) timelinePanel.hidden = timelineCollapsed;
    if (!timelineWrap) return;
    const vis = visible();
    const scope = events;
    const max = Math.max(1, scope.length - 1);
    const idx = Math.max(0, selectedIndex(scope));
    const progress = max ? idx / max : 0;
    const ticks = [];
    for (let i = 0; i < Math.min(8, scope.length); i++) {
      const at = Math.round((i / Math.max(1, Math.min(7, scope.length - 1))) * max);
      ticks.push(at);
    }
    const lanes = ["tasks", "events"];
    timelineWrap.innerHTML = `
      <div class="wiki-traj-timeline-body">
        <div class="wiki-traj-lane-labels">
          <span>任务</span><span>事件</span>
        </div>
        <div class="wiki-traj-timeline-track" role="slider" tabindex="0" aria-label="任务轨迹时间线"
          aria-valuemin="1" aria-valuemax="${Math.max(1, scope.length)}" aria-valuenow="${idx + 1}">
          <svg viewBox="0 0 1000 128" preserveAspectRatio="none" class="wiki-traj-timeline-svg">
            ${lanes
              .map((_, lane) => {
                const y = 24 + lane * 40;
                return scope
                  .map((e, i) => {
                    const x = max ? (i / max) * 980 + 10 : 10;
                    const on = vis.some((v) => v.id === e.id);
                    return `<circle cx="${x}" cy="${y}" r="${e.id === selected ? 5 : 3.5}" fill="${
                      on ? eventColor(e) : "#d0d0d0"
                    }" data-event="${escapeHtml(e.id)}" opacity="${on ? 1 : 0.35}"/>`;
                  })
                  .join("");
              })
              .join("")}
          </svg>
          <div class="wiki-traj-playhead" data-traj-playhead style="left:${progress * 100}%">
            <span></span>
          </div>
        </div>
      </div>
      <div class="wiki-traj-ruler">
        ${ticks
          .map((t, i) => {
            const left = max ? (t / max) * 100 : 0;
            const label = axis === "time" && scope[t]?.at ? scope[t].at.slice(11, 16) || String(t + 1) : String(t + 1);
            return `<span style="left:${left}%; transform:${
              i === 0 ? "none" : i === ticks.length - 1 ? "translateX(-100%)" : "translateX(-50%)"
            }">${escapeHtml(label)}</span>`;
          })
          .join("")}
      </div>
      <div class="wiki-traj-overview" aria-hidden="true">
        ${scope
          .map((e) => {
            const on = vis.some((v) => v.id === e.id);
            return `<span style="background:${on ? eventColor(e) : "#e8e8e8"}; opacity:${on ? 0.55 : 0.25}"></span>`;
          })
          .join("")}
      </div>`;
  }

  function render() {
    renderMetrics();
    renderFilters();
    renderMap();
    renderInspector();
    renderPlayback();
    renderTimeline();
  }

  function selectByOffset(offset) {
    const vis = visible();
    if (!vis.length) return;
    let idx = selectedIndex(vis);
    if (idx < 0) idx = 0;
    idx = Math.max(0, Math.min(vis.length - 1, idx + offset));
    selected = vis[idx].id;
    render();
  }

  function stop() {
    playing = false;
    if (timer) {
      clearInterval(timer);
      timer = null;
    }
    renderPlayback();
  }

  function play() {
    const vis = visible();
    if (vis.length < 2) return;
    playing = true;
    renderPlayback();
    if (timer) clearInterval(timer);
    timer = setInterval(() => {
      const visNow = visible();
      const idx = selectedIndex(visNow);
      if (idx >= visNow.length - 1) {
        stop();
        return;
      }
      selected = visNow[idx + 1].id;
      render();
    }, Math.max(80, 1000 / speed));
  }

  root.addEventListener("click", (event) => {
    const filterBtn = event.target.closest("[data-filter]");
    if (filterBtn) {
      filter = filterBtn.getAttribute("data-filter");
      const vis = visible();
      if (!vis.some((e) => e.id === selected)) selected = vis[0]?.id || null;
      stop();
      render();
      return;
    }
    const eventBtn = event.target.closest("[data-event]");
    if (eventBtn) {
      selected = eventBtn.getAttribute("data-event");
      stop();
      render();
      return;
    }
    if (event.target.closest("[data-traj-prev]")) selectByOffset(-1);
    if (event.target.closest("[data-traj-next]")) selectByOffset(1);
    if (event.target.closest("[data-traj-play]")) {
      if (playing) stop();
      else play();
    }
    const axisBtn = event.target.closest("[data-axis]");
    if (axisBtn) {
      axis = axisBtn.getAttribute("data-axis");
      render();
    }
    const speedBtn = event.target.closest("[data-speed]");
    if (speedBtn) {
      speed = Number(speedBtn.getAttribute("data-speed"));
      if (playing) play();
      else renderPlayback();
    }
    if (event.target.closest("[data-traj-collapse]")) {
      stop();
      timelineCollapsed = !timelineCollapsed;
      render();
    }
  });

  root.addEventListener("pointermove", (event) => {
    const node = event.target.closest("[data-event]");
    const next = node?.getAttribute("data-event") || null;
    if (next !== hoverId && event.target.closest("[data-traj-map]")) {
      hoverId = next;
      renderMap();
    }
  });

  timelineWrap?.addEventListener("click", (event) => {
    const track = event.target.closest(".wiki-traj-timeline-track");
    if (!track) return;
    const rect = track.getBoundingClientRect();
    const ratio = Math.max(0, Math.min(1, (event.clientX - rect.left) / rect.width));
    const idx = Math.round(ratio * Math.max(0, events.length - 1));
    if (events[idx]) {
      selected = events[idx].id;
      stop();
      render();
    }
  });

  window.addEventListener("keydown", (event) => {
    if (event.defaultPrevented || event.metaKey || event.ctrlKey || event.altKey) return;
    const tag = (event.target && event.target.tagName) || "";
    if (/INPUT|TEXTAREA|SELECT|BUTTON/.test(tag) && event.code !== "Space") return;
    if (event.code === "Space") {
      event.preventDefault();
      if (playing) stop();
      else play();
    } else if (event.key === "ArrowLeft") {
      event.preventDefault();
      selectByOffset(event.shiftKey ? -10 : -1);
    } else if (event.key === "ArrowRight") {
      event.preventDefault();
      selectByOffset(event.shiftKey ? 10 : 1);
    } else if (event.key === "Home") {
      event.preventDefault();
      if (visible()[0]) {
        selected = visible()[0].id;
        stop();
        render();
      }
    } else if (event.key === "End") {
      event.preventDefault();
      const vis = visible();
      if (vis.length) {
        selected = vis[vis.length - 1].id;
        stop();
        render();
      }
    }
  });

  render();
})();
