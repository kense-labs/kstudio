const { chromium, expect } = require('/work/aster/apps/studio/node_modules/@playwright/test')
const fs = require('node:fs')
const base = 'file:///work/kense/kstudio/.kstudio/wiki/site/'

;(async () => {
  const browser = await chromium.launch({ headless: true, executablePath: '/usr/bin/chromium', args: ['--no-sandbox'] })
  const page = await browser.newPage({ viewport: { width: 1600, height: 1000 }, locale: 'zh-CN' })
  const errors = [], checks = [], geometry = []
  page.on('pageerror', error => errors.push(String(error)))
  const pages = fs.readdirSync('/work/kense/kstudio/.kstudio/wiki/site/pages')
  const task = pages.find(name => name.startsWith('trajectories--'))
  expect(task).toBeTruthy()
  const routes = [
    { name: 'graph', path: 'pages/graph.html', header: '.wiki-graph-header', height: 44, controls: ['[data-settings-toggle]', '[data-list-toggle]', '[data-graph-count]'] },
    { name: 'analysis', path: 'pages/trajectories.html', header: '.wiki-traj-task-header', height: 47, controls: ['[data-task-trigger]'] },
    { name: 'task', path: `pages/${task}`, header: '.wiki-traj-task-header', height: 47, controls: ['[data-task-trigger]'] }
  ]
  try {
    for (const route of routes) {
      await page.goto(base + route.path)
      const header = page.locator(route.header)
      const back = page.getByRole('link', { name: '返回文档', exact: true })
      await expect(back).toHaveCount(1)
      await expect(back).toBeVisible()
      for (const width of [1600, 900, 640, 390, 320]) {
        await page.setViewportSize({ width, height: width === 1600 ? 1000 : 800 })
        await page.evaluate(() => document.fonts.ready)
        const head = await header.boundingBox(), box = await back.boundingBox()
        expect(head.y).toBe(0)
        expect(head.height).toBe(route.height)
        expect(box.x).toBeGreaterThanOrEqual(8)
        expect(box.x).toBeLessThanOrEqual(24)
        expect(box.y).toBeGreaterThanOrEqual(head.y)
        expect(box.y + box.height).toBeLessThanOrEqual(head.y + head.height)
        const center = head.y + head.height / 2
        expect(Math.abs(box.y + box.height / 2 - center)).toBeLessThanOrEqual(1)
        const icon = await back.locator('svg').boundingBox()
        expect(Math.abs(icon.x + icon.width / 2 - box.x - box.width / 2)).toBeLessThanOrEqual(1)
        expect(Math.abs(icon.y + icon.height / 2 - center)).toBeLessThanOrEqual(1)
        expect(await back.evaluate(el => el.closest('header') !== null)).toBe(true)
        const items = [{ selector: '.wiki-workbench-back', box }]
        for (const selector of route.controls) {
          const locator = page.locator(selector), item = await locator.boundingBox()
          expect(Math.abs(item.y + item.height / 2 - center)).toBeLessThanOrEqual(1)
          expect(item.x).toBeGreaterThanOrEqual(items.at(-1).box.x + items.at(-1).box.width)
          expect(item.x + item.width).toBeLessThanOrEqual(width)
          items.push({ selector, box: item })
        }
        for (const item of items) {
          expect(await page.locator(item.selector).evaluate(el => {
            const rect = el.getBoundingClientRect()
            return el.contains(document.elementFromPoint(rect.x + rect.width / 2, rect.y + rect.height / 2))
          })).toBe(true)
        }
        expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)
        if (route.name !== 'graph') {
          expect(await page.locator('[data-traj-playback] .wiki-workbench-back').count()).toBe(0)
          expect(items[1].box.width).toBe(200)
        }
        geometry.push({ route: route.name, width, header: head, items })
        if ([1600, 390].includes(width)) await page.screenshot({ path: `/evidence/root/${route.name}-${width}.png`, fullPage: true, animations: 'disabled' })
      }
      checks.push(`${route.name}: single top-left return and header centers, hit targets, five widths`)
      await back.focus()
      await page.keyboard.press('Tab')
      await expect(page.locator(route.controls[0])).toBeFocused()
      await back.focus()
      await page.keyboard.press('Enter')
      await expect(page).toHaveURL(base + 'index.html')
      await expect(page.locator('body')).not.toHaveClass(/wiki-workbench/)
      await page.goto(base + route.path)
      await back.click()
      await expect(page).toHaveURL(base + 'index.html')
      checks.push(`${route.name}: Tab order and keyboard/click return to local documents`)
    }
    expect(errors).toEqual([])
    fs.writeFileSync('/evidence/root/independent-headers.json', JSON.stringify({ ok: true, checks, geometry, pageErrors: errors }, null, 2))
    console.log(`PASS ${checks.length} actual-site header and return checks`)
  } catch (error) {
    fs.writeFileSync('/evidence/root/header-failure.json', JSON.stringify({ ok: false, checks, geometry, pageErrors: errors, error: String(error) }, null, 2))
    await page.screenshot({ path: '/evidence/root/header-failure.png', fullPage: true })
    throw error
  } finally {
    await browser.close()
  }
})().catch(error => { console.error(error); process.exitCode = 1 })
