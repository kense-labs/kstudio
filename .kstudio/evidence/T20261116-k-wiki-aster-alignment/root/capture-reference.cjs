const { chromium } = require('/work/aster/apps/studio/node_modules/@playwright/test')
const fs = require('node:fs')

;(async () => {
  const browser = await chromium.launch({ headless: true, executablePath: '/usr/bin/chromium', args: ['--no-sandbox'] })
  const page = await browser.newPage({ viewport: { width: 1600, height: 1000 }, locale: 'zh-CN' })
  const errors = []
  page.on('pageerror', e => errors.push(String(e)))
  for (const mode of ['graph', 'analysis']) {
    await page.goto(`http://host.docker.internal:4320/windows/main/index.html?${mode}`)
    await page.locator(mode === 'graph' ? 'header' : '[data-testid="analysis-radial-map"]').first().waitFor()
    await page.evaluate(() => document.fonts.ready)
    if (mode === 'analysis') {
      fs.writeFileSync('/evidence/aster-reference-run.json', JSON.stringify(await page.evaluate(() => window.__ASTER_REFERENCE_RUN__), null, 2))
    } else {
      fs.writeFileSync('/evidence/aster-reference-graph.json', JSON.stringify(await page.evaluate(() => window.__ASTER_REFERENCE_GRAPH__), null, 2))
    }
    for (const width of [1600, 900, 640, 390, 320]) {
      await page.setViewportSize({ width, height: width === 1600 ? 1000 : 800 })
      await page.screenshot({ path: `/evidence/aster-${mode}-${width}.png`, fullPage: true, animations: 'disabled' })
    }
  }
  fs.writeFileSync('/evidence/reference-errors.json', JSON.stringify(errors, null, 2))
  await browser.close()
  if (errors.length) throw new Error(errors.join('\n'))
})().catch(e => { console.error(e); process.exitCode = 1 })
