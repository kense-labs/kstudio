const {chromium,expect}=require('/work/aster/apps/studio/node_modules/@playwright/test')
const fs=require('node:fs')
;(async()=>{
  const browser=await chromium.launch({headless:true,executablePath:'/usr/bin/chromium',args:['--no-sandbox']})
  try{
    const page=await browser.newPage({viewport:{width:1600,height:1000}}),errors=[]
    page.on('pageerror',e=>errors.push(String(e)))
    const site='file:///work/kense/kstudio/.kstudio/wiki/site/'
    await page.goto(site+'pages/trajectories--t20261116-k-wiki-aster-alignment.html')
    await expect(page.locator('#wiki-trajectory')).toBeVisible()
    await page.locator('[data-traj-next]').click()
    await expect(page.locator('[data-timeline-track]')).toHaveAttribute('aria-valuenow','2')
    await page.screenshot({path:'/evidence/delivery-own-trajectory.png',fullPage:true})
    await page.goto(site+'artifacts/.kstudio/evidence/T20261116-k-wiki-aster-alignment/root/comparison.html')
    const images=await page.locator('img').evaluateAll(async imgs=>{await Promise.all(imgs.map(img=>img.decode()));return imgs.map(img=>({src:img.getAttribute('src'),width:img.naturalWidth,height:img.naturalHeight}))})
    expect(images.length).toBe(8)
    expect(images.every(img=>img.width>0&&img.height>0)).toBe(true)
    expect(await page.locator('.pair').first().evaluate(el=>getComputedStyle(el).display)).toBe('grid')
    expect(errors).toEqual([])
    fs.writeFileSync('/evidence/delivery-smoke.json',JSON.stringify({ok:true,ownTrajectoryReplay:true,packagedComparisonImages:images,localStyles:true,pageErrors:errors},null,2))
    console.log('PASS: new task replay and packaged comparison HTML/CSS/8 PNGs')
  }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1})
