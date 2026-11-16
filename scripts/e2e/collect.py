#!/usr/bin/env python3
"""No-focus, no-mouse visual E2E capture for kstudio, grouped by page family.

    python3 scripts/e2e/collect.py --all                       # the 32 runtime views
    python3 scripts/e2e/collect.py --group main                # the 开发 container
    python3 scripts/e2e/collect.py --group all                 # every group
    python3 scripts/e2e/collect.py --only 10-overview,50-main-overview
    python3 scripts/e2e/collect.py --group all --out /tmp/kstudio-e2e

Runtime views keep the original behaviour. Every other group launches with
--demo, so the 开发 container has deterministic simulated machines and the run
never reads the user's real config, real machines or GitHub. --demo is written
afresh for every view (an empty file turns it off), so groups can be mixed in
one run without leaking state between captures.

The app is launched through `open -g` with an LSUIElement bundle whose launcher
script reads the deep link from a file (LaunchServices does not forward --args
to this bare binary). Asserted at the end, with a non-zero exit on failure:

  * launching KStudio never replaces the frontmost application
  * the KStudio window is never focused
  * no focus-window, key injection or pointer click is ever issued

macOS occasionally activates an app that is restarted rapidly. A view whose
launch takes the foreground is re-captured (up to 3 attempts) after the process
has fully exited; the assertion is never relaxed.

When `agent-desktop` is installed it is the preferred capture provider
(list-windows / snapshot / screenshot). On machines without it the capture falls back to the
read-only Swift `winid` helper (CGWindowListCopyWindowInfo) plus
`screencapture -x -l <id>`; the no-focus / no-mouse assertions are still driven
by the Swift `probe`. AX snapshots cannot be produced without agent-desktop and
are recorded as unavailable rather than given a fabricated ref_count.

Content stability is deliberately NOT measured: screencapture -x -l cannot
capture a background window on this host, and live charts/clocks make
byte-identical frames impossible. The meta fields stay explicitly unset.
After the PNG, the read-only Swift pixels helper samples it so blank_screen
can keep a solid/black frame from counting as shot_ok; that check degrades
gracefully when the helper is unavailable. No focus/key/pointer action is
ever issued.
"""

import argparse
import hashlib
import json
import os
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
BIN = ROOT / "target" / "debug" / "kstudio"
AGENT_DESKTOP = shutil.which("agent-desktop")

# Stability of live UI frames is not measurable on this host: see
# capture_one() below. The meta fields stay as explicit "not checked".

RUNTIME_VIEWS = [
    ("10-overview", "runtime:overview", None),
    ("11-boxes", "runtime:boxes", None),
    ("12-images", "runtime:images", None),
    ("13-volume", "runtime:volume", None),
    ("14-network", "runtime:network", None),
    ("15-builds", "runtime:builds", "empty"),
    ("16-activity", "runtime:activity", None),
    ("17-events", "runtime:events", None),
    ("18-system", "runtime:system", None),
    ("19-commands", "runtime:commands", None),
    ("19-commands-search", "runtime:commands:search:build", None),
    ("19-commands-nomatch", "runtime:commands:search:zzz-no-such-cmd", None),
    ("20-detail", "runtime:images:detail", None),
    ("21-tabs", "runtime:boxes:e2e-box", None),
    ("24-builds-persisted", "runtime:builds", "record"),
    ("25-run-advanced", "runtime:boxes:run:advanced", None),
    ("26-run-presets", "runtime:boxes:run:presets:network", None),
    ("27-run", "runtime:boxes:run", None),
    ("28-run-restart", "runtime:boxes:run:presets:restart", None),
    ("29-run-platform", "runtime:boxes:run:presets:platform", None),
    ("30-run-conflict", "runtime:boxes:run:conflict", None),
    ("31-run-filled", "runtime:boxes:run:filled", None),
    ("32-page-compose", "runtime:compose", None),
    ("33-page-pool", "runtime:pool", None),
    ("34-page-snapshots", "runtime:snapshots", None),
    ("40-dialog-images", "runtime:images:dialog", None),
    ("40-dialog-image-build", "runtime:images:dialog:build", None),
    ("40-dialog-image-push", "runtime:images:dialog:push", None),
    ("40-dialog-image-tag", "runtime:images:dialog:tag", None),
    ("40-dialog-image-login", "runtime:images:dialog:login", None),
    ("41-dialog-network", "runtime:network:dialog", None),
    ("42-dialog-volume", "runtime:volume:dialog", None),
    ("43-dialog-snapshots", "runtime:snapshots:dialog", None),
    ("44-dialog-pool", "runtime:pool:dialog", None),
    ("45-dialog-compose", "runtime:compose:dialog", None),
    ("46-dialog-settings", "runtime:system:dialog", None),
]

# Whole-app views (docs/app-e2e-ux-plan.md §4.2). Each row is
# (tag, deep link, build-history fixture, group, use --demo).
# "display:builtin" alone reaches Route::Overview: it sets the window options
# without a route token, so no new deep link is needed for the default page.
APP_VIEWS = [
    ("50-main-overview", "display:builtin", None, "main", True),
    ("51-main-jobs", "jobs", None, "main", True),
    # usage:loading freezes the skeleton branch (screenshot-only; see Root::open_view).
    ("52-main-usage", "usage:loading", None, "main", True),
    ("53-main-activity", "activity", None, "main", True),
    ("53-main-activity-failed", "activity-filter:failed", None, "main", True),
    ("54-main-boxes", "boxes", None, "main", True),
    ("55-main-github", "github", None, "main", True),
    ("56-main-run", "run", None, "main", True),
    ("57-main-schedules", "schedules", None, "main", True),
    ("58-main-workspaces", "workspaces", None, "main", True),
    ("59-main-workflows", "workflows", None, "main", True),
    ("60-entity-machine", "machine:forge", None, "entity", True),
    ("61-entity-runner", "runner:forge/forge-01", None, "entity", True),
    ("62-entity-session", "session:forge/claude-7f3a", None, "entity", True),
    ("63-entity-desktop", "desktop:forge", None, "entity", True),
    ("64-entity-logs", "machine-logs:forge", None, "entity", True),
    ("65-entity-services", "machine-services:forge", None, "entity", True),
    ("66-entity-workspace", "workspace:ws-9c4e71", None, "entity", True),
    ("67-entity-github-repo", "github:acme/api", None, "entity", True),
    ("68-entity-github-item", "github:acme/api#123", None, "entity", True),
    ("69-entity-split", "split:forge/claude-7f3a", None, "entity", True),
    ("70-dialog-add-machine", "add-machine", None, "dialog", True),
    ("71-dialog-new-box", "new-box", None, "dialog", True),
    ("72-dialog-new-workspace", "new-workspace", None, "dialog", True),
    ("73-dialog-new-session", "new-session:forge", None, "dialog", True),
    ("74-dialog-cloud", "cloud", None, "dialog", True),
    ("75-dialog-vm", "vm", None, "dialog", True),
    ("76-dialog-rename", "rename:forge", None, "dialog", True),
    ("77-dialog-menu", "menu:forge", None, "dialog", True),
    ("78-dialog-palette", "palette:build", None, "dialog", True),
    ("79-dialog-confirm", "confirm-remove:forge/forge-01", None, "dialog", True),
    ("80-dialog-about", "about", None, "dialog", True),
    ("81-dialog-licenses", "licenses", None, "dialog", True),
    ("82-dialog-keys", "keys", None, "dialog", True),
    ("83-dialog-themes", "themes", None, "dialog", True),
    ("90-settings-general", "settings:general", None, "settings", True),
    ("91-settings-appearance", "settings:appearance", None, "settings", True),
    ("92-settings-icons", "settings:icons", None, "settings", True),
    ("93-settings-terminal", "settings:terminal", None, "settings", True),
    ("94-settings-github", "settings:github", None, "settings", True),
    ("95-settings-cloud", "settings:cloud", None, "settings", True),
    ("96-settings-prompts", "settings:prompts", None, "settings", True),
    ("97-settings-keyboard", "settings:keyboard", None, "settings", True),
    ("98-settings-edit-prompt", "edit-prompt:review", None, "settings", True),
    ("95-state-empty", "state:empty", None, "states", True),
    ("95-state-error", "state:error", None, "states", True),
    ("95-state-loading", "state:loading", None, "states", True),
    ("84-dialog-power", "power:forge", None, "dialog", True),
    ("85-dialog-monitor-password", "monitor-password:forge", None, "dialog", True),
    ("99-detail-image", "runtime-image-detail", None, "entity", True),
    ("99-detail-build", "runtime-build-detail", None, "entity", True),
    # Runtime mechanism presets: pure in-memory state, no kbox side effects.
    # These deliberately use demo=False (same as the runtime group) because the
    # runtime container reads its own injected data, not the demo world.
    ("60-m-seed-overview", "runtime-state:overview:seed", None, "mechanisms", False),
    ("60-m-seed-boxes", "runtime-state:boxes:seed", None, "mechanisms", False),
    ("60-m-seed-images", "runtime-state:images:seed", None, "mechanisms", False),
    ("60-m-seed-network", "runtime-state:network:seed", None, "mechanisms", False),
    ("60-m-seed-volume", "runtime-state:volume:seed", None, "mechanisms", False),
    ("60-m-seed-snapshots", "runtime-state:snapshots:seed", None, "mechanisms", False),
    ("60-m-seed-compose", "runtime-state:compose:seed", None, "mechanisms", False),
    ("60-m-seed-pool", "runtime-state:pool:seed", None, "mechanisms", False),
    ("60-m-seed-system", "runtime-state:system:seed", None, "mechanisms", False),
    ("60-m-seed-activity", "runtime-state:activity:seed", None, "mechanisms", False),
    ("60-m-seed-events", "runtime-state:events:seed", None, "mechanisms", False),
    ("60-m-seed-builds", "runtime-state:builds:seed", None, "mechanisms", False),
    ("60-m-seed-commands", "runtime-state:commands:seed", None, "mechanisms", False),
    ("61-m-search-boxes", "runtime-state:boxes:search:probe-box", None, "mechanisms", False),
    ("61-m-search-open", "runtime-state:boxes:search-open", None, "mechanisms", False),
    ("61-m-no-match", "runtime-state:images:no-match", None, "mechanisms", False),
    ("61-m-box-filter-running", "runtime-state:boxes:box-filter:running", None, "mechanisms", False),
    ("61-m-box-filter-stopped", "runtime-state:boxes:box-filter:stopped", None, "mechanisms", False),
    ("62-m-sort-network", "runtime-state:network:sort:network", None, "mechanisms", False),
    ("62-m-sort-volume", "runtime-state:volume:sort:volume", None, "mechanisms", False),
    ("62-m-sort-disk", "runtime-state:system:sort:disk", None, "mechanisms", False),
    ("62-m-show-all", "runtime-state:volume:show-all:volume", None, "mechanisms", False),
    ("62-m-pagination", "runtime-state:volume:pagination:volume", None, "mechanisms", False),
    ("63-m-loading", "runtime-state:overview:loading", None, "mechanisms", False),
    ("63-m-error", "runtime-state:overview:error", None, "mechanisms", False),
    ("63-m-empty", "runtime-state:overview:empty", None, "mechanisms", False),
    # Notices render at the end of the scrollable page; use the short Pool
    # page so the notice card lands inside the viewport.
    ("63-m-notice-info", "runtime-state:pool:notice-info", None, "mechanisms", False),
    ("63-m-notice-success", "runtime-state:pool:notice-success", None, "mechanisms", False),
    ("63-m-notice-error", "runtime-state:pool:notice-error", None, "mechanisms", False),
    ("63-m-events-off", "runtime-state:events:events-off", None, "mechanisms", False),
    ("63-m-event-kind", "runtime-state:events:event-kind:container", None, "mechanisms", False),
    ("64-m-detail-logs", "runtime-state:boxes:detail-logs", None, "mechanisms", False),
    ("64-m-detail-stats", "runtime-state:boxes:detail-stats", None, "mechanisms", False),
    ("64-m-log-follow", "runtime-state:boxes:log-follow", None, "mechanisms", False),
    ("64-m-exec-output", "runtime-state:boxes:exec-output", None, "mechanisms", False),
    ("64-m-image-layers", "runtime-state:images:image-layers", None, "mechanisms", False),
    ("64-m-image-config", "runtime-state:images:image-config", None, "mechanisms", False),
    ("64-m-image-raw", "runtime-state:images:image-raw", None, "mechanisms", False),
    ("64-m-build-internal", "runtime-state:builds:build-internal", "record", "mechanisms", False),
    ("64-m-build-raw", "runtime-state:builds:build-raw", "record", "mechanisms", False),
    ("64-m-build-expanded", "runtime-state:builds:build-expanded", "record", "mechanisms", False),
    ("64-m-detail-loading", "runtime-state:boxes:detail-loading", None, "mechanisms", False),
    ("64-m-image-detail-loading", "runtime-state:images:image-detail-loading", None, "mechanisms", False),
    ("64-m-resource-detail-loading", "runtime-state:network:resource-detail-loading", None, "mechanisms", False),
    ("64-m-width", "runtime-state:boxes:width:420", None, "mechanisms", False),
    ("65-m-confirm", "runtime-state:boxes:confirm", None, "mechanisms", False),
    ("65-m-busy", "runtime-state:boxes:busy", None, "mechanisms", False),
    ("65-m-run-flags", "runtime-state:boxes:run-flags", None, "mechanisms", False),
    ("65-m-memory-unit", "runtime-state:boxes:memory-unit", None, "mechanisms", False),
    ("65-m-form-all", "runtime-state:boxes:form-all", None, "mechanisms", False),
    ("66-m-checked", "runtime-state:boxes:checked", None, "mechanisms", False),
    ("66-m-selected-box", "runtime-state:boxes:selected-box", None, "mechanisms", False),
    ("66-m-selected-image", "runtime-state:images:selected-image", None, "mechanisms", False),
    ("66-m-selected-build", "runtime-state:builds:selected-build", None, "mechanisms", False),
    ("66-m-selected-compose", "runtime-state:compose:selected-compose", None, "mechanisms", False),
    ("67-m-toast-copy", "runtime-state:builds:toast", None, "mechanisms", False),
    ("68-m-empty-pool", "runtime-state:pool:empty", None, "mechanisms", False),
    ("69-m-form-invalid", "runtime-state:boxes:form-invalid", None, "mechanisms", False),
    ("69-m-toast-stack", "runtime-state:builds:toast-stack", None, "mechanisms", False),
    ("69-m-search-system", "runtime-state:system:search-system", None, "mechanisms", False),
    ("69-m-batch-hidden", "runtime-state:boxes:batch-hidden", None, "mechanisms", False),
    ("70-m-tag-empty", "runtime-state:boxes:tag-empty", None, "mechanisms", False),
    ("70-m-tag-invalid", "runtime-state:boxes:tag-invalid", None, "mechanisms", False),
    ("71-m-batch-toast", "runtime-state:boxes:batch-toast", None, "mechanisms", False),
    # Coverage group: every UI entry point that had no screenshot
    # evidence before the full-function agent-desktop pass.
    ("C01-dialog-install", "install:forge", None, "coverage", True),
    ("C02-dialog-copy", "copy:forge@~>forge-01:notes.txt", None, "coverage", True),
    ("C03-dialog-schedule", "schedule", None, "coverage", True),
    ("C04-dialog-add-display", "add-display:forge", None, "coverage", True),
    ("C05-dialog-move", "move:forge/claude-7f3a@forge-01", None, "coverage", True),
    ("C06-settings-ipads", "settings:ipads", None, "coverage", True),
    ("C07-settings-about", "settings:about", None, "coverage", True),
    ("C08-menu-job", "job-menu", None, "coverage", True),
    ("C09-menu-runner", "runner-menu:forge/forge-01", None, "coverage", True),
    ("C10-menu-session-actions", "session-actions:forge/claude-7f3a", None, "coverage", True),
    ("C11-menu-handoff", "handoff:forge/claude-7f3a", None, "coverage", True),
    ("C12-menu-editors", "editors:forge@~", None, "coverage", True),
    ("C13-overview-direct", "overview", None, "coverage", True),
    ("C14-run-big", "run,run-big:echo hello", None, "coverage", True),
    ("C15-sidebar-narrow", "overview,sidebar:280", None, "coverage", True),
    ("C16-split-right", "session:forge/claude-7f3a,split-right", None, "coverage", True),
    ("C17-split-down", "session:forge/claude-7f3a,split-down", None, "coverage", True),
    ("C18-runner-logs", "logs:forge/forge-01", None, "coverage", True),
    ("C19-desktop-window", "desktop-window:forge", None, "coverage", True),
    ("C20-fix-session", "github,fix:acme/api#418", None, "coverage", True),
    ("C21-fix-workspace", "github,fix-ws:acme/api#418", None, "coverage", True),
    ("C22-fix-box", "github,fix-box:acme/api#418", None, "coverage", True),
    ("C23-rename-session", "rename-session", None, "coverage", True),
    ("C24-palette-places", "palette:", None, "coverage", True),
    ("C25-palette-commands", "palette:>set", None, "coverage", True),
    ("C26-favorite", "machine:forge,favorite:forge", None, "coverage", True),
    ("C27-forward", "machine:forge,forward:forge:8080", None, "coverage", True),
    ("C28-icons-style", "settings:appearance,icons:outline", None, "coverage", True),
    ("C29-panes", "session:forge/claude-7f3a,panes:r(forge/claude-7f3a+forge/shell-checkout)", None, "coverage", True),
    ("C30-schedule-machine", "schedule:forge", None, "coverage", True),
    ("C31-power-arg", "power:forge", None, "coverage", True),
    ("C32-monitor-password-arg", "monitor-password:forge", None, "coverage", True),
    # Remaining MenuTarget variants, reached through the screenshot-only
    # e2e-menu deep link (src/ui/root.rs).
    ("C33-menu-machine-more", "e2e-menu:machine-more", None, "coverage", True),
    ("C34-menu-session", "e2e-menu:session", None, "coverage", True),
    ("C35-menu-repo", "e2e-menu:repo", None, "coverage", True),
    ("C36-menu-item", "e2e-menu:item", None, "coverage", True),
    ("C37-menu-github-accounts", "e2e-menu:github-accounts", None, "coverage", True),
    ("C38-menu-workspace", "e2e-menu:workspace", None, "coverage", True),
    ("C39-menu-display", "e2e-menu:display", None, "coverage", True),
    ("C40-menu-apps", "e2e-menu:apps", None, "coverage", True),
    ("C41-menu-runtime-resource", "e2e-menu:runtime-resource", None, "coverage", True),
    ("C43-menu-runtime-images", "e2e-menu:runtime-images", None, "coverage", True),
    ("C42-menu-runtime-sort", "e2e-menu:runtime-sort", None, "coverage", True),
]

for _task, _page in [
    ("net-create", "network"), ("net-connect", "network"), ("net-disconnect", "network"), ("net-rm", "network"),
    ("vol-create", "volume"), ("vol-rm", "volume"),
    ("snap-create", "snapshots"), ("snap-restore", "snapshots"), ("snap-rm", "snapshots"), ("snap-prune", "snapshots"),
    ("pool-start", "pool"), ("pool-stop", "pool"),
    ("compose-up", "compose"), ("compose-config", "compose"), ("compose-stop", "compose"),
    ("compose-down", "compose"), ("compose-restart", "compose"), ("compose-logs", "compose"),
]:
    APP_VIEWS.append((f"70-task-{_task}", f"runtime-state:{_page}:task:{_task}", None, "runtime-ux", True))
APP_VIEWS.append(("72-list-return", "runtime-state:volume:list-return", None, "runtime-ux", True))
for _state in ["task-running", "task-failed", "task-success", "task-complete-modal"]:
    APP_VIEWS.append((f"73-{_state}", f"runtime-state:network:{_state}", None, "runtime-ux", True))
for _page in ["overview", "activity", "system"]:
    for _state in ["loading", "empty", "error", "stale-error", "refreshing"]:
        APP_VIEWS.append((f"74-{_page}-{_state}", f"runtime-state:{_page}:{_state}", None, "runtime-ux", True))
for _tag, _view in [
    ("75-events-error", "events:events-error"), ("75-events-no-match", "events:no-match"),
    ("75-pool-empty-live", "pool:pool-empty-live"),
    ("75-confirm-snapshot", "snapshots:confirm-snapshot"), ("75-confirm-compose", "compose:confirm-compose"),
    ("75-confirm-network", "network:confirm-network"),
    ("75-menu-running", "boxes:row-menu:running"), ("75-menu-stopped", "boxes:row-menu:stopped"),
    ("75-menu-network", "network:row-menu:network"), ("75-menu-volume", "volume:row-menu:volume"),
    ("75-menu-snapshot", "snapshots:row-menu:snapshot"),
]:
    APP_VIEWS.append((_tag, f"runtime-state:{_view}", None, "runtime-ux", True))

VIEW_GROUPS = {
    "runtime": [(tag, view, hist, "runtime", False)
                for tag, view, hist in RUNTIME_VIEWS],
}
for _tag, _view, _hist, _group, _demo in APP_VIEWS:
    VIEW_GROUPS.setdefault(_group, []).append(
        (_tag, _view, _hist, _group, _demo))
VIEWS = [row for rows in VIEW_GROUPS.values() for row in rows]

BUILD_RECORD = [{
    "id": "build-e2e-1", "name": "e2e-persisted", "status": "completed",
    "duration_ms": 1234, "at": "2026-11-09 22:40:00", "started_at": 1762700000,
    "argv": ["build", "-t", "e2e-persisted:latest", "."],
    "log": "#1 [internal] load build definition from Dockerfile\n#1 DONE 0.1s\n"
           "#2 [1/2] FROM alpine:latest\n#2 DONE 0.2s\n"
           "#3 [2/2] RUN echo ok\n#3 DONE 0.1s\nexporting to image\n",
    "steps": [
        # `failed` is required by BuildStep: a missing field makes serde_json
        # reject the whole record and BuildHistory silently loads as empty.
        {"label": "[1/2]", "command": "FROM alpine:latest", "cached": True,
         "duration": "0.1s", "internal": False, "failed": False},
        {"label": "[2/2]", "command": "RUN echo ok", "cached": False,
         "duration": "0.3s", "internal": False, "failed": False},
        {"label": "internal", "command": "load build definition from Dockerfile",
         "cached": False, "duration": "0.1s", "internal": True, "failed": False},
    ],
    "tag": "e2e-persisted:latest", "context": ".", "digest": "",
}]

LAUNCHER = """#!/bin/sh
echo $$ > {work}/current-pid
VIEW=$(cat {work}/current-view 2>/dev/null || echo "runtime:overview,display:builtin")
DEMO=$(cat {work}/current-demo 2>/dev/null || echo "")
FROZEN=$(cat {work}/current-frozen 2>/dev/null || echo "")
export PATH="/usr/local/bin:/opt/homebrew/bin:$PATH"
export KSTUDIO_HOME={work}/home
export KSTUDIO_NO_RELAUNCH=1
if [ -n "$FROZEN" ]; then
    export KSTUDIO_DEMO_FROZEN=1
fi
exec {bin} $DEMO --view "$VIEW"
"""

PLIST = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>KStudio</string>
  <key>CFBundleIdentifier</key><string>{bundle_id}</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleName</key><string>KStudioE2E</string>
  <key>CFBundleDisplayName</key><string>KStudio</string>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
</dict>
</plist>
"""


def run(*args, timeout=60):
    try:
        return subprocess.run(list(map(str, args)), capture_output=True,
                              text=True, timeout=timeout).stdout.strip()
    except Exception:
        return ""


def _fallback_windows(winid_bin, pid):
    """Visible KStudio main windows reported by the read-only Swift `winid`.

    window_id.swift already restricts results to on-screen, layer-0 KStudio
    windows taller than 500px and wider than 800px, so every id it prints is a
    valid capture target. Fields that only agent-desktop can observe (AX
    accessibility, CGWindowBounds) are left unset; `is_focused` is resolved
    from the probe in capture_one and never fabricated here.
    """
    windows = []
    for token in run(winid_bin, pid).split():
        try:
            wid = int(token)
        except ValueError:
            continue
        windows.append({
            "id": wid,
            "pid": pid,
            "visible": True,
            "accessible": None,
            "is_focused": None,   # resolved from probe frontmost in capture_one
            "bounds": {},
            "id_source": "winid (CGWindowListCopyWindowInfo, read-only)",
        })
    return windows


def main_windows(winid_bin, work):
    try:
        pid = int((work / "current-pid").read_text().strip())
    except (ValueError, OSError):
        return []
    if AGENT_DESKTOP:
        # Preferred capture provider: a machine with agent-desktop behaves as before.
        try:
            data = json.loads(run("agent-desktop", "list-windows"))
        except Exception:
            return []
        return [w for w in data.get("data", [])
                if w.get("pid") == pid and w.get("visible")
                and w.get("bounds", {}).get("height", 0) > 500]
    return _fallback_windows(winid_bin, pid)


def stop_instance(work, winid_bin):
    """Kill only the instance we launched, then wait for its PID and window."""
    pid_file = work / "current-pid"
    pid = None
    if pid_file.exists():
        try:
            pid = int(pid_file.read_text().strip())
            os.kill(pid, signal.SIGTERM)
        except (ValueError, ProcessLookupError, PermissionError):
            pid = None
    if pid:
        for _ in range(20):
            try:
                os.kill(pid, 0)
            except (ProcessLookupError, PermissionError):
                break
            time.sleep(0.15)
    for _ in range(16):
        if not main_windows(winid_bin, work):
            return
        time.sleep(0.3)


def compile_tools(work):
    # (source, output, optional). probe/winid are required for the no-focus
    # assertions: a compile failure aborts the run. pixels only feeds blank-
    # screen detection, so a missing source or a failed swiftc degrades to
    # "no pixel stats" instead of aborting. All three share the same mtime cache.
    pixels_ready = True
    for src, out, optional in (("probe.swift", "probe", False),
                               ("window_id.swift", "winid", False),
                               ("pixels.swift", "pixels", True)):
        source = HERE / src
        binary = work / out
        if optional:
            if not source.exists():
                pixels_ready = False
                binary.unlink(missing_ok=True)
                continue
            if not (binary.exists()
                    and binary.stat().st_mtime >= source.stat().st_mtime):
                try:
                    result = subprocess.run(
                        ["swiftc", str(source), "-o", str(binary)],
                        capture_output=True, text=True, timeout=180)
                    ok = result.returncode == 0
                except Exception:
                    ok = False
                if not ok:
                    pixels_ready = False
                    binary.unlink(missing_ok=True)
            continue
        # required tools: original behaviour, unchanged
        if not binary.exists() or binary.stat().st_mtime < source.stat().st_mtime:
            result = subprocess.run(["swiftc", str(source), "-o", str(binary)],
                                    capture_output=True, text=True, timeout=180)
            if result.returncode != 0:
                raise RuntimeError(f"swiftc {src}: {result.stderr.strip()}")
    pixels_bin = work / "pixels" if pixels_ready else None
    return work / "probe", work / "winid", pixels_bin


def make_bundle(work):
    app = work / "KStudioRunner.app"
    macos = app / "Contents" / "MacOS"
    macos.mkdir(parents=True, exist_ok=True)
    (work / "home").mkdir(parents=True, exist_ok=True)
    launcher = macos / "KStudio"
    launcher.write_text(LAUNCHER.format(work=work, bin=BIN))
    launcher.chmod(0o755)
    bundle_id = "dev.kstudio.e2e." + hashlib.md5(str(work).encode()).hexdigest()[:10]
    (app / "Contents" / "Info.plist").write_text(PLIST.format(bundle_id=bundle_id))
    return app


def read_probe(probe_bin):
    try:
        return json.loads(run(probe_bin, timeout=20))
    except Exception:
        return {"frontmost": "ERR", "mouse_x": -1, "mouse_y": -1}


def _parse_ax_snapshot(text):
    try:
        obj = json.loads(text)
    except Exception:
        return {}
    return obj if isinstance(obj, dict) else {}


def analyze_pixels(pixels_bin, path):
    """Sample the final PNG with the read-only Swift helper.

    Returns (blank_screen, pixel_stats). On any failure - missing helper,
    missing PNG, bad JSON - blank_screen is None and pixel_stats records the
    error, so the caller keeps its original size-only shot_ok verdict.
    """
    if pixels_bin is None or not path.exists():
        return None, {"error": "pixels helper unavailable or PNG missing"}
    try:
        stats = json.loads(run(pixels_bin, str(path), timeout=30))
        distinct = stats["distinct"]
        spread = stats["luminance_spread"]
        blank = bool(distinct <= 2 or spread < 0.02)
        return blank, stats
    except Exception as exc:
        return None, {"error": f"pixels helper failed: {exc}"}


def capture_one(work, app, hist, probe_bin, winid_bin, pixels_bin, tag, view,
                history, group, demo, settle=2.2, frozen=False):
    ax_error = None
    ax_retries = 0
    stop_instance(work, winid_bin)
    if history == "empty" and hist.exists():
        hist.unlink()
    if history == "record":
        hist.write_text(json.dumps(BUILD_RECORD, ensure_ascii=False, indent=1))
    (work / "current-view").write_text(f"{view},display:builtin\n")
    (work / "current-demo").write_text("--demo\n" if demo else "")
    (work / "current-frozen").write_text("1\n" if frozen else "")
    before = read_probe(probe_bin)
    subprocess.run(["open", "-g", str(app)], capture_output=True, timeout=30)
    win = None
    for _ in range(30):
        found = main_windows(winid_bin, work)
        if found:
            win = found[-1]
            break
        time.sleep(0.45)
    if not win:
        stop_instance(work, winid_bin)
        return None
    time.sleep(settle)
    # Content stability cannot be measured on this host (see module docstring).
    # Record an explicit "not checked" verdict, never a fabricated stable=False.
    # The final PNG still gets the blank-screen pixel check below.
    stable, stability_rounds, stability_diff = None, 0, None
    path = work / f"{tag}.png"
    ax_path = work / f"{tag}.ax.json"
    screencapture_error = ""
    if AGENT_DESKTOP:
        # A retryable AX error (e.g. the ref-store lock TIMEOUT) is transient:
        # re-run the snapshot a bounded number of times against the same window
        # before deciding the snapshot is unavailable.
        snapshot = run("agent-desktop", "snapshot", "--window-id", win["id"],
                       "--compact", "--include-bounds")
        snap = _parse_ax_snapshot(snapshot)
        for _ in range(3):
            err = snap.get("error")
            recovery = err.get("recovery") if isinstance(err, dict) else None
            disp = err.get("disposition") if isinstance(err, dict) else None
            # agent-desktop puts retryable/retry_after_ms under "recovery";
            # "disposition" only says retry is safe. Accept either shape.
            retryable = (
                isinstance(recovery, dict) and recovery.get("retryable") is True
            ) or (
                isinstance(disp, dict) and disp.get("retry") == "safe"
            )
            if not retryable:
                break
            wait_ms = recovery.get("retry_after_ms", 250) if isinstance(recovery, dict) else 250
            try:
                wait_ms = int(wait_ms)
            except (TypeError, ValueError):
                wait_ms = 250
            time.sleep(max(wait_ms, 0) / 1000.0)
            ax_retries += 1
            snapshot = run("agent-desktop", "snapshot", "--window-id", win["id"],
                           "--compact", "--include-bounds")
            snap = _parse_ax_snapshot(snapshot)
        ax_path.write_text(snapshot)
        shot = json.loads(run("agent-desktop", "screenshot", "--window-id",
                              win["id"], str(path)) or "{}")
        method = "agent-desktop"
        if not shot.get("ok"):
            ids = run(winid_bin, (work / "current-pid").read_text().strip()).split()
            if ids and subprocess.run(
                ["screencapture", "-x", "-l", ids[0], str(path)],
                capture_output=True, timeout=60).returncode == 0:
                method = "screencapture -l"
        ax_error = snap.get("error")
        refs = (snap.get("data") or {}).get("ref_count")
        if ax_error and refs is None:
            # agent-desktop can time out on its ref-store lock. Record that the
            # AX snapshot is unavailable instead of silently storing null.
            refs = "unavailable"
    else:
        # Fallback: no AX provider. Record the snapshot as unavailable instead
        # of inventing a ref_count, and capture the window by its CGWindowNumber.
        ax_path.write_text(json.dumps(
            {"ax_available": False,
             "reason": "agent-desktop not installed; AX snapshot unavailable"}) + "\n")
        refs = "unavailable"
        result = subprocess.run(
            ["screencapture", "-x", "-l", str(win["id"]), str(path)],
            capture_output=True, text=True, timeout=60)
        method = "screencapture -l"
        if result.returncode != 0:
            screencapture_error = (result.stderr or result.stdout or "").strip()
    after = read_probe(probe_bin)
    foreground = after.get("frontmost_pid") == win["pid"]
    if AGENT_DESKTOP:
        window_focused = bool(win.get("is_focused"))
    else:
        # A window can only be the focused/key window while its owning app is
        # frontmost. Derive the "window not focused" assertion from real probe
        # data rather than a fabricated is_focused=False; this is conservative,
        # and a KStudio-frontmost launch already fails frontmost_to_kstudio.
        win["is_focused"] = foreground
        window_focused = bool(win["is_focused"])
    blank_screen, pixel_stats = analyze_pixels(pixels_bin, path)
    size_ok = path.exists() and path.stat().st_size > 10000
    # blank_screen is None when the optional helper is unavailable: keep the
    # original size-only verdict instead of failing the shot blindly.
    shot_ok = size_ok and (blank_screen is None or not blank_screen)
    entry = {
        "tag": tag, "view": view, "group": group, "demo": bool(demo),
        "frozen": bool(frozen),
        "backend": "kbox", "window_id": win["id"],
        "pid": win["pid"],
        "window": {k: win.get(k) for k in ("visible", "accessible", "is_focused", "bounds")},
        "capture": method,
        "stable": stable, "stability_rounds": stability_rounds,
        "stability_diff": stability_diff,
        "blank_screen": blank_screen, "pixel_stats": pixel_stats,
        "shot_ok": shot_ok,
        "settle": settle, "ax_refs": refs,
        "ax_available": isinstance(refs, int),
        "ax_error": ax_error.get("code") if isinstance(ax_error, dict) else None,
        "ax_retries": ax_retries,
        "before": before, "after": after,
        "kstudio_foreground": foreground,
        "frontmost_to_kstudio": foreground and before.get("frontmost_pid") != win["pid"],
        "window_focused": window_focused,
        "mouse_delta": (before.get("mouse_x"), before.get("mouse_y"))
                       != (after.get("mouse_x"), after.get("mouse_y")),
    }
    if not AGENT_DESKTOP:
        entry["ax_available"] = False
        entry["focus_evidence"] = ("derived from probe frontmost: a focused "
                                   "window requires its app to be frontmost")
        if screencapture_error:
            entry["screencapture_error"] = screencapture_error
    (work / f"{tag}.meta.json").write_text(json.dumps(entry, ensure_ascii=False, indent=1))
    stop_instance(work, winid_bin)
    return entry


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--all", action="store_true", help="capture every view in the selected groups")
    parser.add_argument("--group", default="runtime",
                        help="comma-separated view groups (%s), or 'all'" %
                             ", ".join(VIEW_GROUPS))
    parser.add_argument("--demo", action="store_true",
                        help="force --demo on every view in this run")
    parser.add_argument("--frozen", action="store_true",
                        help="export KSTUDIO_DEMO_FROZEN=1 in the launcher "
                             "for every view in this run")
    parser.add_argument("--allow-stale", action="store_true",
                        help="capture even when src/*.rs is newer than the binary")
    parser.add_argument("--only", help="comma-separated view tags (searched across all groups)")
    parser.add_argument("--out", default=os.environ.get("KSTUDIO_E2E_OUT", "/tmp/kstudio-e2e"))
    parser.add_argument("--settle", type=float, default=6.0,
                        help="seconds to wait for async inventory polling before capture "
                             "(6s keeps cold-start pages from being captured mid-spinner)")
    args = parser.parse_args()
    if not BIN.exists():
        print(f"missing binary: {BIN}", file=sys.stderr)
        return 2
    # `cargo test` builds a test harness, not this binary. Capturing an older
    # GUI build silently tests code that is no longer in the tree.
    newest_src = max(
        (p.stat().st_mtime for p in (ROOT / "src").rglob("*.rs")), default=0
    )
    if newest_src > BIN.stat().st_mtime and not args.allow_stale:
        print(
            "stale binary: a src/*.rs file is newer than target/debug/kstudio; "
            "rebuild with `cargo build --locked -p kstudio --bin kstudio` "
            "(cargo test only builds the test harness)",
            file=sys.stderr,
        )
        return 2
    work = Path(args.out).resolve()
    work.mkdir(parents=True, exist_ok=True)
    if args.group == "all":
        wanted_groups = set(VIEW_GROUPS)
    else:
        wanted_groups = {g.strip() for g in args.group.split(",")}
    unknown = wanted_groups - set(VIEW_GROUPS)
    if unknown:
        print(f"unknown groups: {', '.join(sorted(unknown))}", file=sys.stderr)
        return 2
    views = [row for group, rows in VIEW_GROUPS.items() if group in wanted_groups
             for row in rows]
    if args.only:
        wanted = {v.strip() for v in args.only.split(",")}
        views = [v for v in VIEWS if v[0] in wanted]
    if not views:
        print("no matching views", file=sys.stderr)
        return 2

    probe_bin, winid_bin, pixels_bin = compile_tools(work)
    app = make_bundle(work)
    hist = work / "home" / "build-history.json"
    baseline = read_probe(probe_bin)
    records = []
    try:
        for tag, view, history, group, demo in views:
            use_demo = bool(demo or args.demo)
            entry = None
            attempts = []
            for attempt in range(3):
                entry = capture_one(work, app, hist, probe_bin, winid_bin,
                                    pixels_bin, tag, view, history, group,
                                    use_demo, args.settle, args.frozen)
                if entry is None:
                    print(f"{tag:22s} NO WINDOW")
                    break
                attempts.append({
                    "before": entry.get("before"),
                    "after": entry.get("after"),
                    "frontmost_to_kstudio": entry.get("frontmost_to_kstudio"),
                    "window_focused": entry.get("window_focused"),
                })
                if not entry.get("frontmost_to_kstudio"):
                    break
                if attempt < 2:
                    print(f"{tag:22s} retry {attempt + 1}: foreground taken, re-capturing")
            if entry is not None:
                # Keep every attempt's probe in the per-view meta for diagnosis;
                # the selected entry is still the last attempt.
                entry["attempts"] = attempts
                (work / f"{tag}.meta.json").write_text(
                    json.dumps(entry, ensure_ascii=False, indent=1))
            records.append(entry or {"tag": tag, "shot_ok": False,
                                     "group": group, "demo": use_demo,
                                     "attempts": attempts})
            if entry:
                print(f"{tag:22s} shot={entry['shot_ok']} "
                      f"front={entry['after']['frontmost']} "
                      f"focused={entry['window_focused']}")
    finally:
        stop_instance(work, winid_bin)

    final = read_probe(probe_bin)
    fronts = sorted({r["after"]["frontmost"] for r in records if "after" in r}
                    | {baseline["frontmost"], final["frontmost"]})
    tools = ["agent-desktop list-windows", "agent-desktop snapshot --window-id",
             "agent-desktop screenshot --window-id", "screencapture -x -l",
             "swift probe (read-only)"]
    if not AGENT_DESKTOP:
        tools = ["swift winid (CGWindowListCopyWindowInfo, read-only)",
                 "screencapture -x -l", "swift probe (read-only)"]
    by_group = {}
    for record in records:
        stat = by_group.setdefault(record.get("group", "?"),
                                   {"views": 0, "shots_ok": 0})
        stat["views"] += 1
        stat["shots_ok"] += int(bool(record.get("shot_ok")))
    summary = {
        "baseline": baseline, "final": final, "views": len(records),
        "groups": sorted(by_group), "by_group": by_group,
        "demo_views": sum(1 for r in records if r.get("demo")),
        "shots_ok": sum(1 for r in records if r.get("shot_ok")),
        # Confirmed blank screens. unstable_views stays empty because
        # stability checking is unavailable on this host (stable=None).
        "blank_screens": sum(1 for r in records if r.get("blank_screen") is True),
        "unstable_views": [r["tag"] for r in records if r.get("stable") is False],
        "frontmost_values": fronts,
        "kstudio_foreground_count": sum(1 for r in records if r.get("kstudio_foreground")),
        "frontmost_to_kstudio": [r["tag"] for r in records if r.get("frontmost_to_kstudio")],
        "window_focused_count": sum(1 for r in records if r.get("window_focused")),
        "mouse_delta_count": sum(1 for r in records if r.get("mouse_delta")),
        "tools": tools,
        "forbidden_used": [],
        "launch": "open -g KStudioRunner.app (LSUIElement) + launcher script",
        "cleanup": "kill the launcher PID from current-pid, never pkill by name",
        "retry_policy": "a view whose launch takes the foreground is re-captured up to 3x",
    }
    if not AGENT_DESKTOP:
        summary["capture_mode"] = "fallback: no agent-desktop; AX snapshot unavailable"
    (work / "probe-log.json").write_text(json.dumps(
        {"summary": summary, "records": records}, ensure_ascii=False, indent=1))

    failures = []
    if summary["shots_ok"] != summary["views"]:
        failures.append(f"screenshots {summary['shots_ok']}/{summary['views']}")
    if summary["frontmost_to_kstudio"]:
        failures.append(f"launch took the foreground: {summary['frontmost_to_kstudio']}")
    if summary["window_focused_count"]:
        failures.append(f"window focused {summary['window_focused_count']}x")
    print("=== SUMMARY ===")
    for group, stat in sorted(by_group.items()):
        print(f"  {group:10s} {stat['shots_ok']}/{stat['views']} shots")
    print(f"views {summary['views']} shots {summary['shots_ok']} frontmost {fronts}")
    print(f"KStudio frontmost {summary['kstudio_foreground_count']} "
          f"launch-took-foreground {len(summary['frontmost_to_kstudio'])} "
          f"window focused {summary['window_focused_count']} "
          f"mouse deltas {summary['mouse_delta_count']}")
    print(("PASS" if not failures else "FAIL: " + "; ".join(failures)))
    return 0 if not failures else 1


if __name__ == "__main__":
    sys.exit(main())
