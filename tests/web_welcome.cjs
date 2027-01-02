const assert=require('node:assert/strict');
(async()=>{
 const browser=await require('playwright').chromium.launch(process.env.CI ? {} : {channel:'chrome'});
 try{
 const p=await browser.newPage({viewport:{width:390,height:844},isMobile:true,hasTouch:true});
 p.setDefaultTimeout(5500);
 const errors=[];
 p.on('pageerror',e=>errors.push(e.message));
 const [url,pdf,mode,invalid]=process.argv.slice(2);
 const click=name=>p.getByRole('button',{name,exact:true}).click();
 await p.goto(url,{waitUntil:'networkidle'});
 const guide=p.getByRole('dialog',{name:'Welcome to Monthly Ledger'});
 if(mode==='welcome'){
   await guide.waitFor();
   await guide.getByRole('button',{name:'Import statements'}).click();
   await p.locator('#pdfFiles').setInputFiles(invalid);
   await click('Import selected');
   await p.waitForFunction(()=>document.querySelector('#importState')?.textContent.includes('0 transactions added'));
   assert.equal(await p.locator('#viewOverview').count(),0);
   await p.reload({waitUntil:'networkidle'});
   await guide.waitFor();
   await click('Skip');
   await guide.waitFor({state:'hidden'});
   await p.reload({waitUntil:'networkidle'});
   assert.equal(await guide.count(),0);
   await p.getByRole('link',{name:'Settings'}).click();
   await click('Welcome guide');
   await click('Try sample data');
   await p.waitForURL('**/sample');
   await p.locator('#exitSample').waitFor();
   await p.waitForFunction(()=>document.querySelector('#balanceKpi')?.textContent.includes('1,565.00'));
   assert.equal(await p.evaluate(()=>webEditor),false);
   await p.locator('#fxCode').selectOption('USD');
   await click('Exit sample');
   await p.locator('#emptyImport').waitFor();
   assert.equal(await p.locator('#fxCode').inputValue(),'AUD');
 }else{
   assert.equal(await guide.count(),0);
   await click('Import statements');
   await p.locator('#pdfFiles').setInputFiles(pdf);
   await click('Import selected');
   await p.waitForFunction(()=>document.querySelector('#importState')?.textContent.includes('4 transactions added'));
   assert.match(await p.innerText('#importState'),/1 account · 1 statement · 4 transactions/);
   await click('View Overview');
   await p.waitForFunction(()=>document.querySelector('#balanceKpi')?.textContent.includes('3,204.80'));
   await p.reload({waitUntil:'networkidle'});
   assert.equal(await guide.count(),0);
 }
 assert.deepEqual(errors,[]);
 console.log(mode,'passed');
 }finally{await browser.close()}
})().catch(error=>{console.error(error);process.exitCode=1;});
