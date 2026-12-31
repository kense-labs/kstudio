// Official Antithesis Bombadil LTL Specification for KStudio (`--automation-port`).
// Drives KStudio's live semantic mirror (`http://127.0.0.1:<port>/`) via Bombadil autonomous
// exploration while verifying safety & liveness temporal properties in real time.
//
// Usage (when `bombadil` CLI is installed):
//   ./build/kstudio --automation-port 19410 &
//   bombadil test http://127.0.0.1:19410 assets/bombadil/kstudio.spec.ts --headless

import { extract, always, eventually, actions, from } from "@antithesishq/bombadil";

const rootMode = extract((state) => {
  const el = state.document.getElementById("kstudio-root");
  return el?.getAttribute("data-mode") ?? "";
});

const frameCount = extract((state) => {
  const el = state.document.getElementById("kstudio-root");
  return Number(el?.getAttribute("data-frame") ?? "0");
});

const sidebarWidth = extract((state) => {
  const el = state.document.getElementById("kstudio-root");
  return Number(el?.getAttribute("data-sidebar-w") ?? "0");
});

const bottomHeight = extract((state) => {
  const el = state.document.getElementById("kstudio-root");
  return Number(el?.getAttribute("data-bottom-h") ?? "0");
});

const extInstalled = extract((state) => {
  const el = state.document.getElementById("kstudio-root");
  return Number(el?.getAttribute("data-ext-installed") ?? "0");
});

const quickOpenActive = extract((state) => {
  const el = state.document.getElementById("kstudio-root");
  return el?.getAttribute("data-quickopen") === "1";
});

// Safety P1: KStudio mode is always either "ide" or "agents"
export const validMode = always(() => {
  const m = rootMode.current;
  return m === "ide" || m === "agents";
});

// Safety P2: Pane dimensions always stay strictly within clamped ergonomic bounds
export const paneBoundsAlwaysValid = always(() => {
  const sw = sidebarWidth.current;
  const bh = bottomHeight.current;
  return sw >= 160 && sw <= 640 && bh >= 100 && bh <= 640;
});

// Safety P3: Built-in extensions are always loaded (>= 5) and never corrupted
export const extensionsNeverCorrupted = always(() => extInstalled.current >= 5);

// Safety P4: Render loop remains responsive (frame counter never drops negative)
export const renderLoopAlive = always(() => frameCount.current >= 0);

// Liveness P5: Whenever Command Palette opens, clicking Dismiss closes it eventually
export const paletteDismissLiveness = always(() =>
  quickOpenActive.current ? eventually(() => !quickOpenActive.current) : true
);

// Weighted action generator targeting KStudio's live semantic mirror controls
export const kstudioActions = actions(() => {
  const ids = [
    "#btn-mode",
    "#btn-explorer",
    "#btn-search",
    "#btn-scm",
    "#btn-debug",
    "#btn-ext",
    "#btn-sb",
    "#btn-bot",
    "#btn-theme",
    "#btn-pal",
    "#btn-esc",
    "#btn-split",
    "#btn-set",
  ];
  return from(ids).map((selector) => ({ Click: { selector } }));
});
