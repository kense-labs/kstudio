#!/usr/bin/env node
/* PLAYWRIGHT_MODULE may point at an existing Playwright install; no site server is required. */
const assert = require('node:assert/strict')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const { pathToFileURL } = require('node:url')
const { chromium } = require(process.env.PLAYWRIGHT_MODULE || '@playwright/test')

;(async () => {
  const root = path.resolve(__dirname, '..')
  const site = path.join(root, '.kstudio/wiki/site')
  const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'kstudio-wiki-workbenches-'))
  const browser = await chromium.launch({ headless: true, executablePath: process.env.CHROMIUM_PATH || undefined, args: ['--no-sandbox'] })
  const page = await browser.newPage({ viewport: { width: 1600, height: 1000 }, locale: 'zh-CN' })
  const errors = []
  const checks = []
  page.on('pageerror', (error) => errors.push(error.message))
  const check = async (name, run) => { await run(); checks.push(name) }
  try {
    await page.goto(pathToFileURL(path.join(site, 'pages/graph.html')).href)
    await check('graph: settings geometry and accessible article', async () => {
      assert.equal((await page.locator('[data-graph-settings]').boundingBox()).width, 240)
      assert.equal(await page.getByRole('heading', { level: 1 }).count(), 1)
    })
    await check('workbench headers: top-left return, aligned controls, hit targets and native navigation', async () => {
      const task = fs.readdirSync(path.join(site, 'pages')).find((name) => name.startsWith('trajectories--'))
      assert.ok(task)
      const home = pathToFileURL(path.join(site, 'index.html')).href
      const routes = [
        { file: 'graph.html', header: '.wiki-graph-header', height: 44, controls: ['[data-settings-toggle]', '[data-list-toggle]', '[data-graph-count]'] },
        { file: 'trajectories.html', header: '.wiki-traj-task-header', height: 47, controls: ['[data-task-trigger]'] },
        { file: task, header: '.wiki-traj-task-header', height: 47, controls: ['[data-task-trigger]'] }
      ]
      for (const route of routes) {
        const url = pathToFileURL(path.join(site, 'pages', route.file)).href
        await page.goto(url)
        const back = page.getByRole('link', { name: '返回文档', exact: true })
        assert.equal(await back.count(), 1)
        assert.equal(new URL(await back.getAttribute('href'), page.url()).href, home)
        for (const width of [1600, 900, 640, 390, 320]) {
          await page.setViewportSize({ width, height: 800 })
          const header = await page.locator(route.header).boundingBox()
          assert.equal(header.y, 0)
          assert.equal(header.height, route.height)
          const center = header.y + header.height / 2
          let right = 0
          for (const selector of ['.wiki-workbench-back', ...route.controls]) {
            const locator = page.locator(selector), rect = await locator.boundingBox()
            assert.ok(Math.abs(rect.y + rect.height / 2 - center) <= 1, `${route.file} ${width} ${selector} center`)
            assert.ok(rect.x >= right && rect.x + rect.width <= width)
            assert.equal(await locator.evaluate((el) => {
              const box = el.getBoundingClientRect()
              return el.contains(document.elementFromPoint(box.x + box.width / 2, box.y + box.height / 2))
            }), true, `${route.file} ${width} ${selector} hit target`)
            right = rect.x + rect.width
          }
          const box = await back.boundingBox(), icon = await back.locator('svg').boundingBox()
          assert.ok(box.x >= 8 && box.x <= 24)
          assert.ok(Math.abs(icon.x + icon.width / 2 - box.x - box.width / 2) <= 1)
          assert.ok(Math.abs(icon.y + icon.height / 2 - center) <= 1)
          assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true)
        }
        await back.focus()
        await page.keyboard.press('Tab')
        assert.equal(await page.locator(route.controls[0]).evaluate((el) => document.activeElement === el), true)
        await back.focus()
        await page.keyboard.press('Enter')
        await page.waitForURL(home)
        await page.goto(url)
        await back.click()
        await page.waitForURL(home)
      }
      await page.goto(pathToFileURL(path.join(site, 'pages/graph.html')).href)
      await page.setViewportSize({ width: 320, height: 300 })
      const panel = await page.locator('[data-graph-settings]').boundingBox()
      assert.equal(panel.y, 52)
      assert.ok(panel.y + panel.height <= 288)
      await page.setViewportSize({ width: 1600, height: 1000 })
    })
    await check('graph: search and reset', async () => {
      await page.locator('[data-graph-search]').fill('no-such-entry-847293')
      assert.equal(await page.locator('[data-graph-path]').count(), 0)
      assert.equal(await page.locator('[data-graph-empty]').isVisible(), true)
      await page.locator('[data-reset-settings]').click()
      assert.equal(await page.locator('[data-graph-search]').inputValue(), '')
      assert.ok(await page.locator('[data-graph-path]').count() > 1)
    })
    await check('graph: searchable rule, color, delete, and Escape focus', async () => {
      await page.locator('[data-add-group]').click()
      await page.locator('[data-group-rule]').click()
      await page.locator('[data-rule-search]').fill('图谱')
      await page.getByRole('option', { name: '文件夹：图解与图谱', exact: true }).click()
      await page.locator('[data-group-palette]').click()
      await page.getByRole('button', { name: '紫色', exact: true }).click()
      assert.ok(await page.locator('[data-graph-path] circle[fill="#8b5cf6"]').count() > 0)
      await page.locator('[data-group-palette]').click()
      await page.keyboard.press('Escape')
      assert.equal(await page.locator('[data-group-palette]').evaluate((el) => document.activeElement === el), true)
      await page.locator('[data-remove-group]').click()
      assert.equal(await page.locator('[data-group-rule]').count(), 0)
    })
    await check('graph: orphan and changed search scope reset the camera', async () => {
      await page.locator('[data-zoom-in]').click()
      assert.equal(await page.locator('[data-zoom-level]').textContent(), '120%')
      await page.locator('[data-orphans]').uncheck()
      assert.equal(await page.locator('[data-zoom-level]').textContent(), '100%')
      await page.locator('[data-orphans]').check()
      await page.locator('[data-zoom-in]').click()
      await page.locator('[data-graph-search]').fill('no-such-entry-847293')
      assert.equal(await page.locator('[data-zoom-level]').textContent(), '100%')
      await page.locator('[data-reset-settings]').click()
    })
    await check('graph: pointer switch and keyboard node movement', async () => {
      await page.locator('[data-setting="arrows"]').check()
      assert.ok(await page.locator('line[marker-end]').count() > 0)
      const node = page.locator('[data-graph-path]').first()
      const id = await node.getAttribute('data-graph-path')
      await node.focus()
      const before = Number(await page.locator(`[data-graph-path="${id}"] circle`).getAttribute('cx'))
      await page.keyboard.press('Shift+ArrowRight')
      const after = Number(await page.locator(`[data-graph-path="${id}"] circle`).getAttribute('cx'))
      assert.ok(Math.abs(after - before - 5) < 1e-9)
      assert.equal(await page.evaluate(() => document.activeElement.dataset.graphPath), id)
    })
    await check('graph: list view, local scope, close focus', async () => {
      const all = await page.locator('[data-graph-path]').count()
      await page.locator('[data-scope="local"]').click()
      assert.ok(await page.locator('[data-graph-path]').count() <= all)
      await page.locator('[data-list-toggle]').click()
      assert.equal(await page.locator('.wiki-graph-zoom').isVisible(), false)
      assert.ok(await page.locator('[data-open]').count() > 0)
      await page.locator('[data-close-settings]').click()
      assert.equal(await page.locator('[data-settings-toggle]').evaluate((el) => document.activeElement === el), true)
    })
    const templatePath = fs.readdirSync(path.join(site, 'pages')).find((name) => name.startsWith('trajectories--'))
    assert.ok(templatePath, 'build a site containing a Tasks.md task before running this check')
    const templateURL = pathToFileURL(path.join(site, 'pages', templatePath)).href
    const template = fs.readFileSync(path.join(site, 'pages', templatePath), 'utf8')
    const events = [
      { id: 'prompt', kind: 'prompt', t: 0, role: 'main', status: 'success', title: '用户指令', paths: [], taskId: 'first' },
      { id: 'edit', kind: 'edit', t: 100, role: 'main', status: 'error', title: '修改失败', paths: ['src/A&B.ts'], taskId: 'first' },
      { id: 'read', kind: 'read', t: 100, role: 'main', status: 'success', title: '读取文件', paths: ['src/A&B.ts'], taskId: 'first' },
      { id: 'verify', kind: 'verify', t: 2000, role: 'main', status: 'success', title: '检查测试', command: 'pytest', paths: [], taskId: 'second' },
      { id: 'response', kind: 'response', t: 5000, role: 'main', status: 'success', title: '完成回复', paths: [], taskId: 'second', tokenUsage: { total: 400, context: 1200 } }
    ]
    const payload = { task: { id: 'fixture', title: '浏览器回归示例' }, events, tasks: [
      { id: 'first', title: 'First task', startEventId: 'prompt', endEventId: 'read' },
      { id: 'second', title: 'Second task', startEventId: 'verify', endEventId: 'response' }
    ], metrics: { turns: 1, toolCalls: 3, files: 1, errors: 1, totalTokens: 400, durationMs: 2000 } }
    const fixture = (name, data) => {
      const text = template.replace('<head>', `<head><base href="${templateURL}">`).replace(/(<script type="application\/json" id="wiki-trajectory-data">)[\s\S]*?<\/script>/, (_, prefix) => prefix + JSON.stringify(data).replace(/</g, '\\u003c') + '</script>')
      const file = path.join(temporary, name + '.html')
      fs.writeFileSync(file, text)
      return pathToFileURL(file).href
    }
    const entryURL = pathToFileURL(path.join(site, 'pages/trajectories.html')).href
    let entryPayload
    await check('analysis entry: project workbench selects the first task and matches Aster header geometry', async () => {
      await page.goto(entryURL)
      entryPayload = JSON.parse(await page.locator('#wiki-trajectory-data').textContent())
      assert.ok(entryPayload.task_options.length > 1)
      assert.equal(await page.locator('body').getAttribute('class'), 'wiki-workbench')
      assert.equal(entryPayload.task.id, entryPayload.task_options[0].id)
      assert.equal(await page.locator('[data-task-trigger]').getAttribute('data-selected-value'), entryPayload.task.id)
      const header = await page.locator('[data-traj-task-header]').boundingBox()
      const trigger = await page.locator('[data-task-trigger]').boundingBox()
      assert.equal(header.height, 47)
      assert.deepEqual([trigger.x, trigger.y, trigger.width, trigger.height], [56, 8, 200, 30])
      assert.ok((await page.title()).includes(entryPayload.task.title))
    })
    await check('analysis entry: search, empty results, Escape, keyboard switching and native history', async () => {
      const trigger = page.locator('[data-task-trigger]')
      await trigger.click()
      await page.locator('[data-task-search]').fill('no-such-task-847293')
      assert.equal(await page.locator('[data-task-empty]').textContent(), '无结果')
      await page.locator('[data-task-search]').press('Escape')
      assert.equal(await trigger.evaluate((el) => document.activeElement === el), true)
      await trigger.press('ArrowDown')
      await page.locator('[data-task-search]').press('ArrowDown')
      const target = entryPayload.task_options[1]
      await page.locator('[data-task-search]').press('Enter')
      const targetURL = new URL(target.href + '#analysis-task', entryURL).href
      await page.waitForURL(targetURL)
      await page.waitForFunction((id) => document.querySelector('[data-task-trigger]')?.dataset.selectedValue === id && document.activeElement === document.querySelector('[data-task-trigger]'), target.id)
      const selected = JSON.parse(await page.locator('#wiki-trajectory-data').textContent())
      assert.equal(selected.task.id, target.id)
      assert.ok((await page.title()).includes(target.title))
      await page.goBack()
      assert.equal(page.url(), entryURL)
      assert.equal(await page.locator('[data-task-trigger]').getAttribute('data-selected-value'), entryPayload.task.id)
      await page.goto(new URL(target.href, entryURL).href)
      assert.equal(await page.locator('[data-task-trigger]').getAttribute('data-selected-value'), target.id)
      await page.locator('[data-task-trigger]').click()
      assert.equal(await page.locator(`[data-task-option="${target.id}"]`).getAttribute('aria-selected'), 'true')
      await page.locator('[data-task-search]').press('Escape')
    })
    await check('analysis entry: event-empty tasks keep task navigation and zero tasks show a workbench empty state', async () => {
      await page.goto(fixture('empty-selectable-task', { task: entryPayload.task, events: [], task_options: entryPayload.task_options, project_scope: true }))
      assert.equal(await page.locator('[data-traj-content] [role="status"]').textContent(), '暂无执行事件记录')
      await page.locator('[data-task-trigger]').click()
      const target = entryPayload.task_options[1]
      await page.locator('[data-task-search]').fill(target.id)
      await page.locator(`[data-task-option="${target.id}"]`).click()
      await page.waitForURL(new URL(target.href + '#analysis-task', entryURL).href)
      assert.equal(await page.locator('[data-task-trigger]').getAttribute('data-selected-value'), target.id)
      await page.goto(fixture('zero-project-tasks', { task: { id: '', title: '轨迹分析' }, events: [], task_options: [], project_scope: true }))
      assert.equal(await page.locator('[data-traj-content] [role="status"]').textContent(), '没有可分析的任务')
      assert.equal(await page.locator('[data-traj-task-header]').isVisible(), true)
      assert.equal((await page.locator('[data-traj-task-header]').boundingBox()).height, 47)
      assert.equal(await page.locator('[data-task-select]').isVisible(), false)
      assert.equal(await page.locator('.wiki-workbench-back').count(), 1)
      assert.equal(await page.locator('.wiki-workbench-back').evaluate((el) => !!el.closest('header')), true)
      assert.equal(await page.getByRole('link', { name: '返回文档', exact: true }).isVisible(), true)
    })
    await check('analysis entry: task selector and popup fit five viewport widths', async () => {
      await page.goto(entryURL)
      for (const width of [1600, 900, 640, 390, 320]) {
        await page.setViewportSize({ width, height: 800 })
        assert.equal(await page.locator('[data-task-trigger]').evaluate((el) => el.getBoundingClientRect().width), 200)
        await page.locator('[data-task-trigger]').click()
        const popup = await page.locator('[data-task-popup]').boundingBox()
        assert.ok(popup.x >= 8 && popup.x + popup.width <= width - 8)
        assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true, `project analysis ${width}`)
        await page.locator('[data-task-search]').press('Escape')
      }
      await page.setViewportSize({ width: 1600, height: 1000 })
    })
    await page.goto(fixture('runtime', payload))
    await check('analysis: runtime metrics and four tracks', async () => {
      assert.equal(await page.locator('[data-analysis-metric="工具调用"]').textContent(), '3')
      assert.equal(await page.locator('[data-analysis-metric="累计执行时长"]').textContent(), '2秒')
      assert.equal(await page.locator('.wiki-traj-lane-labels > span').count(), 4)
    })
    await check('analysis: combined filters follow Aster OR semantics', async () => {
      await page.locator('[data-filter="error"]').click()
      await page.locator('[data-more-filters]').click()
      await page.locator('[data-filter="read"]').click()
      assert.equal(await page.locator('[data-filter="error"]').getAttribute('aria-pressed'), 'true')
      assert.equal(await page.locator('[data-filter="read"]').getAttribute('aria-pressed'), 'true')
      await page.locator('[data-traj-next]').click()
      assert.match(await page.locator('[data-traj-inspector] h3').textContent(), /读取文件/)
      await page.locator('[data-filter="all"]').click()
    })
    await check('analysis: true time positions and overlapping-event selection', async () => {
      await page.locator('[data-axis="time"]').click()
      const track = page.locator('[data-timeline-track]')
      const rect = await track.boundingBox()
      await page.mouse.click(rect.x + rect.width * 0.02, rect.y + 50)
      assert.equal(await page.getByRole('dialog', { name: '选择事件', exact: true }).isVisible(), true)
      await page.locator('[data-cluster] [data-event="read"]').click()
      assert.equal(await page.locator('[data-traj-playhead]').evaluate((el) => el.style.left), '2%')
      await page.mouse.click(rect.x + rect.width * 0.4, rect.y + 50)
      assert.match(await page.locator('[data-traj-inspector] h3').textContent(), /检查测试/)
      assert.equal(await page.locator('[data-traj-playhead]').evaluate((el) => el.style.left), '40%')
    })
    await check('analysis: task focus, range, and keyboard controls', async () => {
      await page.locator('[data-focus-task]').click()
      assert.ok(Number(await page.locator('[data-range-start]').inputValue()) > 0)
      await page.locator('[data-full-range]').click()
      await page.locator('[data-timeline-track]').focus()
      await page.keyboard.press('End')
      assert.match(await page.locator('[data-traj-inspector] h3').textContent(), /完成回复/)
      await page.keyboard.press('Home')
      assert.match(await page.locator('[data-traj-inspector] h3').textContent(), /用户指令/)
      await page.locator('[data-range-start]').focus()
      await page.keyboard.press('ArrowRight')
      assert.ok(Number(await page.locator('[data-range-start]').inputValue()) > 0)
      await page.locator('[data-full-range]').click()
    })
    await check('analysis: normal phase and collapse transitions animate actual elements', async () => {
      await page.emulateMedia({ reducedMotion: 'no-preference' })
      await page.locator('[data-timeline-track]').focus()
      await page.keyboard.press('Home')
      await page.keyboard.press('End')
      await page.waitForFunction(() => document.querySelector('[data-loop-ring]').getAnimations().some((animation) => animation.playState === 'running'))
      assert.equal(await page.locator('[data-loop-ring]').evaluate((el) => {
        const current = new DOMMatrix(getComputedStyle(el).transform), final = new DOMMatrix(el.style.transform)
        return Math.abs(current.a-final.a) > 0.001 || Math.abs(current.b-final.b) > 0.001
      }), true)
      await page.locator('[data-traj-collapse]').click()
      assert.equal(await page.locator('[data-traj-timeline-panel]').evaluate((el) => el.getAnimations().some((animation) => animation.playState === 'running')), true)
      await page.emulateMedia({ reducedMotion: 'reduce' })
      await page.waitForFunction(() => document.querySelector('[data-traj-timeline-panel]').hidden)
      assert.equal(await page.locator('[data-loop-ring]').evaluate((el) => el.getAnimations().length), 0)
      await page.locator('[data-traj-collapse]').click()
      assert.equal(await page.locator('[data-traj-timeline-panel]').evaluate((el) => el.getAnimations().length), 0)
      await page.emulateMedia({ reducedMotion: 'no-preference' })
    })
    await check('analysis: playback, collapse, and live reduced motion', async () => {
      await page.locator('[data-axis="step"]').click()
      await page.locator('[data-speed="16"]').click()
      await page.locator('[data-traj-play]').click()
      await page.waitForFunction(() => document.querySelector('[data-traj-play]').getAttribute('aria-pressed') === 'false')
      assert.match(await page.locator('[data-traj-inspector] h3').textContent(), /完成回复/)
      await page.locator('[data-traj-collapse]').click()
      await page.locator('[data-traj-timeline-panel]').waitFor({ state: 'hidden' })
      assert.equal(await page.locator('[data-traj-timeline-panel]').isVisible(), false)
      await page.locator('[data-traj-collapse]').click()
      await page.emulateMedia({ reducedMotion: 'reduce' })
      await page.waitForFunction(() => document.querySelector('[data-traj-loop]').dataset.analysisLoopMotion === 'instant')
      assert.equal(await page.locator('[data-traj-loop]').getAttribute('data-analysis-loop-motion'), 'instant')
    })
    await check('analysis: snapshots do not invent runtime totals or time axes', async () => {
      await page.goto(fixture('inventory', { task: payload.task, events: [
        { id: 'snapshot', kind: 'artifact', title: 'acceptance.json', paths: ['evidence/acceptance.json'], status: 'unknown', t: 100, time_source: '文件修改时间（非执行时间）' },
        { id: 'ledger', kind: 'note', title: 'Tasks.md 入账', paths: [], status: 'unknown', t: null, time_source: '任务台账（仅日期）' }
      ] }))
      assert.equal(await page.locator('[data-axis="time"]').isDisabled(), true)
      assert.equal(await page.locator('[data-analysis-metric="会话跨度"]').textContent(), '—')
      assert.equal(await page.locator('[data-analysis-metric="累计执行时长"]').textContent(), '—')
      assert.equal(await page.locator('[data-analysis-metric="工具调用"]').textContent(), '—')
      assert.match(await page.locator('[data-traj-inspector]').textContent(), /非执行时间/)
    })
    await check('analysis: all dense resources remain searchable and pageable', async () => {
      const dense = Array.from({ length: 300 }, (_, index) => ({
        id: 'artifact-' + index, kind: 'artifact', title: 'asset-' + String(index).padStart(3, '0') + '.json',
        status: 'unknown', t: index, time_source: '文件修改时间（非执行时间）',
        paths: ['evidence/asset-' + String(index).padStart(3, '0') + '.json']
      }))
      await page.goto(fixture('dense-inventory', { task: payload.task, events: dense }))
      await page.locator('.wiki-traj-inventory > summary').click()
      await page.locator('[data-resource-search]').fill('asset-299.json')
      assert.equal(await page.locator('[data-resource-inventory] [data-resource]').count(), 2)
      await page.locator('[data-resource-inventory] [data-resource]').last().click()
      assert.match(await page.locator('[data-traj-inspector] h3').textContent(), /asset-299/)
      await page.locator('[data-resource-search]').fill('')
      for (let index = 0; index < 11; index++) await page.locator('[data-inventory-page="1"]').click()
      assert.equal(await page.locator('[data-inventory-page="1"]').isDisabled(), true)
      await page.locator('[data-resource-inventory] [data-resource]').last().click()
      assert.match(await page.locator('[data-traj-inspector] h3').textContent(), /asset-299/)
      assert.ok(await page.locator('[data-resource-svg] [data-resource]').count() < 10)
    })
    await check('analysis: equal source timestamps retain a zero-duration time domain', async () => {
      await page.goto(fixture('same-time', { task: payload.task, events: events.map((event) => ({ ...event, t: 100 })) }))
      assert.equal(await page.locator('[data-axis="time"]').isEnabled(), true)
      await page.locator('[data-axis="time"]').click()
      assert.equal(await page.locator('[data-traj-playhead]').evaluate((el) => el.style.left), '0%')
      assert.equal(await page.locator('[data-analysis-metric="会话跨度"]').textContent(), '0ms')
      const rect = await page.locator('[data-timeline-track]').boundingBox()
      await page.mouse.click(rect.x + 1, rect.y + 50)
      assert.equal(await page.locator('[data-cluster] [data-event]').count(), events.length)
    })
    await check('analysis: missing source timestamps fall back to steps', async () => {
      await page.goto(fixture('missing-time', { task: payload.task, events: events.map((event, index) => ({ ...event, t: index === 2 ? null : event.t })) }))
      assert.equal(await page.locator('[data-axis="time"]').isDisabled(), true)
      assert.equal(await page.locator('[data-analysis-metric="会话跨度"]').textContent(), '—')
      assert.equal(await page.locator('[data-axis="step"]').getAttribute('aria-checked'), 'true')
    })
    await check('analysis: empty runs show the Aster empty state', async () => {
      await page.goto(fixture('empty-run', { task: payload.task, events: [] }))
      assert.equal(await page.getByRole('status', { name: '', exact: true }).textContent(), '暂无执行事件记录')
      assert.equal(await page.locator('[data-traj-play]').count(), 0)
    })
    await check('responsive: no horizontal overflow at five viewport widths', async () => {
      for (const width of [1600, 900, 640, 390, 320]) {
        await page.setViewportSize({ width, height: 800 })
        assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true, `analysis ${width}`)
      }
    })
    assert.deepEqual(errors, [])
    console.log(JSON.stringify({ result: 'PASS', checks, browserErrors: errors }, null, 2))
  } finally {
    await browser.close()
    fs.rmSync(temporary, { recursive: true, force: true })
  }
})().catch((error) => { console.error(error); process.exitCode = 1 })
