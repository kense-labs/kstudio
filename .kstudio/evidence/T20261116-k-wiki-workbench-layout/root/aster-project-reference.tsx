// Reference-only composition: unchanged Aster components and retained Aster corpus.
import '@renderer/assets/styles/index.css'
import '@renderer/assets/styles/tailwind.css'
import React, { useReducer, useState } from 'react'
import { createRoot } from 'react-dom/client'
import i18n from 'i18next'
import { initReactI18next } from 'react-i18next'
import { Button, SearchSelect, TooltipProvider } from '@aster-ai-lab/ui'
import zh from '@renderer/i18n/locales/zh-cn.json'
import { KnowledgeGraphView } from '@renderer/pages/knowledge/KnowledgeGraphView'
import { noteGraph } from '@renderer/pages/knowledge/knowledgeGraph'
import { WorkspaceAnalysisMap } from '@renderer/pages/knowledge/WorkspaceAnalysisMap'
import { WorkspaceAnalysisInspector } from '@renderer/pages/knowledge/WorkspaceAnalysisInspector'
import { WorkspaceAnalysisPlaybackControls } from '@renderer/pages/knowledge/WorkspaceAnalysisPlaybackControls'
import { WorkspaceAnalysisTimeline } from '@renderer/pages/knowledge/WorkspaceAnalysisTimeline'
import { buildWorkspaceAnalysisRun } from '@renderer/pages/knowledge/workspaceAnalysisProjection'
import { createDurationFormatter } from '@renderer/utils/time'
import { analysisPlaybackInitial, analysisPlaybackReducer, visibleAnalysisEvents, matchesAnalysisFilter } from '@renderer/pages/knowledge/workspaceAnalysisPlayback'
import { workspaceAnalysisMessages } from '@renderer/pages/knowledge/__tests__/fixtures/workspaceAnalysisRun'
import notes from '../../T20261116-k-wiki-aster-alignment/root/reference-notes.json'

await i18n.use(initReactI18next).init({ lng: 'zh-CN', fallbackLng: 'zh-CN', resources: { 'zh-CN': { translation: zh } }, interpolation: { escapeValue: false } })
const times = [0, 1000, 6800, 7000]
const messages = workspaceAnalysisMessages.map((m, i) => ({ ...m, parts: m.parts.map(p => p.type === 'data-compaction-anchor' ? { ...p, data: { ...p.data, startedAt: new Date(3600).toISOString(), completedAt: new Date(3800).toISOString() } } : p), metadata: { ...m.metadata, createdAt: new Date(times[i]).toISOString(), updatedAt: new Date(times[i]).toISOString() } }))
const run = buildWorkspaceAnalysisRun(messages, { sessionId: 'analysis-reference', history: 'complete' })
Object.assign(window, { __ASTER_REFERENCE_RUN__: run, __ASTER_REFERENCE_NOTES__: notes, __ASTER_REFERENCE_GRAPH__: noteGraph(notes, { root: '/wiki', orphans: true }) })
const labels = ['metric.turns', 'metric.tools', 'metric.files', 'metric.errors', 'metric.tokens', 'accumulated_duration', 'session_span'].map(key => i18n.t(`workspace_wiki.analysis.${key}`))
const duration = createDurationFormatter('zh-CN')

function Reference() {
  const [state, reduce] = useReducer((s: any, a: any) => analysisPlaybackReducer(s, run, a), { ...analysisPlaybackInitial(run.sessionId), selectedEventId: run.events[0]?.id })
  const [collapsed, collapse] = useState(false)
  const [opened, open] = useState('/wiki/Home.md')
  const [more, setMore] = useState(false)
  const [task, setTask] = useState('analysis-reference')
  if (location.search.includes('graph')) return <KnowledgeGraphView notes={notes} root="/wiki" openedPath={opened} label="知识图谱" coverage={null} onOpen={open} />
  const events = visibleAnalysisEvents(run, state)
  const selected = run.events.find(e => e.id === state.selectedEventId)
  const select = (id: string) => reduce({ type: 'select_event', eventId: id })
  const values = [run.metrics.turns, run.metrics.toolCalls, run.metrics.files, run.metrics.errors, run.metrics.totalTokens ?? '—', run.metrics.durationMs === null ? '—' : duration(run.metrics.durationMs), duration(Math.max(...run.events.map(e => e.timestamp!)) - Math.min(...run.events.map(e => e.timestamp!)))].map(v => typeof v === 'number' ? new Intl.NumberFormat('zh-CN').format(v) : v)
  const filters = more ? ['all', 'prompt', 'error', 'delay', 'artifact', 'edit', 'read', 'mcp', 'tool', 'llm', 'model_switch', 'compaction'] : ['all', 'prompt', 'error', 'edit', 'tool', 'llm']
  const filterLabel = (f: string) => i18n.t(({prompt:'workspace_wiki.analysis.kind.prompt',read:'workspace_wiki.analysis.behavior.explore',artifact:'workspace_wiki.analysis.kind.artifact',llm:'common.model',model_switch:'workspace_wiki.analysis.kind.model_switch'} as any)[f] ?? `workspace_wiki.analysis.filter.${f}`)
  return <section style={{width: '100%'}} aria-label="工作区分析" className="flex h-full min-h-0 flex-col bg-background text-foreground [@media(max-width:640px)]:overflow-y-auto">
    <header className="flex shrink-0 items-center border-b border-border px-5 py-2"><SearchSelect aria-label={i18n.t("workspace_wiki.analysis.select_task")} placeholder={i18n.t("workspace_wiki.analysis.select_task")} searchPlaceholder={i18n.t("common.search")} emptyText={i18n.t("common.no_results")} className="w-[200px] max-w-full" value={task} options={[{value:"analysis-reference",label:"检查订单 API 并验证修改"},{value:"analysis-other",label:"整理项目架构与引用"}]} onChange={setTask} allowClear={false} size="sm" /></header>
    <div className="flex shrink-0 flex-wrap items-center justify-between gap-3 border-b border-border px-5 py-2"><dl className="m-0 flex min-w-0 flex-wrap items-center gap-x-5 gap-y-1">{labels.map((label, i) => <div key={label} className="flex shrink-0 items-baseline gap-2"><dt className="truncate text-[11px] text-muted-foreground">{label}</dt><dd className={`m-0 truncate text-sm font-medium tabular-nums ${i===3 && values[i] ? 'text-[#b42318]' : 'text-foreground'}`}>{values[i]}</dd></div>)}</dl></div>
    <div className="grid min-h-0 flex-1 grid-cols-[minmax(0,1fr)_minmax(240px,30%)] [@media(max-width:640px)]:flex-none [@media(max-width:640px)]:grid-cols-1 [@media(max-width:640px)]:grid-rows-[520px_280px]">
      <WorkspaceAnalysisMap run={run} events={events} selectedEventId={state.selectedEventId} onSelectEvent={select} onClearSelection={() => reduce({ type: 'clear_selection' })} />
      <WorkspaceAnalysisInspector run={run} event={selected} messages={messages} spans={[]} />
    </div>
    <WorkspaceAnalysisPlaybackControls state={state} events={events} scopeEvents={run.events} collapsed={collapsed} onToggleCollapsed={() => collapse(!collapsed)} onAction={reduce} />
    {!collapsed && <div className="shrink-0 overflow-hidden">
      <div className="flex shrink-0 items-center gap-2 border-b border-border px-4 py-1"><div role="group" aria-label="筛选" className="flex min-w-0 flex-wrap items-center gap-1">{filters.map(f => <Button key={f} size="sm" variant={f === 'all' ? (!state.filters.length ? 'secondary' : 'ghost') : state.filters.includes(f) ? 'secondary' : 'ghost'} onClick={() => reduce({ type: 'toggle_filter', filter: f })}>{f !== 'all' && <span aria-hidden className="size-1.5 rounded-full" style={{background: f === 'error' ? '#b42318' : f === 'edit' ? '#e07848' : f === 'prompt' || f === 'llm' ? '#3f6b45' : '#8a8a8a'}} />}{filterLabel(f)}{f !== 'all' && <span className="text-[10px] text-muted-foreground">{run.events.filter(e => matchesAnalysisFilter(e, f as any)).length}</span>}</Button>)}<Button size="sm" variant="ghost" onClick={() => setMore(!more)}>更多筛选</Button></div></div>
      <WorkspaceAnalysisTimeline run={run} events={run.events} filteredEvents={events} selectedEventId={state.selectedEventId} onSelectEvent={select} axis={state.axis} />
    </div>}
  </section>
}
createRoot(document.getElementById('root')!).render(<TooltipProvider><Reference /></TooltipProvider>)
document.getElementById('spinner')?.remove()
