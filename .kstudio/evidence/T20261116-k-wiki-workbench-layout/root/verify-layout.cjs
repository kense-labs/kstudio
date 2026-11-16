const {chromium,expect}=require('/work/aster/apps/studio/node_modules/@playwright/test')
const fs=require('node:fs')
const base='file:///work/kense/kstudio/.kstudio/wiki/site/'
;(async()=>{
  const browser=await chromium.launch({headless:true,executablePath:'/usr/bin/chromium',args:['--no-sandbox']})
  const page=await browser.newPage({viewport:{width:1600,height:1000},locale:'zh-CN'})
  const errors=[],checks=[],geometry=[]
  page.on('pageerror',e=>errors.push(String(e)))
  const check=async(name,run)=>{await run();checks.push(name)}
  const payload=()=>page.locator('#wiki-trajectory-data').evaluate(el=>JSON.parse(el.textContent))
  try{
    await page.goto(base+'pages/trajectories.html')
    await check('trajectory landing itself is the analysis workbench',async()=>{
      await expect(page.locator('body')).toHaveClass(/wiki-workbench/)
      await expect(page.locator('#wiki-trajectory')).toBeVisible()
      await expect(page.locator('.docs-sidebar')).toHaveCount(0)
      await expect(page.locator('[data-traj-map]')).toBeVisible()
      await expect(page.locator('[data-traj-playback]')).toBeVisible()
    })
    const initial=await payload()
    const trigger=page.locator('[data-task-trigger]')
    await check('default task is the first published ledger task',async()=>{
      const ledger=fs.readFileSync('/work/kense/kstudio/.kstudio/wiki/site/artifacts/.kstudio/wiki/Tasks.md','utf8')
      const first=/^##\s+(T[\w.-]+)\s*[—–-]/m.exec(ledger)[1]
      expect(initial.task.id).toBe(first)
      expect(initial.task_options[0].id).toBe(first)
      await expect(trigger).toHaveAttribute('data-selected-value',first)
      await expect(page.locator('[data-task-value]')).toHaveText(initial.task.title)
    })
    await check('project header matches Aster 47 / 200 / 30 geometry',async()=>{
      const box=await trigger.boundingBox(),head=await page.locator('.wiki-traj > header').boundingBox()
      expect(box.x).toBe(20);expect(box.y).toBe(8);expect(box.width).toBe(200);expect(box.height).toBe(30)
      expect(head.height).toBe(47)
    })
    await check('task picker search empty result and Escape restore focus',async()=>{
      await trigger.click()
      await expect(page.locator('[data-task-popup]')).toBeVisible()
      await expect(page.locator('[data-task-options] [role="option"]')).toHaveCount(initial.task_options.length)
      await page.locator('[data-task-search]').fill('__missing_task__')
      await expect(page.locator('[data-task-options] [role="option"]')).toHaveCount(0)
      await page.keyboard.press('Escape')
      await expect(page.locator('[data-task-popup]')).toBeHidden()
      await expect(trigger).toBeFocused()
    })
    const other=initial.task_options.find(item=>item.id!==initial.task.id)
    expect(other).toBeTruthy()
    await check('keyboard task selection opens the chosen task in the same layout',async()=>{
      await trigger.click()
      await page.locator('[data-task-search]').fill(other.id)
      await expect(page.locator('[data-task-options] [role="option"]')).toHaveCount(1)
      await page.keyboard.press('ArrowDown')
      await page.keyboard.press('Enter')
      await expect(trigger).toHaveAttribute('data-selected-value',other.id)
      expect((await payload()).task.id).toBe(other.id)
      await expect(page.locator('[data-task-value]')).toHaveText(other.title)
      await expect(page.locator('[data-traj-map]')).toBeVisible()
      await expect(page.locator('.docs-sidebar')).toHaveCount(0)
    })
    await check('direct deep link and browser back keep the selected task consistent',async()=>{
      await page.goBack()
      await expect(trigger).toHaveAttribute('data-selected-value',initial.task.id)
      await page.goto(new URL(other.href,base+'pages/trajectories.html').href)
      await expect(trigger).toHaveAttribute('data-selected-value',other.id)
      expect((await payload()).task.id).toBe(other.id)
    })
    await page.goto(base+'pages/trajectories.html')
    await check('five widths keep task selector, analysis and popup within the viewport',async()=>{
      for(const width of [1600,900,640,390,320]){
        await page.setViewportSize({width,height:width===1600?1000:800})
        await page.evaluate(()=>document.fonts.ready)
        expect(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true)
        const map=await page.locator('[data-traj-map]').boundingBox(),inspector=await page.locator('[data-traj-inspector]').boundingBox()
        if(width>640){expect(inspector.x).toBeCloseTo(width*.7,1);expect(inspector.y).toBeCloseTo(map.y,1)}
        else{expect(map.height).toBe(520);expect(inspector.y).toBeCloseTo(map.y+map.height,1)}
        geometry.push({width,header:await page.locator('.wiki-traj > header').boundingBox(),selector:await trigger.boundingBox(),map,inspector})
        await page.screenshot({path:`/evidence/root/analysis-${width}.png`,fullPage:true,animations:'disabled'})
        await trigger.click()
        const popup=await page.locator('[data-task-popup]').boundingBox()
        expect(popup.x).toBeGreaterThanOrEqual(0)
        expect(popup.x+popup.width).toBeLessThanOrEqual(width+1)
        await page.screenshot({path:`/evidence/root/task-picker-${width}.png`,fullPage:true,animations:'disabled'})
        await page.keyboard.press('Escape')
      }
    })
    await check('graph retains its accepted full viewport layout',async()=>{
      await page.setViewportSize({width:1600,height:1000})
      await page.goto(base+'pages/graph.html')
      expect((await page.locator('.wiki-graph-header').boundingBox()).height).toBe(44)
      const settings=await page.locator('[data-graph-settings]').boundingBox()
      expect(settings.x).toBe(1348);expect(settings.y).toBe(12);expect(settings.width).toBe(240)
      await page.screenshot({path:'/evidence/root/graph-1600.png',fullPage:true,animations:'disabled'})
    })
    expect(errors).toEqual([])
    fs.writeFileSync('/evidence/root/independent-layout.json',JSON.stringify({ok:true,checks,geometry,pageErrors:errors},null,2))
    console.log(`PASS ${checks.length} independent layout and task navigation checks`)
  }catch(e){
    fs.writeFileSync('/evidence/root/layout-failure.json',JSON.stringify({ok:false,checks,geometry,pageErrors:errors,error:String(e)},null,2))
    await page.screenshot({path:'/evidence/root/layout-failure.png',fullPage:true})
    throw e
  }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1})
