const { chromium } = require('/work/aster/apps/studio/node_modules/@playwright/test')
const fs = require('node:fs')

;(async () => {
  const browser = await chromium.launch({ headless:true, executablePath:'/usr/bin/chromium', args:['--no-sandbox'] })
  try {
    const page = await browser.newPage({ viewport:{width:1600,height:1000}, locale:'zh-CN' })
    const errors = []
    page.on('pageerror', e => errors.push(String(e)))
    const fixture = process.env.FIXTURE === '1'
    const folder = fixture ? 'file:///tmp/kstudio-wiki-visual-fixtures-20261116/' : 'file:///work/kense/kstudio/.kstudio/wiki/site/'
    const paths = fixture ? { graph:'graph-aster-notes.html', analysis:'analysis-aster-corpus.html' } : { graph:'pages/graph.html', analysis:'pages/trajectories--t20261116-k-loop.html', docs:'index.html' }
    const geometries = []
    for (const [mode, path] of Object.entries(paths)) {
      await page.goto(folder + path)
      await page.evaluate(() => document.fonts.ready)
      for (const width of [1600,900,640,390,320]) {
        await page.setViewportSize({width,height:width === 1600 ? 1000 : 800})
        await page.screenshot({ path:`/evidence/${fixture ? 'matched' : 'candidate'}-${mode}-${width}.png`, fullPage:true, animations:'disabled' })
        geometries.push(await page.evaluate(({mode,width}) => ({ mode,width,scrollWidth:document.documentElement.scrollWidth,innerWidth,
          regions:[...document.querySelectorAll('.wiki-graph-header,.wiki-graph-settings,.wiki-graph-zoom,.wiki-traj-metrics,.wiki-traj-main,.wiki-traj-inspector,.wiki-traj-playback,.wiki-traj-filters-bar,.wiki-traj-timeline-wrap')].map(el=>({name:el.className,x:el.getBoundingClientRect().x,y:el.getBoundingClientRect().y,width:el.getBoundingClientRect().width,height:el.getBoundingClientRect().height}))
        }),{mode,width}))
      }
    }
    fs.writeFileSync(`/evidence/${fixture ? 'matched' : 'candidate'}-geometry.json`,JSON.stringify(geometries,null,2))
    fs.writeFileSync(`/evidence/${fixture ? 'matched' : 'candidate'}-errors.json`,JSON.stringify(errors,null,2))
    if(errors.length)throw new Error(errors.join('\n'))
  } finally { await browser.close() }
})().catch(e=>{console.error(e);process.exitCode=1})
