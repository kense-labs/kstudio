# Instructions

- Following Playwright test failed.
- Explain why, be concise, respect Playwright best practices.
- Provide a snippet of code with the fix, if possible.

# Test info

- Name: workspace-analysis.spec.ts >> 分析在同一画布融合 Agent 循环与资源图并联动检查器和时间轴
- Location: tests/e2e/knowledge/workspace-analysis.spec.ts:9:5

# Error details

```
TimeoutError: locator.click: Timeout 20000ms exceeded.
Call log:
  - waiting for getByRole('button', { name: '查看项目 订单 API · 执行回放 的百科' })

```

# Page snapshot

```yaml
- generic [ref=e4]:
  - generic [ref=e6]:
    - button "工作" [ref=e12] [cursor=pointer]
    - button "设置" [ref=e20] [cursor=pointer]
  - main [ref=e27]:
    - generic [ref=e32]:
      - generic [ref=e36]:
        - generic [ref=e37]:
          - generic [ref=e41]:
            - generic [ref=e43]:
              - button [disabled]:
                - generic: 添加智能体
              - button [ref=e45] [cursor=pointer]
            - listbox [ref=e49]:
              - generic [ref=e55]:
                - button [ref=e56] [cursor=pointer]:
                  - generic [ref=e57]: 未关联智能体
                - button [ref=e58] [cursor=pointer]
            - status [ref=e59]
          - separator [ref=e60]
        - button [pressed] [ref=e70] [cursor=pointer]
      - generic [ref=e77]:
        - complementary [ref=e78]:
          - generic [ref=e79]:
            - generic [ref=e80]:
              - button "新建任务" [ref=e81] [cursor=pointer]
              - button "搜索任务" [ref=e85] [cursor=pointer]
            - navigation "工作导航" [ref=e89]:
              - button "连接器" [ref=e90] [cursor=pointer]
              - button "技能" [ref=e94] [cursor=pointer]
              - button "自动化" [ref=e98] [cursor=pointer]
            - generic [ref=e103]:
              - region "项目" [ref=e104]:
                - generic [ref=e105]:
                  - heading "项目" [level=3] [ref=e106]
                  - button "新建项目" [ref=e107] [cursor=pointer]
                - generic [ref=e110]:
                  - generic [ref=e111]:
                    - button "订单 API · 执行回放" [expanded] [ref=e112] [cursor=pointer]
                    - button "在项目中新建任务" [ref=e119] [cursor=pointer]
                  - generic [ref=e125]:
                    - button "检查订单 API 并验证修改" [ref=e126] [cursor=pointer]
                    - generic:
                      - button "更多：检查订单 API 并验证修改"
              - region "最近" [ref=e129]:
                - heading "最近" [level=3] [ref=e131]
                - generic [ref=e133]:
                  - button "检查订单 API 并验证修改" [ref=e134] [cursor=pointer]
                  - generic:
                    - button "更多：检查订单 API 并验证修改"
        - button "收起侧边栏" [pressed] [ref=e137] [cursor=pointer]
        - main [ref=e140]:
          - generic [ref=e142]:
            - generic [ref=e143]:
              - heading "Aster" [level=1] [ref=e144]
              - generic [ref=e159]:
                - generic:
                  - generic:
                    - generic:
                      - region
                    - generic:
                      - generic:
                        - generic:
                          - generic: Esc
                          - generic: 关闭
                        - generic:
                          - generic: ▲▼
                          - generic: 选择
                        - generic:
                          - generic: Ctrl
                          - generic: +
                          - generic: ▲▼
                          - generic: 翻页
                        - generic:
                          - generic: Tab/↩︎
                          - generic: 确认
                - generic [ref=e160]:
                  - textbox "描述任务，输入 / 使用指令或技能，@ 选择工作区文件" [ref=e164]:
                    - paragraph [ref=e165]: 描述任务，输入 / 使用指令或技能，@ 选择工作区文件
                  - generic [ref=e166]:
                    - generic [ref=e168]:
                      - button "更多选项" [ref=e169] [cursor=pointer]
                      - 'button "授权模式: 请求批准" [ref=e171] [cursor=pointer]':
                        - generic [ref=e175]: 请求批准
                      - button "优化提示词" [disabled] [ref=e176]
                    - generic [ref=e179]:
                      - button "选择模型" [ref=e180] [cursor=pointer]
                      - button "发送" [disabled] [ref=e185]
              - toolbar "任务范围" [ref=e190]:
                - 'button "任务范围: 选择项目 · 当前目录" [ref=e191] [cursor=pointer]':
                  - generic [ref=e194]: 选择项目
                  - generic [ref=e195]: ·
                  - generic [ref=e196]: 当前目录
            - generic [ref=e200]:
              - button "拖动调整大小" [ref=e201]
              - article [ref=e203]:
                - generic [ref=e204]:
                  - generic [ref=e208]: 写作
                  - button "去拟稿" [ref=e209] [cursor=pointer]
                - button "通知 发布需要周知或执行的事项。" [ref=e213] [cursor=pointer]:
                  - generic [ref=e214]: 通知
                  - generic [ref=e215]: 发布需要周知或执行的事项。
```

# Test source

```ts
  1   | import { expect, test } from '@playwright/test'
  2   | 
  3   | import en from '../../../src/renderer/i18n/locales/en-us.json'
  4   | import zh from '../../../src/renderer/i18n/locales/zh-cn.json'
  5   | import { buildWorkspaceAnalysisLongMessages } from '../../../src/renderer/pages/knowledge/__tests__/fixtures/workspaceAnalysisLong'
  6   | import { workspaceAnalysisMessages } from '../../../src/renderer/pages/knowledge/__tests__/fixtures/workspaceAnalysisRun'
  7   | import { installWorkbench } from '../workbench-office/fixture'
  8   | 
  9   | test('分析在同一画布融合 Agent 循环与资源图并联动检查器和时间轴', async ({ page }, testInfo) => {
  10  |   await page.setViewportSize({ width: 1600, height: 1000 })
  11  |   const project = { id: 'workspace-alpha', name: '订单 API · 执行回放', path: '/tmp/aster-workbench-office' }
  12  |   const session = { id: 'analysis-visual', name: '检查订单 API 并验证修改' }
  13  |   // The projection corpus uses relative tool clocks; this visual fixture uses that same epoch for messages.
  14  |   const messageTimes = [0, 1000, 6800, 7000]
  15  |   await installWorkbench(page, {
  16  |     sessions: [
  17  |       {
  18  |         ...session,
  19  |         messages: workspaceAnalysisMessages.map((message) => ({
  20  |           id: message.id,
  21  |           role: message.role as 'user' | 'assistant',
  22  |           text: message.parts
  23  |             .filter((part) => part.type === 'text')
  24  |             .map((part) => part.text)
  25  |             .join(''),
  26  |           parts: message.parts as unknown as Record<string, unknown>[],
  27  |           stats: message.metadata?.stats as Record<string, unknown> | undefined
  28  |         }))
  29  |       }
  30  |     ],
  31  |     ui: { withAgent: false, projects: [project], sessions: [{ ...session, place: 'project', projectId: project.id }] }
  32  |   })
  33  |   await page.route(`**/api/agent-workspaces/${project.id}`, (route) =>
  34  |     route.fulfill({
  35  |       status: 200,
  36  |       contentType: 'application/json',
  37  |       body: JSON.stringify({
  38  |         ...project,
  39  |         type: 'user',
  40  |         orderKey: 'a0',
  41  |         createdAt: '2026-10-28T10:00:00.000Z',
  42  |         updatedAt: '2026-10-28T10:00:00.000Z'
  43  |       })
  44  |     })
  45  |   )
  46  |   await page.route(`**/api/agent-sessions/${session.id}/messages**`, (route) =>
  47  |     route.fulfill({
  48  |       status: 200,
  49  |       contentType: 'application/json',
  50  |       body: JSON.stringify({
  51  |         items: workspaceAnalysisMessages
  52  |           .map((message, index) => ({
  53  |             id: message.id,
  54  |             sessionId: session.id,
  55  |             role: message.role,
  56  |             data: { parts: message.parts },
  57  |             status: 'success',
  58  |             modelId: message.metadata?.modelId ?? null,
  59  |             messageSnapshot: null,
  60  |             stats: message.metadata?.stats ?? null,
  61  |             delivery: null,
  62  |             searchableText: '',
  63  |             runtimeResumeToken: null,
  64  |             createdAt: new Date(messageTimes[index]).toISOString(),
  65  |             updatedAt: new Date(messageTimes[index]).toISOString()
  66  |           }))
  67  |           .reverse(),
  68  |         nextCursor: null
  69  |       })
  70  |     })
  71  |   )
  72  |   await page.goto('/windows/main/index.html')
> 73  |   await page.getByRole('button', { name: `查看项目 ${project.name} 的百科` }).click()
      |                                                                        ^ TimeoutError: locator.click: Timeout 20000ms exceeded.
  74  |   await expect(page.getByRole('tab', { name: '分析', exact: true })).toHaveAttribute('aria-selected', 'true')
  75  |   const map = page.getByTestId('analysis-radial-map')
  76  |   const loop = map.getByRole('region', { name: zh['workspace_wiki.analysis.loop.title'], exact: true })
  77  |   const timeline = page.getByRole('slider', { name: zh['workspace_wiki.analysis.timeline'], exact: true })
  78  |   await expect(loop).toBeVisible()
  79  |   await expect(page.getByRole('radiogroup', { name: zh['workspace_wiki.analysis.view'], exact: true })).toHaveCount(0)
  80  |   await expect(map.locator('.react-flow__node').first()).toBeVisible()
  81  |   await timeline.focus()
  82  |   await timeline.press('Home')
  83  |   await expect(
  84  |     loop.getByRole('button', { name: zh['workspace_wiki.analysis.loop.verify'], exact: true })
  85  |   ).toBeDisabled()
  86  |   await page.screenshot({ path: testInfo.outputPath('analysis-loop-start.png') })
  87  |   for (let step = 0; step < 4; step += 1) await timeline.press('ArrowRight')
  88  |   await expect(
  89  |     loop.getByRole('button', { name: zh['workspace_wiki.analysis.loop.verify'], exact: true })
  90  |   ).toHaveAttribute('aria-pressed', 'true')
  91  |   await expect(loop.getByRole('button', { name: zh['workspace_wiki.analysis.loop.verify'], exact: true })).toHaveCSS(
  92  |     'color',
  93  |     'rgb(180, 35, 24)'
  94  |   )
  95  |   await expect(loop.getByText(zh['workspace_wiki.analysis.status.error'], { exact: true })).toBeVisible()
  96  |   await expect(
  97  |     map.locator('.react-flow__edge[data-id$=":verify"] .react-flow__edge-path').filter({ visible: true }).first()
  98  |   ).toHaveCSS('stroke', 'rgb(180, 35, 24)')
  99  |   await page.screenshot({ path: testInfo.outputPath('analysis-loop-failed-check.png') })
  100 |   await timeline.press('End')
  101 |   await expect(loop.getByText('model-b', { exact: true })).toBeVisible()
  102 |   for (const width of [1100, 900, 768, 320]) {
  103 |     await page.setViewportSize({ width, height: 800 })
  104 |     await expect(loop).toBeVisible()
  105 |     expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)
  106 |     await page.screenshot({ path: testInfo.outputPath(`analysis-loop-${width}.png`) })
  107 |   }
  108 |   await page.setViewportSize({ width: 1600, height: 1000 })
  109 |   await page.emulateMedia({ reducedMotion: 'reduce' })
  110 |   await expect(loop).toHaveAttribute('data-analysis-loop-motion', 'instant')
  111 |   await expect(map.locator('.react-flow__node[aria-label="src/orders/deferred.ts"]')).toBeInViewport()
  112 |   await page.mouse.move(1100, 65)
  113 |   await page.screenshot({ path: testInfo.outputPath('analysis-loop-settled.png') })
  114 |   await page.emulateMedia({ reducedMotion: 'no-preference' })
  115 |   await loop.getByRole('button', { name: zh['workspace_wiki.analysis.loop.verify'], exact: true }).click()
  116 |   await expect(page.getByRole('complementary').getByRole('heading', { level: 3 })).toHaveText('bash')
  117 |   await page.getByRole('button', { name: zh['workspace_wiki.analysis.play'], exact: true }).click()
  118 |   await expect(
  119 |     loop.getByRole('button', { name: zh['workspace_wiki.analysis.loop.action'], exact: true })
  120 |   ).toHaveAttribute('aria-pressed', 'true')
  121 |   await page.getByRole('button', { name: zh['workspace_wiki.analysis.pause'], exact: true }).click()
  122 |   await timeline.press('Home')
  123 |   await expect(map.locator('.react-flow__node').first()).toHaveCSS('position', 'absolute')
  124 |   await expect.poll(() => map.locator('.react-flow__node').count()).toBeGreaterThan(30)
  125 |   await expect(map.locator('.react-flow__edge-path').first()).toHaveCSS('stroke', 'rgb(212, 212, 212)')
  126 |   const bounds = await map.boundingBox()
  127 |   expect(bounds?.width).toBeGreaterThan(600)
  128 |   expect(bounds?.height).toBeGreaterThan(250)
  129 |   await expect(page.locator('[data-analysis-axis="step"]')).toBeVisible()
  130 |   await timeline.focus()
  131 |   await timeline.press('Home')
  132 |   await expect(timeline).toHaveAttribute('aria-valuetext', /1\s*\/|1.*38/)
  133 |   const canvas = timeline.locator('canvas')
  134 |   const painted = await canvas.evaluate((element) => (element as HTMLCanvasElement).toDataURL())
  135 |   await timeline.hover({ position: { x: 200, y: 48 } })
  136 |   await expect(page.getByRole('tooltip')).toBeVisible()
  137 |   await expect.poll(() => canvas.evaluate((element) => (element as HTMLCanvasElement).toDataURL())).toBe(painted)
  138 |   await page.mouse.move(100, 100)
  139 |   await expect.poll(() => canvas.evaluate((element) => (element as HTMLCanvasElement).toDataURL())).toBe(painted)
  140 |   await timeline.press('ArrowRight')
  141 |   const beforePlay = await timeline.getAttribute('aria-valuetext')
  142 |   await page.getByRole('button', { name: zh['workspace_wiki.analysis.play'], exact: true }).click()
  143 |   await expect(timeline).not.toHaveAttribute('aria-valuetext', beforePlay!)
  144 |   await page.getByRole('button', { name: zh['workspace_wiki.analysis.pause'], exact: true }).click()
  145 |   await page.screenshot({ path: testInfo.outputPath('analysis-replay-midpoint.png') })
  146 |   const inspector = page.getByRole('complementary', { name: zh['workspace_wiki.analysis.event_details'] })
  147 |   await expect(inspector).toBeVisible()
  148 |   for (const label of [
  149 |     'workspace_wiki.analysis.view_story',
  150 |     'workspace_wiki.analysis.view_state',
  151 |     'workspace_wiki.analysis.generate_annotation',
  152 |     'workspace_wiki.analysis.export',
  153 |     'workspace_wiki.analysis.export_raw',
  154 |     'workspace_wiki.analysis.resource.list',
  155 |     'workspace_wiki.analysis.event_details',
  156 |     'workspace_wiki.analysis.follow_latest',
  157 |     'workspace_wiki.analysis.event_count',
  158 |     'workspace_wiki.analysis.timeline',
  159 |     'common.refresh',
  160 |     'common.reset'
  161 |   ]) {
  162 |     await expect(page.getByText(zh[label as keyof typeof zh], { exact: true })).toHaveCount(0)
  163 |   }
  164 |   for (const label of ['edit', 'error', 'delay', 'artifact', 'retry', 'model_switch'] as const) {
  165 |     await expect(
  166 |       page.getByRole('button', {
  167 |         name: `${zh['common.next']} · ${zh[`workspace_wiki.analysis.kind.${label}`]}`,
  168 |         exact: true
  169 |       })
  170 |     ).toHaveCount(0)
  171 |   }
  172 |   await expect(
  173 |     page.getByRole('button', { name: `${zh['common.next']} · ${zh['common.retry']}`, exact: true })
```