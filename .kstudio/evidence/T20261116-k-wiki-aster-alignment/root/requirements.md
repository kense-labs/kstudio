# T20261116-k-wiki-aster-alignment acceptance scope

Goal: generated `/k-wiki` knowledge graph and task trajectory analysis pages align with the corresponding Aster Studio UI/UX.

Reference checkout: `/Users/roylin/code/aster/apps/studio`, read-only product source. Reference renderer built from that checkout using `ASTER_TENANT_SLUG=aster STUDIO_RENDERER_DIST=.studio/aster/wiki-reference node node_modules/@rsbuild/core/bin/rsbuild.js build`; success in 9.29s, existing dynamic-import warnings retained in command output. Renderer preview: owned process on port 4318. No native Aster window used.

## Requirements and authoritative checks

| Requirement | Source | Required evidence |
| --- | --- | --- |
| Full viewport white workbench; ordinary docs preserve KRun three-column chrome | `KnowledgeGraphView.tsx`, `WorkspaceAnalysisPage.tsx`, project `/k-wiki` | Generated desktop and narrow screenshots, document check |
| Graph 44px toolbar, 240px floating settings at 12px, list, count, zoom controls | `KnowledgeGraphView.tsx`, `KnowledgeGraphControls.tsx` | Screenshot + measured geometry |
| Graph search, whole/local scope, orphan toggle, editable color groups, display/force settings, reset, animate | `KnowledgeGraphControls.tsx` | Browser assertions using generated graph data |
| Graph pointer pan/zoom/node drag, modifier local center, neighbor highlight, keyboard, focus retention | `KnowledgeGraphView.tsx`, `knowledgeGraph.ts` | Pointer/keyboard/browser assertions |
| Analysis metrics and 70/30 canvas/inspector, centered three-phase loop and radial resource graph | `WorkspaceAnalysisPage.tsx`, `WorkspaceAnalysisMap.tsx`, `WorkspaceAnalysisLoop.tsx` | Reference/candidate screenshots and live selection assertions |
| Analysis inspector status/task/agent/time and real resource/evidence links | `WorkspaceAnalysisInspector.tsx` | Event-to-inspector evidence checks and open targets |
| Step/time axes reflect actual coordinates, playback 1/4/16, scrubbing, keyboard, collapse, four tracks and overview | `WorkspaceAnalysisPlaybackControls.tsx`, `WorkspaceAnalysisTimeline.tsx` | Browser assertions on uneven timestamps, keyboard, playback state |
| Category filters combine with OR as in current Aster source, selection/map/inspector/timeline remain coherent | `workspaceAnalysisPlayback.ts`, `WorkspaceAnalysisPage.tsx` | Mixed-kind fixture assertions |
| At <=640px map/inspector stack with scrolling; focus, reduced motion, empty cases remain usable | Aster source breakpoints and e2e | Desktop/640/390/320 screenshots and assertions |
| Truthful data: missing timing/token/status remains unknown; mtime distinguished from execution clock; evidence paths remain in project | Existing project wiki contract | Generator tests for data and containment boundaries |
| Site works via `file://`, internal links/fragments valid, source/artifact viewer retained | `/k-wiki` skill | Real local file browser smoke + link/fragment validation |
| Factory/local source and asset copies agree; future skill instructions keep Aster UI | `scripts/test_wiki_site.py`, skill mirrors | Focused tests, sync check, current hashes |
| Task evidence retained separately, task recorded before final report | `AGENTS.md`, `Tasks.md` | Task-specific acceptance record and ledger entry |

## Initial state

`python3 scripts/test_wiki_site.py`: 15 tests, success. These mostly prove generation/links and do not prove Aster interaction parity.

`kstudio` not on PATH; `/Applications/KStudio.app/Contents/MacOS/kstudio status --json` succeeded. Attention: GitHub not signed in (unrelated). No machine operations performed.

Host browser verification failed before opening any page: Chromium MachPortRendezvous bootstrap error 141; WebKit process abort; CUA reports no browser host. Owned local Docker container `kstudio-wiki-browser-20261116` created for Linux Chromium; source mounted read-only at `/work`, evidence-only writable at `/evidence`. These environment failures do not count as page acceptance.
