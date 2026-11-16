/* Static workspace analysis, following Aster Studio's map / inspector / replay workbench. */
(function () {
  const root = document.getElementById("wiki-trajectory");
  if (!root) return;
  const data = JSON.parse(document.getElementById("wiki-trajectory-data").textContent);
  const $ = (selector) => root.querySelector(selector);
  const esc = (s) => String(s ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
  const taskOptions = Array.isArray(data.task_options) ? data.task_options : [];
  function initTaskSelector() {
    const header = $("[data-traj-task-header]");
    if (!header) return;
    header.hidden = false;
    $("[data-task-select]").hidden = taskOptions.length === 0;
    if (!taskOptions.length) return;
    const host = $("[data-task-select]"), trigger = $("[data-task-trigger]"), popup = $("[data-task-popup]");
    const input = $("[data-task-search]"), list = $("[data-task-options]");
    let open = false, filtered = taskOptions, active = Math.max(0, taskOptions.findIndex((task) => task.id === data.task.id));
    trigger.dataset.selectedValue = data.task.id;
    $("[data-task-value]").textContent = data.task.title;
    trigger.title = data.task.title;
    function positionPopup() {
      if (!open) return;
      const rect = trigger.getBoundingClientRect();
      const width = Math.min(Math.max(rect.width, 160), Math.max(0, innerWidth - 16));
      popup.style.width = `${width}px`;
      popup.style.left = `${Math.max(8, Math.min(rect.left, innerWidth - width - 8))}px`;
      const below = Math.max(0, innerHeight - rect.bottom - 14), above = Math.max(0, rect.top - 14);
      const height = popup.scrollHeight, openAbove = height > below && above > below;
      popup.style.maxHeight = `${openAbove ? above : below}px`;
      popup.style.top = `${openAbove ? rect.top - Math.min(height, above) - 6 : rect.bottom + 6}px`;
    }
    function renderOptions() {
      list.innerHTML = filtered.length ? filtered.map((task, index) => `<li id="wiki-traj-task-option-${index}" role="option" aria-label="${esc(task.title)}" aria-selected="${task.id === data.task.id}" class="${index === active ? "is-active" : ""}" data-task-option="${esc(task.id)}" title="${esc(task.title)}"><button type="button" tabindex="-1">${esc(task.title)}</button></li>`).join("") : '<li class="wiki-traj-task-empty" data-task-empty>无结果</li>';
      if (filtered[active]) input.setAttribute("aria-activedescendant", `wiki-traj-task-option-${active}`);
      else input.removeAttribute("aria-activedescendant");
      const option = list.children[active];
      if (option && (option.offsetTop < list.scrollTop || option.offsetTop + option.offsetHeight > list.scrollTop + list.clientHeight)) option.scrollIntoView({ block:"nearest" });
      positionPopup();
    }
    function closeMenu(returnFocus = true) {
      open = false; popup.hidden = true; trigger.setAttribute("aria-expanded", "false");
      if (returnFocus) trigger.focus({ preventScroll:true });
    }
    function openMenu(index) {
      input.value = ""; filtered = taskOptions;
      active = index ?? Math.max(0, taskOptions.findIndex((task) => task.id === data.task.id));
      open = true; popup.hidden = false; trigger.setAttribute("aria-expanded", "true");
      renderOptions(); input.focus({ preventScroll:true });
    }
    function pick(task) {
      closeMenu();
      if (task.id !== data.task.id) location.assign(task.href + "#analysis-task");
    }
    function onKeyDown(event) {
      if (event.isComposing) return;
      if (event.key.length === 1 && event.key.trim() && !event.altKey && !event.ctrlKey && !event.metaKey && (!open || event.target === trigger)) {
        const rows = open ? filtered : taskOptions;
        const start = open ? active : rows.findIndex((task) => task.id === data.task.id);
        for (let offset = 1; offset <= rows.length; offset++) {
          const index = (start + offset + rows.length) % rows.length;
          if (rows[index].title.toLocaleLowerCase().split(/\s+/).some((word) => word.startsWith(event.key.toLocaleLowerCase()))) {
            event.preventDefault(); if (open) { active = index; renderOptions(); } else openMenu(index); return;
          }
        }
      }
      if (!open) {
        if (["ArrowDown", "ArrowUp", "Enter", " "].includes(event.key)) { event.preventDefault(); openMenu(); }
        return;
      }
      if (event.key === "Escape") { event.preventDefault(); event.stopPropagation(); closeMenu(); return; }
      if (event.key === "Tab") { closeMenu(); return; }
      if (["ArrowDown", "ArrowUp", "Home", "End"].includes(event.key)) {
        event.preventDefault(); event.stopPropagation();
        active = event.key === "Home" ? 0 : event.key === "End" ? filtered.length - 1 : Math.max(0, Math.min(filtered.length - 1, active + (event.key === "ArrowUp" ? -1 : 1)));
        renderOptions(); return;
      }
      if (event.key === "Enter" || (event.key === " " && event.target === trigger)) { event.preventDefault(); if (filtered[active]) pick(filtered[active]); }
    }
    trigger.addEventListener("click", () => open ? closeMenu() : openMenu());
    trigger.addEventListener("keydown", onKeyDown); input.addEventListener("keydown", onKeyDown);
    input.addEventListener("input", () => {
      const query = input.value.trim().toLocaleLowerCase();
      filtered = taskOptions.filter((task) => `${task.title} ${task.id}`.toLocaleLowerCase().includes(query)); active = 0; renderOptions();
    });
    list.addEventListener("mousedown", (event) => event.preventDefault());
    list.addEventListener("click", (event) => {
      const option = event.target.closest("[data-task-option]");
      if (option) pick(taskOptions.find((task) => task.id === option.dataset.taskOption));
    });
    list.addEventListener("pointermove", (event) => {
      const option = event.target.closest("[data-task-option]");
      if (!option) return;
      const index = filtered.findIndex((task) => task.id === option.dataset.taskOption);
      if (index === active) return;
      active = index; list.querySelectorAll("[data-task-option]").forEach((row, i) => row.classList.toggle("is-active", i === active));
      input.setAttribute("aria-activedescendant", `wiki-traj-task-option-${active}`);
    });
    document.addEventListener("pointerdown", (event) => { if (open && !host.contains(event.target)) closeMenu(false); });
    document.addEventListener("focusin", (event) => { if (open && !host.contains(event.target)) closeMenu(false); });
    window.addEventListener("resize", positionPopup);
    window.addEventListener("scroll", (event) => { if (!popup.contains(event.target)) positionPopup(); }, true);
    if (location.hash === "#analysis-task") trigger.focus({ preventScroll:true });
  }
  initTaskSelector();
  const events = (data.events || []).filter((e) => !String(e.time_source || "").startsWith("文件修改时间") && !String(e.time_source || "").startsWith("任务台账")).map((e, index) => ({ ...e, seq: index, paths: Array.isArray(e.paths) ? e.paths : [] }));
  const byId = new Map(events.map((e) => [e.id, e]));
  if (!events.length) {
    const message = data.project_scope && !taskOptions.length ? "没有可分析的任务" : "暂无执行记录";
    ($("[data-traj-content]") || root).innerHTML = `<div class="wiki-traj-empty" role="status">${message}</div>`;
    return;
  }
  const number = (value) => Number.isFinite(value) ? value.toLocaleString("zh-CN") : "—";
  const labels = { all:"全部", prompt:"用户指令", plan:"规划", implement:"实施", verify:"验证", artifact:"产物", evidence:"证据", error:"错误", note:"记录", role:"席位", read:"探索", search:"搜索", edit:"文件编辑", tool:"工具事件", exec:"命令", llm:"模型", mcp:"MCP", skill:"技能", subagent:"子智能体", task:"任务", model_switch:"模型切换", compaction:"上下文压缩", delay:"等待", response:"回复" };
  const resourceLabels = { files:"文件", shell:"Shell", tools:"工具", mcp:"MCP", models:"模型", outputs:"产物", subagents:"子 Agent", errors:"错误" };
  const colors = { files:"#4c6fff", shell:"#8a8a8a", tools:"#8a8a8a", mcp:"#5b35d4", models:"#3f6b45", outputs:"#3f6b45", subagents:"#5b35d4", errors:"#b42318" };
  const statusLabels = { unknown:"未知", success:"已完成", error:"失败", running:"进行中" };
  const toolKinds = new Set(["read", "search", "edit", "exec", "tool", "mcp", "skill", "subagent", "verify"]);
  const phases = ["context", "action", "verify"];
  const phaseLabels = { context:"上下文", action:"行动", verify:"验证" };
  const phasePorts = { context:{x:0,y:-94}, action:{x:81,y:47}, verify:{x:-81,y:47} };
  const motion = window.matchMedia("(prefers-reduced-motion: reduce)");
  const timed = events.length > 0 && events.every((e) => Number.isFinite(e.t));
  const firstTime = timed ? Math.min(...events.map((e) => e.t)) : null;
  const span = timed ? Math.max(...events.map((e) => e.t)) - firstTime : null;
  const timeAvailable = timed;
  let selected = events[0]?.id || null;
  let filters = [];
  let axis = "step";
  let speed = 1;
  let playing = false;
  let collapsed = false;
  let raf = null;
  let clockStart = 0;
  let clockProgress = 0;
  let range = [0, 1];
  let mapSize = { width: 800, height: 500 };
  let camera = { x: 0, y: 0, scale: 1 };
  let cameraOwner = "program";
  let dragged = new Map();
  let mapGesture = null;
  let suppressMapClick = false;
  let timelineGesture = null;
  let moreOpen = false;
  let previousLoopPosition = null;
  let phaseAnimations = [];
  let collapseAnimation = null;
  let cluster = null;
  let clusterPage = 0;
  const map = $("[data-traj-map]");
  const inspector = $("[data-traj-inspector]");
  const timeline = $("[data-traj-timeline-wrap]");

  function icon(name, size = 14) {
    const paths = {
      play:'<polygon points="6 3 20 12 6 21 6 3"/>', pause:'<path d="M6 4v16M18 4v16"/>',
      down:'<path d="m6 9 6 6 6-6"/>', up:'<path d="m6 15 6-6 6 6"/>',
      context:'<path d="m12 3 9 5-9 5-9-5 9-5Zm-9 9 9 5 9-5M3 16l9 5 9-5"/>',
      action:'<path d="M14.7 6.3a5.5 5.5 0 0 0-6.9 6.9L3 18l3 3 4.8-4.8a5.5 5.5 0 0 0 6.9-6.9L14 13l-3-3 3.7-3.7Z"/>',
      verify:'<path d="m3 6 2 2 3-4M11 6h10M3 13l2 2 3-4M11 13h10M3 20l2 2 3-4M11 20h10"/>',
      file:'<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8l-6-6Zm0 0v6h6M8 13h8M8 17h5"/>',
      copy:'<rect x="8" y="8" width="13" height="13" rx="2"/><path d="M16 8V4a2 2 0 0 0-2-2H4a2 2 0 0 0-2 2v10a2 2 0 0 0 2 2h4"/>',
      tasks:'<path d="M9 5h12M9 12h12M9 19h12M3 5h1M3 12h1M3 19h1"/>',
      events:'<path d="M2 12h5l3-9 4 18 3-9h5"/>', tokens:'<ellipse cx="12" cy="6" rx="8" ry="3"/><path d="M4 6v6c0 4 16 4 16 0V6M4 12v6c0 4 16 4 16 0v-6"/>',
      reset:'<path d="M3 10a9 9 0 1 1 2 8M3 3v7h7"/>'
    };
    return `<svg aria-hidden="true" width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">${paths[name] || paths.events}</svg>`;
  }
  const msFormatter = new Intl.NumberFormat("zh-CN", { style:"unit",unit:"millisecond",unitDisplay:"narrow",maximumFractionDigits:0 });
  const secFormatter = new Intl.NumberFormat("zh-CN", { style:"unit",unit:"second",unitDisplay:"narrow",maximumFractionDigits:1 });
  const minFormatter = new Intl.NumberFormat("zh-CN", { style:"unit",unit:"minute",unitDisplay:"narrow",maximumFractionDigits:0 });
  const durationList = new Intl.ListFormat("zh-CN", { style:"narrow",type:"unit" });
  function duration(ms) {
    if (!Number.isFinite(ms)) return "—";
    if (ms < 1000) return msFormatter.format(ms);
    const tenths = Math.round(ms / 100);
    return tenths < 600 ? secFormatter.format(tenths / 10) : durationList.format([minFormatter.format(Math.floor(tenths / 600)), secFormatter.format(tenths % 600 / 10)]);
  }
  function timeLabel(ms) {
    const seconds = Math.max(0, Math.floor(ms / 1000));
    return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`;
  }
  function eventColor(e) {
    if (e.status === "error" || e.kind === "error" || e.kind === "compaction") return colors.errors;
    if (e.signals?.some((signal) => signal.kind === "delay")) return "#e07848";
    if (e.signals?.some((signal) => signal.kind === "model_switch")) return colors.models;
    if (["edit", "delay"].includes(e.kind)) return "#e07848";
    if (["read", "search", "plan"].includes(e.kind)) return colors.files;
    if (["mcp", "skill", "subagent", "role", "evidence"].includes(e.kind)) return colors.mcp;
    if (["prompt", "llm", "model_switch", "artifact"].includes(e.kind)) return colors.models;
    return colors.shell;
  }
  function matches(e, filter) {
    if (filter === "error") return e.status === "error" || e.kind === "error";
    if (filter === "tool") return toolKinds.has(e.kind);
    if (filter === "read") return ["read", "search"].includes(e.kind);
    if (filter === "llm") return e.kind === "llm" || e.kind === "model_switch" || (e.kind === "response" && Boolean(e.model));
    if (["model_switch", "delay"].includes(filter)) return e.kind === filter || e.signals?.some((s) => s.kind === filter);
    return e.kind === filter;
  }
  function visible() {
    const list = filters.length ? events.filter((e) => filters.some((filter) => matches(e, filter))) : events.slice();
    return axis === "time" && timeAvailable ? list.sort((a,b) => a.t - b.t || a.seq - b.seq) : list;
  }
  function progress(e) { return axis === "time" && timeAvailable ? (e.t - firstTime) / Math.max(1,span) : e.seq / Math.max(1, events.length - 1); }
  function selectedProgress() { return byId.has(selected) ? progress(byId.get(selected)) : 0; }
  function phaseFor(e) {
    if (e.kind === "task" && ["started", "completed"].includes(e.stage)) return null;
    if (["prompt", "read", "search", "compaction", "plan", "note"].includes(e.kind)) return "context";
    if (e.kind === "verify") return "verify";
    return ["edit", "exec", "tool", "mcp", "skill", "subagent", "task", "artifact", "implement", "role"].includes(e.kind) ? "action" : null;
  }
  function projection() {
    let phase = "context", position = 0;
    const models = new Map();
    const latest = {}, eventPhases = new Map();
    let state = { phase, position, latest: {}, model: null, event: null };
    for (const e of events) {
      const agent = e.role || e.agentId || "";
      if (typeof e.model === "string") models.set(agent,e.model);
      const next = phaseFor(e);
      if (next) { position += (phases.indexOf(next) - phases.indexOf(phase) + 3) % 3; phase = next; latest[phase] = e; }
      eventPhases.set(e.id, phase);
      if (e.id === selected) state = { phase, position, latest: { ...latest }, model:models.get(agent), event: e };
    }
    return { ...state, eventPhases };
  }

  const resources = new Map();
  function addResource(category, label, e, key = label) {
    const id = `${category}:${key}`;
    if (!resources.has(id)) resources.set(id, { id, category, label, eventIds: [] });
    if (resources.get(id).eventIds.at(-1) !== e.id) resources.get(id).eventIds.push(e.id);
  }
  for (const e of events) {
    if (typeof e.tool_name === "string" && e.tool_name) addResource("tools", e.tool_name, e);
    e.paths.forEach((path) => addResource("files", path, e));
    if (["exec", "verify"].includes(e.kind) && typeof e.command === "string") {
      const words = e.command.trim().split(/\s+/);
      addResource("shell", ["git", "npm", "pnpm", "yarn", "cargo", "go", "docker", "gh"].includes(words[0]) ? words.slice(0, 2).join(" ") : words[0], e);
    }
    if (e.kind === "mcp") addResource("mcp", e.title?.split("__")[1] || "MCP", e);
    if (typeof e.model === "string") addResource("models", e.model, e);
    if (e.kind === "artifact") addResource("outputs", e.paths[0] || e.title || "artifact", e);
    if (e.kind === "subagent" || (e.kind === "task" && !["started", "completed"].includes(e.stage))) addResource("subagents", e.title || e.role || e.agentId, e, e.role || e.agentId || "unknown");
    if (e.status === "error" || e.kind === "error") addResource("errors", e.title || "error", e);
  }
  const categories = Object.keys(resourceLabels).filter((category) => [...resources.values()].some((r) => r.category === category));
  const categoryNodes = categories.map((category) => ({ id:`category:${category}`, category, label:resourceLabels[category], eventIds:[...new Set([...resources.values()].filter((r) => r.category === category).flatMap((r) => r.eventIds))], inner:true }));
  const resourceNodes = categories.flatMap((category) => [...resources.values()].filter((r) => r.category === category).sort((a,b) => a.id.localeCompare(b.id)));
  const allNodes = [...categoryNodes, ...resourceNodes];
  const windowed = allNodes.length > 500;
  let inventoryPage = 0;
  let inventoryQuery = "";

  map.innerHTML = `<div class="wiki-traj-map-canvas" data-map-canvas data-camera-owner="program" data-camera-motion="${motion.matches ? "instant" : "redirect"}">
    <svg data-resource-svg role="group" tabindex="0" aria-label="资源图" aria-description="拖动平移或移动资源，滚轮缩放；方向键平移，+/- 缩放，0 复位，Esc 清除选择。"></svg>
    <div class="wiki-traj-loop" data-traj-loop role="region" aria-label="智能体循环"></div>
  </div>${windowed ? '<details class="wiki-traj-inventory"><summary>资源列表</summary><input type="search" data-resource-search aria-label="搜索资源" placeholder="搜索资源"/><nav data-resource-inventory aria-label="资源列表"></nav></details>' : ""}`;
  const canvas = $("[data-map-canvas]");
  const svg = $("[data-resource-svg]");
  const loop = $("[data-traj-loop]");

  function layout() {
    const inner = Math.max(250, Math.min(mapSize.width, mapSize.height) * 0.45);
    const outer = inner + 160;
    const weights = categories.map((category) => Math.max(3, resourceNodes.filter((r) => r.category === category).length));
    const total = weights.reduce((sum, weight) => sum + weight, 0);
    const points = new Map();
    let next = -Math.PI / 2;
    categories.forEach((category, index) => {
      const step = weights[index] / total * Math.PI * 2;
      const angle = next + step / 2; next += step;
      points.set(`category:${category}`, { x:Math.cos(angle) * inner, y:Math.sin(angle) * inner, angle });
      const children = resourceNodes.filter((r) => r.category === category);
      children.forEach((r, i) => {
        const theta = angle - step * 0.4 + (i + 0.5) * step * 0.8 / children.length;
        points.set(r.id, { x:Math.cos(theta) * outer, y:Math.sin(theta) * outer, angle:theta });
      });
    });
    for (const [id, point] of dragged) points.set(id, { ...points.get(id), ...point });
    return points;
  }
  function renderMap() {
    const focused = document.activeElement?.getAttribute("data-resource");
    const loopFocus = document.activeElement?.getAttribute("data-phase");
    const e = byId.get(selected);
    const activeIds = new Set(visible().map((event) => event.id));
    const picked = resourceNodes.find((r) => r.eventIds.includes(selected));
    const highlight = new Set(picked ? [picked.id, `category:${picked.category}`] : selected && allNodes.length ? ["center"] : []);
    const projectionState = projection();
    const points = layout();
    const loopSize = Math.min(280, mapSize.width * 0.48, mapSize.height * 0.5);
    const shown = windowed ? allNodes.filter((r) => r.inner || highlight.has(r.id)) : allNodes;
    if (cameraOwner === "program") {
      const positions = [{x:0,y:0}, ...shown.map((node) => points.get(node.id))];
      const minX = Math.min(...positions.map((p) => p.x)), maxX = Math.max(...positions.map((p) => p.x + 16));
      const minY = Math.min(...positions.map((p) => p.y)), maxY = Math.max(...positions.map((p) => p.y + 16));
      const padX = Math.floor((mapSize.width - mapSize.width / 1.08) * 0.5), padY = Math.floor((mapSize.height - mapSize.height / 1.08) * 0.5);
      const zoom = Math.max(0.1,Math.min(2,(mapSize.width - 2 * padX) / (maxX - minX),(mapSize.height - 2 * padY) / (maxY - minY)));
      camera = { scale:zoom, x:-(minX + maxX) / 2 * zoom, y:-(minY + maxY) / 2 * zoom };
    }
    const cx = mapSize.width / 2 + camera.x + 8 * camera.scale, cy = mapSize.height / 2 + camera.y + 8 * camera.scale;
    const pointAt = (id) => { const p = points.get(id); return { x:mapSize.width / 2 + camera.x + (p.x + 8) * camera.scale, y:mapSize.height / 2 + camera.y + (p.y + 8) * camera.scale, angle:p.angle }; };
    let parts = [];
    for (const r of shown) {
      const target = pointAt(r.id);
      const highlighted = highlight.has(r.id);
      let sources = [];
      if (r.inner) {
        const used = [...new Set(r.eventIds.map((id) => projectionState.eventPhases.get(id)))];
        sources = used.map((phase) => ({ x:cx + phasePorts[phase].x * loopSize / 360, y:cy + phasePorts[phase].y * loopSize / 360, phase }));
      } else sources = [pointAt(`category:${r.category}`)];
      for (const source of sources) {
        const on = highlighted && (!source.phase || source.phase === projectionState.phase);
        const color = on ? e?.status === "error" ? colors.errors : colors[r.category] : "#d4d4d4";
        parts.push(`<line x1="${source.x}" y1="${source.y}" x2="${target.x}" y2="${target.y}" stroke="${color}" stroke-width="${on ? 1.8 : 1}"/>`);
      }
    }
    for (const r of shown) {
      const p = pointAt(r.id);
      const on = highlight.has(r.id);
      const matched = r.eventIds.some((id) => activeIds.has(id));
      const observed = r.eventIds.some((id) => (byId.get(id)?.seq ?? Infinity) <= (e?.seq ?? Infinity));
      const changed = r.category === "files" && r.eventIds.some((id) => byId.get(id)?.kind === "edit" && byId.get(id).seq <= (e?.seq ?? Infinity));
      const color = changed ? "#e07848" : colors[r.category];
      const left = Math.cos(p.angle) < 0;
      const angle = r.inner || mapSize.height < 350 ? 0 : (p.angle * 180 / Math.PI) + (left ? 180 : 0);
      const label = r.category === "files" ? r.label.split("/").at(-1) : r.label;
      const compact = mapSize.height < 350 && !on && !r.inner;
      const count = windowed && r.inner ? resourceNodes.filter((node) => node.category === r.category).length : null;
      parts.push(`<g role="button" tabindex="0" data-resource="${esc(r.id)}" aria-label="${esc(r.label)}" aria-pressed="${on}" opacity="${matched ? highlight.size && !on ? 0.38 : 1 : 0.35}">
        <title>${esc(r.label)} · ${r.eventIds.length} 条记录</title>
        ${on ? `<circle cx="${p.x}" cy="${p.y}" r="8" fill="white" stroke="${color}" stroke-width="2"/>` : ""}
        <circle cx="${p.x}" cy="${p.y}" r="4" fill="${observed ? color : "white"}" stroke="${observed ? color : "#c5c5c5"}"/>
        ${!compact ? `<g transform="translate(${p.x} ${p.y}) rotate(${angle})"><text x="${left ? -13 : 13}" y="4" text-anchor="${left ? "end" : "start"}" fill="${on ? "#171717" : observed ? "#3f3f3f" : "#8a8a8a"}" font-size="11" font-weight="${on ? 600 : 400}">${esc(label.length > 19 ? label.slice(0, 18) + "…" : label)}${count === null ? "" : ` ${count}`}</text></g>` : ""}
      </g>`);
    }
    svg.setAttribute("viewBox", `0 0 ${mapSize.width} ${mapSize.height}`);
    svg.innerHTML = parts.join("");
    canvas.dataset.cameraOwner = cameraOwner;
    loop.style.cssText = `width:${loopSize}px;height:${loopSize * 0.75}px;left:${cx - loopSize / 2}px;top:${cy - loopSize * 132 / 360}px`;
    loop.dataset.analysisLoopPhase = projectionState.phase;
    loop.dataset.analysisLoopMotion = motion.matches ? "instant" : "transition";
    const phaseColor = e?.status === "error" ? colors.errors : colors.files;
    if (!loop.firstElementChild) loop.innerHTML = `<svg aria-hidden="true" viewBox="0 0 360 270">
      <circle cx="180" cy="132" r="94" fill="white" stroke="#e5e5e5" stroke-width="1.7"/>
      <circle data-loop-ring cx="180" cy="132" r="94" fill="none" stroke="${phaseColor}" stroke-width="1.7" stroke-dasharray="197 591" style="transform-origin:180px 132px;transform:rotate(${projectionState.position * 120 - 90}deg)"/>
      <path d="m258 79 1 7 6-3 M185 225 l-6 1 3-6 M98 88 l-3-6-3 6" fill="none" stroke="#8a8a8a" stroke-width="1.3"/>
      ${phases.map((phase) => `<circle data-loop-port="${phase}" cx="${180 + phasePorts[phase].x}" cy="${132 + phasePorts[phase].y}" r="4.5" fill="white" stroke="${phase === projectionState.phase ? phaseColor : "#c5c5c5"}" stroke-width="1.7"/>`).join("")}
      <g data-loop-orbit style="transform-origin:180px 132px;transform:rotate(${projectionState.position * 120}deg)"><circle cx="180" cy="38" r="8" fill="none" stroke="${phaseColor}" opacity="0.2"/><circle cx="180" cy="38" r="3" fill="${phaseColor}" stroke="white" stroke-width="1.7"/></g>
    </svg><div class="wiki-traj-loop-center"><img src="../assets/kense-icon.png" alt=""/><span title="${esc(projectionState.model || "模型")}">${esc(projectionState.model || "模型")}</span><small style="color:${e?.status === "error" ? colors.errors : "#8a8a8a"}">${statusLabels[e?.status] || "未知"}</small></div>
    ${phases.map((phase, i) => `<button type="button" data-phase="${phase}" ${projectionState.latest[phase] ? `data-event="${esc(projectionState.latest[phase].id)}"` : "disabled"} aria-label="${phaseLabels[phase]}" aria-pressed="${phase === projectionState.phase}" class="wiki-traj-phase wiki-traj-phase-${phase}" style="color:${phase === projectionState.phase ? phaseColor : "#8a8a8a"};top:${i === 0 ? loopSize * 38 / 360 - 30 : loopSize * 179 / 360 - 14}px">${icon(phase,13)}<span class="${loopSize < 180 ? "wiki-sr-only" : ""}">${phaseLabels[phase]}</span></button>`).join("")}`;
    const ring = loop.querySelector("[data-loop-ring]"), orbit = loop.querySelector("[data-loop-orbit]");
    const ringRotation = `rotate(${projectionState.position * 120 - 90}deg)`, orbitRotation = `rotate(${projectionState.position * 120}deg)`;
    if (previousLoopPosition !== null && previousLoopPosition !== projectionState.position) {
      const fromRing = getComputedStyle(ring).transform, fromOrbit = getComputedStyle(orbit).transform;
      phaseAnimations.forEach((animation) => animation.cancel());
      if (!motion.matches) phaseAnimations = [ring.animate([{transform:fromRing},{transform:ringRotation}],{duration:240,easing:"ease-out"}), orbit.animate([{transform:fromOrbit},{transform:orbitRotation}],{duration:240,easing:"ease-out"})];
    }
    ring.style.transform = ringRotation;orbit.style.transform = orbitRotation;ring.setAttribute("stroke",phaseColor);
    orbit.querySelectorAll("circle").forEach((circle) => {circle.setAttribute("stroke",circle.hasAttribute("fill") && circle.getAttribute("fill") !== "none" ? "white" : phaseColor);if(circle.getAttribute("fill") !== "none")circle.setAttribute("fill",phaseColor);});
    previousLoopPosition = projectionState.position;
    loop.querySelector(".wiki-traj-loop-center > span").textContent = projectionState.model || "模型";
    loop.querySelector(".wiki-traj-loop-center > span").title = projectionState.model || "模型";
    const status = loop.querySelector(".wiki-traj-loop-center > small");status.textContent=statusLabels[e?.status] || "未知";status.style.color=e?.status === "error" ? colors.errors : "#8a8a8a";
    phases.forEach((phase,index) => {
      const port = loop.querySelector(`[data-loop-port="${phase}"]`);port.setAttribute("stroke",phase === projectionState.phase ? phaseColor : "#c5c5c5");
      const button = loop.querySelector(`[data-phase="${phase}"]`), latest = projectionState.latest[phase];
      button.disabled = !latest;if(latest)button.dataset.event=latest.id;else delete button.dataset.event;
      button.setAttribute("aria-pressed",String(phase === projectionState.phase));button.style.color=phase === projectionState.phase ? phaseColor : "#8a8a8a";
      button.style.top=`${index === 0 ? loopSize * 38 / 360 - 30 : loopSize * 179 / 360 - 14}px`;button.querySelector("span").classList.toggle("wiki-sr-only",loopSize < 180);
    });
    if (focused) [...svg.querySelectorAll("[data-resource]")].find((el) => el.dataset.resource === focused)?.focus({preventScroll:true});
    if (loopFocus) loop.querySelector(`[data-phase="${loopFocus}"]`)?.focus({preventScroll:true});
    if (windowed) renderInventory();
  }
  function renderInventory() {
    const results = resourceNodes.filter((r) => r.label.toLowerCase().includes(inventoryQuery.toLowerCase()));
    inventoryPage = Math.min(inventoryPage, Math.max(0, Math.ceil(results.length / 50) - 1));
    $("[data-resource-inventory]").innerHTML = `<p>${results.length} 个资源 · ${inventoryPage + 1} / ${Math.max(1, Math.ceil(results.length / 50))}</p>${results.slice(inventoryPage * 50, (inventoryPage + 1) * 50).map((r) => `<button type="button" data-resource="${esc(r.id)}" title="${esc(r.label)}">${esc(r.label)}</button>`).join("")}<div><button type="button" data-inventory-page="-1" ${inventoryPage === 0 ? "disabled" : ""}>上一页</button><button type="button" data-inventory-page="1" ${(inventoryPage + 1) * 50 >= results.length ? "disabled" : ""}>下一页</button></div>`;
  }

  function renderMetrics() {
    const runtime = events.filter((e) => e.kind !== "note");
    const tokens = runtime.filter((e) => Number.isFinite(e.tokenUsage?.total));
    const responseIds = new Set(runtime.filter((e) => ["response","llm"].includes(e.kind)).map((e) => /^message:(.*?):part:\d+$/.exec(e.id)?.[1] || e.messageId || e.id));
    const metric = (name, fallback) => data.metrics && Object.hasOwn(data.metrics,name) ? (Number.isFinite(data.metrics[name]) ? data.metrics[name] : null) : fallback;
    const runtimeDuration = metric("durationMs",null);
    const rows = [
      ["执行轮次", metric("turns",responseIds.size || null)],
      ["工具调用", metric("toolCalls",runtime.length ? runtime.filter((e) => toolKinds.has(e.kind) && e.stage !== "result").length : null)],
      ["文件", metric("files",new Set(events.flatMap((e) => e.paths)).size || null)],
      ["错误", metric("errors",runtime.length ? runtime.filter((e) => e.status === "error" || e.kind === "error").length : null)],
      ["词元", metric("totalTokens",tokens.length ? tokens.reduce((sum, e) => sum + e.tokenUsage.total, 0) : null)],
      ["累计执行时长", duration(runtimeDuration)],
      ["会话跨度", timeAvailable ? duration(span) : "—"]
    ];
    $("[data-traj-metrics]").innerHTML = rows.map(([label,value]) => `<div class="wiki-traj-metric"><dt>${label}</dt><dd data-analysis-metric="${label}" class="${label === "错误" && value > 0 ? "is-danger" : ""}">${typeof value === "string" ? value : number(value)}</dd></div>`).join("");
  }
  const filterKinds = [...new Set(["prompt", "error", "edit", "tool", "llm", "delay", "artifact", "read", "mcp", "model_switch", "compaction", ...events.map((e) => e.kind)])];
  const primary = ["all", ...["prompt", "error", "edit", "tool", "llm"].filter((kind) => events.some((e) => matches(e, kind)))];
  function filterButton(kind) {
    const count = kind === "all" ? events.length : events.filter((e) => matches(e, kind)).length;
    const pressed = kind === "all" ? filters.length === 0 : filters.includes(kind);
    return `<button type="button" class="wiki-traj-filter" data-filter="${esc(kind)}" aria-label="${esc(labels[kind] || kind)}" aria-pressed="${pressed}" ${!pressed && !count ? "disabled" : ""}>${kind === "all" ? "" : `<span class="wiki-traj-filter-dot" style="background:${eventColor({kind,status:kind === "error" ? "error" : "unknown"})}"></span>`}${esc(labels[kind] || kind)}${kind === "all" ? "" : `<span class="wiki-traj-filter-count">${count}</span>`}</button>`;
  }
  function renderFilters() {
    const focused = document.activeElement?.dataset.filter;
    const moreFocus = document.activeElement?.hasAttribute("data-more-filters");
    $("[data-traj-filters]").innerHTML = `<div class="wiki-traj-primary-filters">${primary.map(filterButton).join("")}<div class="wiki-traj-more"><button type="button" class="wiki-traj-filter" data-more-filters aria-expanded="${moreOpen}" aria-haspopup="dialog">更多筛选</button><div class="wiki-traj-filter-popover" role="dialog" aria-label="更多筛选" ${moreOpen ? "" : "hidden"}>${filterKinds.filter((kind) => !primary.includes(kind)).map(filterButton).join("")}</div></div></div>`;
    if (focused) $("[data-traj-filters]").querySelector(`[data-filter="${focused}"]`)?.focus({preventScroll:true});
    else if (moreFocus) $("[data-more-filters]")?.focus({preventScroll:true});
  }
  function renderInspector() {
    const e = byId.get(selected);
    if (!e) { inspector.innerHTML = '<div class="wiki-traj-empty">没有结果</div>'; return; }
    const observed = events.filter((event) => event.seq <= e.seq);
    const elapsed = timeAvailable ? ` · ${timeLabel(e.t - firstTime)} / ${timeLabel(span)}` : "";
    const fields = [["状态", statusLabels[e.status] || "未知"], ["智能体",e.role || "—"], ["任务",taskFor(e)?.title || data.task.title], ["上下文",number(e.tokenUsage?.context)], ["耗时",duration(e.durationMs)]];
    const detail = typeof e.detail === "string" ? e.detail : e.detail == null ? e.preview || "未提供该步骤的公开详情" : JSON.stringify(e.detail,null,2);
    const sourceLink = e.source_href ? `<a href="${esc(e.source_href)}">原始记录${Number.isInteger(e.source?.line) ? ` · ${e.source.line} 行` : ""}</a>` : "";
    const meta = [["工具",e.tool_name],["阶段",({call:"请求",result:"返回",started:"开始",completed:"结束"})[e.stage] || e.stage],["调用 ID",e.call_id],["记录时间",e.at]].filter(([,value]) => value);
    const provenance = meta.length || e.t == null ? `<details class="wiki-traj-provenance"><summary>记录信息</summary><p>${meta.map(([label,value])=>`${esc(label)}：${esc(value)}`).join("<br>")}${e.t==null?`<br>${esc(e.time_source || "时间缺失")}`:""}</p></details>` : "";
    inspector.innerHTML = `<div class="wiki-traj-inspector-content"><header class="wiki-traj-inspector-header"><p class="wiki-traj-mono">第 ${e.seq + 1} / ${events.length} 步${elapsed}</p><h3><span class="wiki-traj-status-dot" style="background:${e.status === "success" ? colors.models : e.status === "error" ? colors.errors : e.status === "running" ? colors.files : "#c5c5c5"}"></span>${esc(e.title || labels[e.kind] || e.kind)}</h3>${e.model ? `<p class="wiki-traj-model">${esc(e.model)}</p>` : ""}${e.command ? `<p class="wiki-traj-command" title="${esc(e.command)}">${esc(e.command)}</p>` : ""}</header><section class="wiki-traj-evidence"><button type="button" class="wiki-traj-filter" data-evidence-toggle aria-expanded="true" aria-controls="traj-evidence">步骤详情</button><div id="traj-evidence" class="wiki-traj-evidence-panel" role="region" aria-label="步骤详情"><div class="wiki-traj-evidence-actions"><button type="button" class="wiki-icon-btn" data-evidence-copy aria-label="复制证据">${icon("copy",13)}</button>${sourceLink}${e.href ? `<a href="${esc(e.href)}">关联产物</a>` : ""}</div><pre>${esc(detail)}</pre></div></section><dl class="wiki-traj-inspector-grid">${fields.map(([label,value]) => `<dt>${esc(label)}</dt><dd>${esc(value)}</dd>`).join("")}</dl>${provenance}${e.paths.length ? `<section class="wiki-traj-files"><h4>文件</h4><ul>${e.paths.map((path) => { const href=e.files?.find((file)=>file.path===path)?.href || (e.paths.length===1?e.href:null); return `<li><span>${esc(path)}</span>${href ? `<a class="wiki-icon-btn" href="${esc(href)}" aria-label="打开文件" title="打开文件">${icon("file",13)}</a>` : ""}</li>`; }).join("")}</ul></section>` : ""}</div><dl class="wiki-traj-inspector-counts">${["read","edit","error","artifact"].map((kind) => `<div><dd>${observed.filter((event) => matches(event, kind)).length}</dd><dt>${({read:"文件读取",error:"执行错误"})[kind] || labels[kind]}</dt></div>`).join("")}</dl>`;
  }
  function renderPlayback() {
    const list = visible(), index = list.findIndex((e) => e.id === selected), e = byId.get(selected);
    const play = $("[data-traj-play]");
    play.innerHTML = icon(playing ? "pause" : "play") + (playing ? "暂停" : "播放");
    play.setAttribute("aria-label", playing ? "暂停" : "播放");
    play.setAttribute("aria-pressed", String(playing)); play.classList.toggle("is-playing", playing); play.disabled = list.length < 2;
    $("[data-traj-prev]").disabled = index <= 0;
    $("[data-traj-next]").disabled = index < 0 || index >= list.length - 1;
    root.querySelectorAll("[data-axis]").forEach((button) => { button.setAttribute("aria-checked", String(button.dataset.axis === axis)); button.disabled = button.dataset.axis === "time" && !timeAvailable; button.title = button.disabled ? "需要全部步骤具有已记录的执行时间" : ""; });
    root.querySelectorAll("[data-speed]").forEach((button) => { button.setAttribute("aria-checked", String(Number(button.dataset.speed) === speed)); button.textContent = axis === "time" ? `${button.dataset.speed}×` : `${button.dataset.speed} 步/秒`; });
    $("[data-traj-step]").textContent = `第 ${e ? e.seq + 1 : 0} / ${events.length} 步`;
    $("[data-traj-time]").textContent = timeAvailable && e ? `${timeLabel(e.t - firstTime)} / ${timeLabel(span)}` : "—";
    const collapse = $("[data-traj-collapse]");
    collapse.innerHTML = icon(collapsed ? "up" : "down");
    collapse.setAttribute("aria-expanded", String(!collapsed)); collapse.setAttribute("aria-label", collapsed ? "展开时间线" : "折叠时间线");
    const panel = $("[data-traj-timeline-panel]");
    if (!collapseAnimation) panel.hidden = collapsed;
    panel.inert = collapsed;panel.setAttribute("aria-hidden",String(collapsed));
  }

  timeline.innerHTML = `<div class="wiki-traj-timeline-tools"><button type="button" class="wiki-traj-filter" data-focus-task>聚焦当前任务</button><button type="button" class="wiki-traj-filter" data-full-range disabled>完整范围</button></div><div class="wiki-traj-timeline-body"><div class="wiki-traj-lane-labels">${[["tasks","任务"],["events","事件"],["tokens","词元"],["context","上下文"]].map(([kind,label]) => `<span>${icon(kind,12)}${label}${["tokens","context"].includes(kind) ? '<small>—</small>' : ""}</span>`).join("")}</div><div class="wiki-traj-timeline-chart"><div class="wiki-traj-timeline-track" role="slider" tabindex="0" aria-label="任务轨迹时间线" aria-valuemin="1" aria-valuemax="${Math.max(1,events.length)}" aria-valuenow="1" data-timeline-track><svg class="wiki-traj-timeline-svg" viewBox="0 0 1000 128" preserveAspectRatio="none" aria-hidden="true"></svg><div class="wiki-traj-playhead" data-traj-playhead><span></span></div></div><div class="wiki-traj-ruler" data-timeline-ruler aria-hidden="true"></div><div class="wiki-traj-overview" data-overview><div data-overview-bars aria-hidden="true"></div><input type="range" min="0" max="1" step="0.001" value="0" data-range-start aria-label="可见范围起点"/><input type="range" min="0" max="1" step="0.001" value="1" data-range-end aria-label="可见范围终点"/></div></div></div><div class="wiki-traj-cluster" role="dialog" aria-label="选择事件" data-cluster hidden></div><div class="wiki-traj-tooltip" role="tooltip" data-timeline-tooltip hidden></div>`;
  const track = $("[data-timeline-track]");
  const playhead = $("[data-traj-playhead]");
  const taskSegments = data.tasks?.length ? data.tasks : [{ id:data.task.id, title:data.task.title, startEventId:events[0]?.id, endEventId:events.at(-1)?.id }];
  function taskFor(e) {
    return taskSegments.find((task) => task.id === e.taskId) || taskSegments.find((task) => {
      const start = byId.get(task.startEventId), end = byId.get(task.endEventId);
      return start && end && e.seq >= start.seq && e.seq <= end.seq;
    });
  }
  function updatePlayhead(value) {
    playhead.style.left = `${(value - range[0]) / (range[1] - range[0]) * 100}%`;
    playhead.hidden = !selected;
  }
  function timelineTicks(start,end,width) {
    const rough=Math.max(1,(end-start)/Math.max(1,Math.floor(width/100)));
    const magnitude=10**Math.floor(Math.log10(rough));
    const step=[1,2,5,10].find((factor)=>factor*magnitude>=rough)*magnitude;
    const ticks=[start];
    for(let value=Math.ceil(start/step)*step;value<end;value+=step){
      if(value>start&&(value-start)/(end-start)*width>=50&&(end-value)/(end-start)*width>=50)ticks.push(value);
    }
    if(end>start)ticks.push(end);
    return ticks;
  }
  function renderTimeline() {
    const list = visible(), matched = new Set(list.map((e) => e.id)), current = byId.get(selected);
    const end = axis === "time" && timeAvailable ? span : Math.max(0,events.length - 1);
    const width = Math.max(1,track.getBoundingClientRect().width);
    $(".wiki-traj-timeline-svg").setAttribute("viewBox",`0 0 ${width} 128`);
    const xAt = (e) => (progress(e) - range[0]) / (range[1] - range[0]) * width;
    const parts = [];
    const tokenPeak = Math.max(0,...events.map((e) => Number.isFinite(e.tokenUsage?.total) ? e.tokenUsage.total : 0));
    const contextPeak = Math.max(0,...events.map((e) => Number.isFinite(e.tokenUsage?.context) ? e.tokenUsage.context : 0));
    const tokenMax=Math.max(1,tokenPeak),contextMax=Math.max(1,contextPeak),barWidth=Math.min(6,Math.max(1,width/Math.max(1,events.length)-1));
    const ticks=timelineTicks(range[0]*end,range[1]*end,track.clientWidth);
    for (const tick of ticks) { const x=end?(tick/end-range[0])/(range[1]-range[0])*width:0; parts.push(`<line x1="${x}" y1="0" x2="${x}" y2="128" stroke="#efefef"/>`); }
    for (const [index,task] of taskSegments.entries()) {
      const start = byId.get(task.startEventId), endEvent = byId.get(task.endEventId);
      if (!start || !endEvent) continue;
      const x = Math.min(xAt(start),xAt(endEvent)), taskWidth = Math.max(3, Math.abs(xAt(endEvent)-xAt(start))-1);
      parts.push(`<svg x="${x}" y="5.6" width="${taskWidth}" height="18.4" overflow="hidden"><rect width="100%" height="100%" fill="#f5f5f5"/><text x="8" y="16" transform="scale(1 .8)" fill="#171717" font-size="11">${index+1} · ${esc(task.title || task.id)}</text></svg>`);
    }
    parts.push(`<path d="M0 46.4H${width}M0 89.6H${width}" fill="none" stroke="#efefef"/>`);
    let previous = null;
    for (const e of events) {
      const x=xAt(e), on=matched.has(e.id), opacity = !on ? 0.16 : current && e.seq > current.seq ? 0.6 : 1;
      if (axis === "time" && Number.isFinite(e.durationMs)) parts.push(`<rect x="${x}" y="40" width="${Math.max(2,e.durationMs/Math.max(1,span)/(range[1]-range[0])*width)}" height="13" fill="${eventColor(e)}" opacity="${on ? 0.2 : 0.08}"/>`);
      parts.push(`<line x1="${x}" y1="36" x2="${x}" y2="57.6" stroke="${eventColor(e)}" opacity="${opacity}" stroke-width="${e.id===selected ? 3 : 2}"/>`);
      if (Number.isFinite(e.tokenUsage?.total)) parts.push(`<rect x="${x-barWidth/2}" y="${89.6-e.tokenUsage.total/tokenMax*24}" width="${barWidth}" height="${e.tokenUsage.total/tokenMax*24}" fill="${eventColor(e)}" opacity="${opacity}"/>`);
      if (Number.isFinite(e.tokenUsage?.context)) {
        const y=122.4-e.tokenUsage.context/contextMax*20.8;
        if(previous) parts.push(`<path d="M${previous.x} ${previous.y}H${x}V${y}" fill="none" stroke="#4c6fff" stroke-width="1.5" opacity="${opacity}"/>`);
        parts.push(`<rect x="${x-1.5}" y="${y-1.5}" width="3" height="3" fill="#4c6fff" opacity="${opacity}"/>`); previous={x,y};
      } else previous=null;
      if(e.kind==="compaction") parts.push(`<line x1="${x}" y1="97.6" x2="${x}" y2="125.6" stroke="#b42318"/><text x="${x+(x>width-100?-4:4)}" y="126" transform="scale(1 .8)" text-anchor="${x>width-100?"end":"start"}" font-size="10" fill="#b42318">上下文压缩</text>`);
    }
    if(!events.some((e)=>Number.isFinite(e.tokenUsage?.total))) parts.push('<text x="8" y="83" fill="#8a8a8a" font-size="10">—</text>');
    if(!events.some((e)=>Number.isFinite(e.tokenUsage?.context))) parts.push('<text x="8" y="116" fill="#8a8a8a" font-size="10">—</text>');
    $(".wiki-traj-timeline-svg").innerHTML=parts.join("");
    $("[data-timeline-ruler]").innerHTML=ticks.map((value,i)=>`<span style="left:${end?(value/end-range[0])/(range[1]-range[0])*100:0}%;transform:${i===0?"none":i===ticks.length-1?"translateX(-100%)":"translateX(-50%)"}">${axis==="time"?timeLabel(value):Math.round(value)+1}</span>`).join("");
    const bins=Array.from({length:Math.min(100,Math.max(1,events.length))},()=>0);
    for(const e of list) bins[Math.min(bins.length-1,Math.floor(progress(e)*bins.length))]++;
    const peak=Math.max(1,...bins);
    $("[data-overview-bars]").innerHTML=bins.map((bin)=>`<span style="height:${Math.max(6,bin/peak*100)}%"></span>`).join("");
    const smalls=$(".wiki-traj-lane-labels").querySelectorAll("small");
    smalls[0].textContent=events.some((e)=>Number.isFinite(e.tokenUsage?.total))?number(tokenPeak):"—";
    smalls[1].textContent=events.some((e)=>Number.isFinite(e.tokenUsage?.context))?number(contextPeak):"—";
    track.setAttribute("aria-valuenow", String(current ? current.seq+1 : 1));track.setAttribute("aria-valuetext",`第 ${current?current.seq+1:0} / ${events.length} 步`);track.setAttribute("aria-disabled",String(!list.length));track.tabIndex=list.length?0:-1;
    $("[data-full-range]").disabled=range[0]===0&&range[1]===1;
    $("[data-focus-task]").disabled=!current;
    $("[data-range-start]").value=range[0];$("[data-range-end]").value=range[1];
    root.dataset.analysisAxis=axis;
    updatePlayhead(playing?clockProgress:selectedProgress());
  }
  function renderCluster() {
    const host=$("[data-cluster]");host.hidden=!cluster;
    if(!cluster) return;
    const items=cluster.slice(clusterPage*50,(clusterPage+1)*50);
    host.innerHTML=`<p>${cluster.length} 条相邻记录</p>${items.map((e)=>`<button type="button" data-event="${esc(e.id)}"><span style="background:${eventColor(e)}"></span><small>${e.seq+1}</small><strong>${esc(e.title)}</strong></button>`).join("")}${cluster.length>50?`<div><button type="button" data-cluster-page="-1" ${clusterPage===0?"disabled":""}>上一页</button><button type="button" data-cluster-page="1" ${(clusterPage+1)*50>=cluster.length?"disabled":""}>下一页</button></div>`:""}`;
  }
  function render() { renderMap();renderInspector();renderPlayback();renderTimeline(); }
  function stop() { playing=false;if(raf)cancelAnimationFrame(raf);raf=null;renderPlayback(); }
  function select(id, keepPlaying=false) {
    if(!byId.has(id)) return;
    if(!keepPlaying) stop();
    selected=id;
    const e=byId.get(id);
    if(!visible().some((item)=>item.id===id)) { filters=[];renderFilters(); }
    if(!playing) clockProgress=progress(e);
    render();
  }
  function offset(delta) {
    stop();const list=visible();if(!list.length)return;
    const index=list.findIndex((e)=>e.id===selected);
    select(list[Math.max(0,Math.min(list.length-1,index+delta))].id);
  }
  function play() {
    const list=visible();if(list.length<2)return;
    if(!selected||selected===list.at(-1).id){selected=list[0].id;clockProgress=progress(list[0]);}
    collapsed=false;playing=true;clockStart=performance.now();const start=clockProgress;renderPlayback();
    const tick=(now)=>{
      const total=axis==="time"?Math.max(1,span):Math.max(1,events.length-1)*1000;
      clockProgress=Math.min(1,start+(now-clockStart)*speed/total);
      const eligible=list.filter((e)=>progress(e)<=clockProgress+0.0000001);
      const current=eligible.at(-1)||list[0];
      if(current.id!==selected){selected=current.id;render();}
      updatePlayhead(clockProgress);
      if(axis==="time")$("[data-traj-time]").textContent=`${timeLabel(clockProgress*span)} / ${timeLabel(span)}`;
      if(clockProgress>=progress(list.at(-1))){selected=list.at(-1).id;stop();render();return;}
      raf=requestAnimationFrame(tick);
    };raf=requestAnimationFrame(tick);
  }
  function toggleCollapsed() {
    stop();
    const panel=$("[data-traj-timeline-panel]"),from=panel.getBoundingClientRect().height;
    if(collapseAnimation){collapseAnimation.cancel();collapseAnimation=null;}
    collapsed=!collapsed;panel.hidden=false;panel.inert=collapsed;
    const to=collapsed?0:panel.scrollHeight;
    if(motion.matches){panel.hidden=collapsed;renderPlayback();return;}
    panel.style.overflow="hidden";
    const animation=panel.animate([{height:`${from}px`,opacity:collapsed?1:0},{height:`${to}px`,opacity:collapsed?0:1}],{duration:400,easing:"cubic-bezier(.2,.8,.2,1)"});
    collapseAnimation=animation;renderPlayback();
    animation.onfinish=()=>{if(collapseAnimation!==animation)return;collapseAnimation=null;panel.hidden=collapsed;panel.style.overflow="";renderPlayback();};
  }
  function clearSelection(){stop();selected=null;clockProgress=0;render();}
  function chooseResource(id){const node=allNodes.find((r)=>r.id===id);if(node){select(node.eventIds.includes(selected)?selected:node.eventIds[0]);}}
  root.addEventListener("click",async(event)=>{
    const target=event.target;
    const filter=target.closest("[data-filter]");
    if(filter){stop();const kind=filter.dataset.filter;filters=kind==="all"?[]:filters.includes(kind)?filters.filter((value)=>value!==kind):[...filters,kind];const list=visible();if(!list.some((e)=>e.id===selected))selected=list[0]?.id||null;clockProgress=selectedProgress();renderFilters();render();return;}
    if(target.closest("[data-more-filters]")){moreOpen=!moreOpen;renderFilters();if(moreOpen)$(".wiki-traj-filter-popover button:not(:disabled)")?.focus();return;}
    const resource=target.closest("[data-resource]");if(resource){if(!suppressMapClick)chooseResource(resource.dataset.resource);suppressMapClick=false;return;}
    const entry=target.closest("[data-event]");if(entry){cluster=null;renderCluster();select(entry.dataset.event);return;}
    if(target.closest("[data-traj-play]")){playing?stop():play();return;}
    if(target.closest("[data-traj-prev]"))offset(-1);
    if(target.closest("[data-traj-next]"))offset(1);
    const axisButton=target.closest("[data-axis]");if(axisButton&&!axisButton.disabled){stop();axis=axisButton.dataset.axis;clockProgress=selectedProgress();range=[0,1];renderPlayback();renderTimeline();}
    const speedButton=target.closest("[data-speed]");if(speedButton){const wasPlaying=playing;stop();speed=Number(speedButton.dataset.speed);wasPlaying?play():renderPlayback();}
    if(target.closest("[data-traj-collapse]"))toggleCollapsed();
    if(target.closest("[data-evidence-toggle]")){const panel=$("#traj-evidence");panel.hidden=!panel.hidden;$("[data-evidence-toggle]").setAttribute("aria-expanded",String(!panel.hidden));}
    if(target.closest("[data-evidence-copy]")){const text=$("#traj-evidence pre").textContent;try{await navigator.clipboard.writeText(text);$("[data-evidence-copy]").setAttribute("aria-label","已复制");}catch{const area=document.createElement("textarea");area.value=text;document.body.append(area);area.select();document.execCommand("copy");area.remove();$("[data-evidence-copy]")?.focus();}}
    if(target.closest("[data-full-range]")){range=[0,1];renderTimeline();}
    if(target.closest("[data-focus-task]")){
      const e=byId.get(selected),task=e&&taskFor(e),start=task&&byId.get(task.startEventId),end=task&&byId.get(task.endEventId);
      if(start&&end){const min=Math.min(progress(start),progress(end)),max=Math.max(progress(start),progress(end)),padding=Math.max(.001,(max-min)*.05);range=[Math.max(0,min-padding),Math.min(1,max+padding)];renderTimeline();}
    }
    const page=target.closest("[data-cluster-page]");if(page){clusterPage+=Number(page.dataset.clusterPage);renderCluster();$("[data-cluster] button:not(:disabled)")?.focus();}
    const inventoryButton=target.closest("[data-inventory-page]");if(inventoryButton){inventoryPage+=Number(inventoryButton.dataset.inventoryPage);renderInventory();}
  });
  root.addEventListener("keydown",(event)=>{
    const button=event.target.closest("[data-axis],[data-speed]");
    if(!button||!["ArrowLeft","ArrowRight","ArrowUp","ArrowDown","Home","End"].includes(event.key))return;
    event.preventDefault();event.stopPropagation();
    const options=[...button.parentElement.querySelectorAll("button:not(:disabled)")];
    const delta=["ArrowLeft","ArrowUp"].includes(event.key)?-1:1;
    const index=event.key==="Home"?0:event.key==="End"?options.length-1:(options.indexOf(button)+delta+options.length)%options.length;
    options[index].click();options[index].focus();
  });
  root.addEventListener("input",(event)=>{
    if(event.target.matches("[data-range-start],[data-range-end]")){stop();if(event.target.hasAttribute("data-range-start"))range[0]=Math.min(Number(event.target.value),range[1]-0.001);else range[1]=Math.max(Number(event.target.value),range[0]+0.001);renderTimeline();}
    if(event.target.matches("[data-resource-search]")){inventoryQuery=event.target.value;inventoryPage=0;renderInventory();}
  });
  function candidates(clientX) {
    const rect=track.getBoundingClientRect(), value=range[0]+Math.max(0,Math.min(1,(clientX-rect.left)/rect.width))*(range[1]-range[0]);
    const list=visible(), distance=(e)=>Math.abs(progress(e)-value);
    const near=list.filter((e)=>distance(e)/(range[1]-range[0])*rect.width<=6);
    return { near, nearest:list.reduce((best,e)=>!best||distance(e)<distance(best)?e:best,null) };
  }
  track.addEventListener("pointerdown",(event)=>{if(event.button!==0)return;stop();timelineGesture={x:event.clientX,moved:false};track.setPointerCapture(event.pointerId);});
  track.addEventListener("pointermove",(event)=>{
    if(timelineGesture){if(Math.abs(event.clientX-timelineGesture.x)>3)timelineGesture.moved=true;if(timelineGesture.moved){const e=candidates(event.clientX).nearest;if(e)select(e.id);}return;}
    const e=candidates(event.clientX).near[0],tooltip=$("[data-timeline-tooltip]");tooltip.hidden=!e;if(e){tooltip.innerHTML=`<strong>${esc(e.title)}</strong><span>${esc(e.role||"—")} · ${statusLabels[e.status]||"未知"}</span><span>第 ${e.seq+1} / ${events.length} 步</span><span>Tokens: ${number(e.tokenUsage?.total)} · 上下文: ${number(e.tokenUsage?.context)}</span>`;const rect=timeline.getBoundingClientRect();tooltip.style.left=`${Math.min(Math.max(12,event.clientX-rect.left-120),rect.width-260)}px`;}
  });
  track.addEventListener("pointerup",(event)=>{if(!timelineGesture)return;const result=candidates(event.clientX),moved=timelineGesture.moved;timelineGesture=null;track.releasePointerCapture(event.pointerId);if(!moved&&result.near.length>1){cluster=result.near;clusterPage=0;renderCluster();$("[data-cluster] button")?.focus();}else if(result.nearest)select(result.nearest.id);});
  track.addEventListener("pointercancel",()=>{timelineGesture=null;});track.addEventListener("pointerleave",()=>{$("[data-timeline-tooltip]").hidden=true;});
  function stepKey(event){const key=event.key;if(!["ArrowLeft","ArrowRight","Home","End"].includes(key))return false;event.preventDefault();event.stopPropagation();const list=visible();if(!list.length)return true;if(key==="Home"||key==="End")select((key==="Home"?list[0]:list.at(-1)).id);else offset((key==="ArrowLeft"?-1:1)*(event.shiftKey?10:1));return true;}
  track.addEventListener("keydown",(event)=>{if(event.key==="Escape"){$("[data-timeline-tooltip]").hidden=true;return;}stepKey(event);});
  const zoom=(factor,clientX,clientY)=>{const rect=svg.getBoundingClientRect(),px=clientX-rect.left-mapSize.width/2,py=clientY-rect.top-mapSize.height/2;const next=Math.min(2,Math.max(0.1,camera.scale*factor)),ratio=next/camera.scale;camera={scale:next,x:px-(px-camera.x)*ratio,y:py-(py-camera.y)*ratio};cameraOwner="user";renderMap();};
  svg.addEventListener("wheel",(event)=>{event.preventDefault();zoom(event.deltaY<0?1.12:1/1.12,event.clientX,event.clientY);},{passive:false});
  svg.addEventListener("pointerdown",(event)=>{if(event.button!==0)return;stop();const id=event.target.closest("[data-resource]")?.dataset.resource;mapGesture={id,point:id?layout().get(id):null,x:event.clientX,y:event.clientY,camera:{...camera},moved:false};suppressMapClick=false;svg.setPointerCapture(event.pointerId);});
  svg.addEventListener("pointermove",(event)=>{if(!mapGesture)return;const dx=event.clientX-mapGesture.x,dy=event.clientY-mapGesture.y;if(Math.hypot(dx,dy)>3)mapGesture.moved=true;if(!mapGesture.moved)return;cameraOwner="user";if(mapGesture.id)dragged.set(mapGesture.id,{x:mapGesture.point.x+dx/camera.scale,y:mapGesture.point.y+dy/camera.scale});else camera={...mapGesture.camera,x:mapGesture.camera.x+dx,y:mapGesture.camera.y+dy};renderMap();});
  svg.addEventListener("pointerup",(event)=>{if(!mapGesture)return;const gesture=mapGesture;mapGesture=null;suppressMapClick=gesture.moved;svg.releasePointerCapture(event.pointerId);if(!gesture.moved){if(gesture.id)chooseResource(gesture.id);else clearSelection();}setTimeout(()=>{suppressMapClick=false;},0);});
  svg.addEventListener("pointercancel",()=>{if(mapGesture?.id)dragged.set(mapGesture.id,mapGesture.point);else if(mapGesture)camera=mapGesture.camera;mapGesture=null;renderMap();});
  svg.addEventListener("keydown",(event)=>{
    const node=event.target.closest("[data-resource]");if(node&&["Enter"," "].includes(event.key)){event.preventDefault();chooseResource(node.dataset.resource);return;}
    if(event.key==="Escape"){event.preventDefault();clearSelection();return;}
    if(event.target!==svg)return;
    const moves={ArrowLeft:[20,0],ArrowRight:[-20,0],ArrowUp:[0,20],ArrowDown:[0,-20]};
    if(moves[event.key]){event.preventDefault();camera.x+=moves[event.key][0];camera.y+=moves[event.key][1];cameraOwner="user";renderMap();}
    else if(["+","=","-"].includes(event.key)){event.preventDefault();const rect=svg.getBoundingClientRect();zoom(event.key==="-"?1/1.2:1.2,rect.left+rect.width/2,rect.top+rect.height/2);}
    else if(event.key==="0"){event.preventDefault();camera={x:0,y:0,scale:1};cameraOwner="program";dragged=new Map();renderMap();}
  });
  document.addEventListener("click",(event)=>{if(moreOpen&&!event.target.closest(".wiki-traj-more")){moreOpen=false;renderFilters();}if(cluster&&!event.target.closest("[data-cluster],[data-timeline-track]")){cluster=null;renderCluster();}});
  window.addEventListener("keydown",(event)=>{
    if(event.defaultPrevented||event.metaKey||event.ctrlKey||event.altKey||event.isComposing)return;
    if(event.key==="Escape"){if(moreOpen){moreOpen=false;renderFilters();$("[data-more-filters]").focus();}else if(cluster){cluster=null;renderCluster();track.focus();}else clearSelection();return;}
    if(event.target.closest?.('button,a,input,textarea,select,[contenteditable="true"],[role="slider"],[role="group"]'))return;
    if(event.code==="Space"){event.preventDefault();playing?stop():play();}else stepKey(event);
  });
  motion.addEventListener("change",()=>{
    if(motion.matches){phaseAnimations.forEach((animation)=>animation.cancel());if(collapseAnimation){collapseAnimation.cancel();collapseAnimation=null;$("[data-traj-timeline-panel]").hidden=collapsed;$("[data-traj-timeline-panel]").style.overflow="";}}
    canvas.dataset.cameraMotion=motion.matches?"instant":"redirect";renderMap();renderPlayback();
  });
  window.addEventListener("pagehide",stop);document.addEventListener("visibilitychange",()=>{if(document.hidden)stop();});
  new ResizeObserver(()=>{const bounds=canvas.getBoundingClientRect();mapSize={width:Math.max(1,bounds.width),height:Math.max(1,bounds.height)};renderMap();}).observe(canvas);
  new ResizeObserver(renderTimeline).observe(track);
  renderMetrics();renderFilters();render();
})();
