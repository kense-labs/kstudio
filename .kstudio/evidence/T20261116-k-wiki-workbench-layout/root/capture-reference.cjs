const {chromium}=require('/work/aster/apps/studio/node_modules/@playwright/test')
const fs=require('node:fs')
;(async()=>{
  const browser=await chromium.launch({headless:true,executablePath:'/usr/bin/chromium',args:['--no-sandbox']})
  try{
    const page=await browser.newPage({viewport:{width:1600,height:1000},locale:'zh-CN'})
    const errors=[]
    page.on('pageerror',e=>errors.push(String(e)))
    await page.goto('http://host.docker.internal:4320/windows/main/index.html?analysis')
    await page.locator('[data-testid="analysis-radial-map"]').waitFor()
    await page.evaluate(()=>document.fonts.ready)
    const regions=await page.evaluate(()=>[...document.querySelectorAll('section[aria-label="工作区分析"] > header,section[aria-label="工作区分析"] > header button,[data-testid="analysis-radial-map"]')].map(el=>({role:el.getAttribute('role'),name:el.getAttribute('aria-label'),tag:el.tagName,x:el.getBoundingClientRect().x,y:el.getBoundingClientRect().y,width:el.getBoundingClientRect().width,height:el.getBoundingClientRect().height})))
    for(const width of [1600,900,640,390,320]){
      await page.setViewportSize({width,height:width===1600?1000:800})
      await page.screenshot({path:`/evidence/root/aster-project-${width}.png`,fullPage:true,animations:'disabled'})
    }
    await page.getByRole('button',{name:'选择要分析的任务',exact:true}).click()
    await page.screenshot({path:'/evidence/root/aster-picker-320.png',fullPage:true,animations:'disabled'})
    fs.writeFileSync('/evidence/root/reference-layout.json',JSON.stringify({regions,errors},null,2))
    if(errors.length)throw new Error(errors.join('\n'))
    console.log(JSON.stringify(regions,null,2))
  }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1})
