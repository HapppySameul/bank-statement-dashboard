const assert=require('node:assert/strict');
const {chromium}=require('playwright');
(async()=>{
 const browser=await chromium.launch(process.env.CI ? {} : {channel:'chrome'});
 try {
  const p=await browser.newPage({viewport:{width:1280,height:920}});
  p.setDefaultTimeout(5000);
  const errors=[];
  p.on('pageerror',e=>{errors.push(e);console.log(e.message)});
  p.on('request',r=>assert(['127.0.0.1',''].includes(new URL(r.url()).hostname)));
  const click=s=>p.locator(s).first().click();
  const wait=s=>p.waitForSelector(s);
  const url=process.argv[2];
  await p.goto(process.argv[3]);
  assert.match(await p.innerText('#editMode'),/Read-only/);
  assert.equal(await p.locator('.transaction-category:enabled').count(),0);
  const staticPage=await browser.newPage({viewport:{width:390,height:844},isMobile:true,hasTouch:true});
  const requests=[];
  await staticPage.route('**/*',route=>{
    requests.push(route.request().url());
    if (route.request().url()==='https://snapshot.invalid/') return route.fulfill({
      path:require('node:url').fileURLToPath(process.argv[3]),contentType:'text/html'});
    return route.abort();
  });
  await staticPage.goto('https://snapshot.invalid/');
  assert.match(await staticPage.innerText('#editMode'),/Read-only/);
  assert.equal(await staticPage.locator('.transaction-category:enabled').count(),0);
  assert.equal(await staticPage.locator('.manualRound').count(),0);
  assert.equal(await staticPage.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
  assert.deepEqual(requests,['https://snapshot.invalid/']);
  // Exercise the actual phone-sized filter controls and the shared activity projection.
  const phone=staticPage;
  const choose=async(id,names)=>{
    await phone.locator('#'+id).tap();
    const dialog=phone.getByRole('dialog',{name:id==='accountFilter'?'Accounts':'Categories'});
    await dialog.getByText(names?'Clear all':'Select all').tap();
    for(const name of names||[]) await dialog.getByRole('checkbox',{name,exact:true}).check();
    await dialog.getByText('Apply').tap();
  };
  await phone.locator('#filtersToggle').tap();
  const [first,second]=await phone.evaluate(()=>accounts);
  await choose('accountFilter',[second]);
  assert.equal(await phone.evaluate(()=>currentRows.length),0);
  await choose('accountFilter',[first]);
  const close=await phone.innerText('#balanceKpi');
  await choose('categoryFilter',[]);
  assert.equal(await phone.evaluate(()=>currentRows.length),0);
  assert.equal(await phone.innerText('#balanceKpi'),close);
  await choose('categoryFilter',['Income','Uncategorised']);
  assert.deepEqual(await phone.evaluate(()=>[currentRows.length,totals(currentRows).net]),[4,-20]);
  assert.equal(await phone.innerText('#balanceKpi'),close);
  assert.equal(await phone.isVisible('#rateGauge'),false);
  assert.equal(await phone.innerText('#netKpiButton span'),'Filtered net');
  await choose('categoryFilter',null);
  await choose('accountFilter',null);
  await phone.locator('#filtersToggle').tap();
  // This disposable page exercises the real chart and touch handlers. The final five
  // months have recorded entries from one bank after another bank stops reporting.
  await staticPage.evaluate(()=>{
    const range={start:'2025-07-29',end:'2026-12-29'};
    byId('startDate').value=range.start;
    byId('endDate').value=range.end;
    for(const [i,name] of accounts.entries()) verifiedPeriods.set(name,[{
      statement_start:range.start,statement_end:i?'2026-07-31':range.end
    }]);
    const rows=[];
    for(let m=7;m<=12;m++) {
      const month='2026-'+String(m).padStart(2,'0');
      rows.push({month,date:month+'-10',flow:'income',credit:100,debit:0},
        {month,date:month+'-10',flow:'expense',credit:0,debit:m*10,category:'Test',merchant:'Demo'});
    }
    rows.forEach(r=>recordedRows.add(r));
    currentRows=rows;
    renderKpis(rows,null,range,null);
    renderCharts(rows,range);
  });
  assert.equal(await staticPage.innerText('#netKpiButton span'),'Recorded net');
  assert.match(await staticPage.innerText('#netDelta'),/Partial.*savings unavailable/);
  assert.equal(await staticPage.innerText('#netKpi'),await staticPage.evaluate(()=>currency.format(flowPoints.reduce((n,p)=>n+p.net,0))));
  await staticPage.locator('#netKpiButton').tap();
  assert.match(await staticPage.innerText('#sheetSubtitle'),/Savings unavailable/);
  assert.ok((await staticPage.innerText('#sheetStats')).includes(await staticPage.innerText('#netKpi')));
  await staticPage.locator('#sheetClose').tap();
  const surface=staticPage.locator('#cashflowSurface');
  await surface.scrollIntoViewIfNeeded();
  const targets=await staticPage.evaluate(()=>{
    const axis=cashflow._fullLayout.xaxis;
    return cashflow.data[0].x.slice(-6).map(m=>({
      x:axis.d2p(m)+axis._offset+cashflow.getBoundingClientRect().left-surface.getBoundingClientRect().left,
      title:fmtMonth(m)
    }));
  });
  assert.equal(targets.length,6);
  for(const [i,{x,title}] of targets.entries()) {
    await surface.tap({position:{x,y:60}});
    const lines=(await staticPage.locator('#flowPreview').textContent()).split('\n');
    assert.equal(lines[0],title+(i?' · Partial':''));
    assert.equal(lines[3],(i?'Recorded net  ':'Net savings  ')+await staticPage.evaluate(n=>currency.format(n),30-i*10));
  }
  // Signed refunds in a separate category must reduce both the chart and total.
  await phone.evaluate(()=>{
    const rows=[{flow:'expense',category:'Food',debit:50},{flow:'refund',category:'Transport',credit:10}]
      .map(r=>({...r,month:'2026-07',date:'2026-07-10',merchant:'Sample',account:accounts[0]}));
    rows.forEach(r=>recordedRows.add(r));
    rows.push({...rows[0], debit:900, category:"Excluded duplicate"});
    renderCharts(rows,currentRange());
    renderOverviewCards(rows,null,{items:[],fixedTotal:0},currentRange());
  });
  assert.deepEqual(await phone.evaluate(()=>byId('categoryChart').data[0].x),[-10,50]);
  assert.equal(await phone.textContent('#costTotal'),await phone.evaluate(()=>currency.format(40)));
  await staticPage.close();
  const tab=name=>click('.nav a[aria-label="'+name+'"]');
  await p.goto(url);
  assert.deepEqual(await p.locator('.nav a').evaluateAll(links=>links.map(a=>a.ariaLabel)),
    ['Overview','Wealth','Accounts','Data Input','Review','Settings']);
  assert.equal(await p.locator('link[rel=icon]').count(),1);
  for(const width of [320,390,768,1280]) {
    await p.setViewportSize({width,height:840});
    for(const name of ['Wealth','Accounts','Data Input','Settings','Review','Overview']) {
      await tab(name);
      await p.waitForFunction(name=>document.querySelector('.nav a.active')?.ariaLabel===name,name);
      assert.equal(await p.locator('#pageBack').isVisible(),false,name+' root has no Back');
      if(name==='Wealth') {
        assert.equal(await p.innerText('#knownWealth > .big'),'AUD 180.00');
        assert.equal(await p.locator('#knownWealth > .wealthRow').filter({hasText:'Same-day balances · 2026-09-30'}).locator('strong').innerText(),'AUD 100.00');
        assert.equal(await p.locator('#wealthRange').count(),1);
        assert.equal(await p.locator('#timeframePreset').isVisible(),false);
        await click('#filtersToggle');
        assert.equal(await p.locator('#wealthPortfolio').isVisible(),true);
        assert.equal(await p.locator('#categoryFilter').isVisible(),false);
        await p.selectOption('#wealthPortfolio','bank');
        await p.fill('#wealthCutoff','2026-01-31');
        await p.dispatchEvent('#wealthCutoff','change');
        assert.match(await p.innerText('#wealthScope'),/Bank accounts.*2026-01-31/);
        assert.equal(await p.locator('#wealthBroker').isDisabled(),true);
        await click('#wealthReset');
        assert.equal(await p.locator('#wealthCutoff').inputValue(),'');
        assert.equal(await p.locator('#wealthScope').isVisible(),false);
        await click('#filtersToggle');
      }
      await p.evaluate(()=>Promise.all(sections[visits[position].index].getAnimations().map(a=>a.finished)));
      assert.equal(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true,name+' at '+width);
      if(name==='Overview' && width<=390) {
        assert(await p.evaluate(()=>{
          const bounds=selector=>document.querySelector(selector).getBoundingClientRect();
          const gap=bounds('#spending').top-bounds('.accounts-card').bottom;
          return gap>=0 && gap<32 && bounds('#spending').bottom<=bounds('.grid-2-3').top;
        }),'Spending directly follows My accounts');
      }
      if(width===390) await p.screenshot({path:process.argv[4]+'/'+name+'.png'});
    }
  }
  await p.keyboard.press('ArrowRight');
  await wait('#net-worth.current');
  assert.equal(await p.locator('#pageBack').isVisible(),false);
  await p.keyboard.press('ArrowLeft');
  await wait('#overview.current');
  assert.equal(await p.locator('#pageBack').isVisible(),false);
  await tab('Review');
  await wait('.aiRound');
  await p.evaluate(()=>transactions.forEach(row=>row.merchant='Unknown'));
  await click('.aiRound');
  assert.equal(await p.locator('#copyBatch').count(),0);
  await p.locator('#roundBody summary').first().click();
  await click('[data-local]');
  await click('#manualAI');
  assert.match(await p.innerText('#manualAdvice'),/No imported recommendation/);
  assert.equal(await p.locator('#openResearch').count(),0);
  await click('#pauseRound');
  await p.evaluate(names=>{
    const base=transactions[0];
    names.forEach((merchant,i)=>transactions.push({...base,merchant,merchant_key:merchant,
      transaction_id:'synthetic-'+i,abn:''}));
    names.slice(0,5).forEach((merchant,i)=>transactions.push({...base,merchant,merchant_key:merchant,
      transaction_id:'repeat-'+i,abn:''}));
  },[
    "13cabs",
    "7-Eleven",
    "7-Eleven Fuel",
    "AAMI Insurance",
    "AGL Energy",
    "ALDI",
    "Accor Hotels",
    "Adobe Creative Cloud",
    "Agoda",
    "Air New Zealand",
    "AirAsia",
    "Airbnb",
    "Aldi",
    "Allianz Insurance",
    "Amazon",
    "Amazon AU",
    "Amazon Prime",
    "Amcal",
    "Ampol",
    "Anaconda Stores",
    "Anytime Fitness",
    "Apple Music",
    "Audible",
    "Aussie Broadband",
    "Australia Post",
    "Avis Car Rental",
    "Avis Rent A Car",
    "BP Connect",
    "BWS",
    "Bakers Delight",
    "Big W",
    "Bonds Outlet",
    "Booking.com",
    "Boost Juice",
    "Breadtop",
    "Budget Rent A Car",
    "Bunnings",
    "Bunnings Warehouse",
    "Bupa",
    "Caltex",
    "Cathay Pacific",
    "Chatime",
    "Chemist Warehouse",
    "China Bar",
    "Coffee Club"
]);
  await click('.aiRound');
  const large=JSON.parse((await p.inputValue('#promptBatch')).split('\n').at(-1));
  assert.equal(large.businesses.length,45);
  const repeated=large.businesses.filter(b=>['13cabs','7-Eleven','7-Eleven Fuel','AAMI Insurance','AGL Energy'].includes(b.name));
  const singles=large.businesses.filter(b=>!repeated.includes(b));
  const unsafe={version:1,batch:large.batch,results:[{id:singles[0].id,category:'Groceries',
    confidence:'high',mixed:false,explanation:'Synthetic',sources:['https://x.local','https://user@example.org','https://example.org:443']}]};
  await p.fill('#replyBatch',JSON.stringify(unsafe)); await click('#validateBatch');
  assert.match(await p.innerText('#answers'),/Removed 3 unusable/);
  assert.doesNotMatch(await p.innerText('#answers'),/https:/);
  assert.equal(await p.isEnabled('#includeSingles'),false);
  assert.equal(await p.isEnabled('#saveBatch'),false);
  const more={version:1,batch:large.batch,results:[...singles.slice(1,6),...repeated,...singles.slice(6,11)]
    .map(({id},i)=>({id,category:'Shopping',confidence:i<9?'high':'low',mixed:i>=9,
      explanation:'Fixture',sources:['https://example.org']}))};
  await p.fill('#replyBatch',JSON.stringify(more)); await click('#validateBatch');
  assert.equal(await p.locator('#answers article').count(),16);
  assert.match(await p.innerText('#reviewCounts'),/5 eligible · 11 held/);
  assert.match(await p.innerText('#answers'),/Repeated merchant/);
  assert.match(await p.innerText('#answers'),/Mixed use/);
  assert.equal(await p.locator('#answers article').filter({hasText:'Mixed use'}).locator('[data-single]').count(),2);
  await click('#includeSingles');
  assert.equal(await p.locator('[data-include]:checked').count(),5);
  await click('#pauseRound'); await click('.aiRound');
  const rest=JSON.parse((await p.inputValue('#promptBatch')).split('\n').at(-1));
  assert.equal(rest.batch,large.batch);
  assert.equal(rest.businesses.length,29);
  assert(!rest.businesses.some(b=>[...unsafe.results,...more.results].some(r=>r.id===b.id)));
  await p.fill('#replyBatch',JSON.stringify(more)); await click('#validateBatch');
  assert.equal(await p.locator('#answers article').count(),16);
  await p.reload();
  await wait('.manualRound');
  await tab('Overview');
  const snapshot=()=>p.evaluate(()=>JSON.stringify([transactions.map(r=>[r.transaction_id,r.debit,r.credit,r.signed_amount]).sort(),statements]));
  const original=await snapshot();
  await tab('Settings');
  await p.selectOption('#settingsCurrency','USD');
  assert.equal(await p.evaluate(()=>displayCurrency),'USD');
  assert.equal(await snapshot(),original);
  await p.reload();
  await tab('Overview');
  assert.equal(await p.inputValue('#fxCode'),'USD');
  await p.selectOption('#fxCode','AUD');
  await tab('Settings');
  assert.equal(await p.inputValue('#settingsCurrency'),'AUD');
  await tab('Overview');
  const options=await p.locator('#fxCode option').allTextContents();
  assert.equal(options.length,16);
  for(const code of [...options,'AUD']) {
    await p.selectOption('#fxCode',code);
    assert.equal(await snapshot(),original);
    assert.equal(await p.evaluate(()=>displayCurrency),code);
  }
  assert.deepEqual(await p.evaluate(()=>{
    const check=rows=>statementCoverage(rows,'2026-10-01');
    const a=statements.slice(0,2),b=statements.slice(2);
    return [check(a).gaps,check(b).warnings,check([...b,b[0]]).items.length,
      check([b[0],{...b[1],statement_start:'2026-03-29'}]).warnings.length,
      document.querySelectorAll('#coverageAlerts .alert').length];
  }),[[['2026-02-01','2026-02-28']],[],3,1,2]);
  // Only January has transactions. The full statement axis now extends to September.
  await p.locator('#cashflowSurface').dblclick({position:{x:12,y:40}});
  await wait('#sheet.open');
  await click('#sheetTransactions');
  await p.selectOption('#fxCode','JPY');
  await p.goBack();
  await wait('#sheet.open');
  await click('#sheetBack');
  await wait('#overview');
  await p.selectOption('#fxCode','AUD');
  await tab('Review');
  await click('.manualRound');
  // Observe real decoded buffers while retaining Web Audio playback.
  await p.evaluate(()=>{
    window.played=[];
    const start=AudioBufferSourceNode.prototype.start;
    AudioBufferSourceNode.prototype.start=function(...args) {
      window.played.push(Math.round(this.buffer.duration*1000));
      return start.apply(this,args);
    };
  });
  for(const muted of [false,true,false]) {
    if(muted) await click('#soundRound');
    await click('[data-choice]');
    await wait('#undoRound:enabled');
    await click('#undoRound');
    await wait('#undoRound:disabled');
    if(muted) await click('#soundRound');
  }
  assert.match(await p.innerText('#scope option:first-child'),/^View transaction$/);
  await p.selectOption('#scope','0');
  await click('[data-choice]');
  await wait('#undoRound:enabled');
  await click('#results');
  assert.equal(await p.innerText('.hero-recap strong'),'1');
  assert.match(await p.innerText('.hero-recap b'),/AUD.*5.00/);
  await click('#homeRound');
  await wait('#overview');
  await tab('Review');
  await click('.manualRound');
  await click('#undoRound');
  await wait('#undoRound:disabled');
  await click('#results');
  assert.equal(await p.innerText('.hero-recap strong'),'0');
  await click('#again');
  await click('#skip');
  assert.deepEqual(await p.evaluate(()=>window.played),[680,680,680,1500]);
  await click('#pauseRound');
  await p.reload();
  await click('.manualRound');
  assert.doesNotMatch(await p.innerText('#roundBody'),/Shop Alpha/);
  await click('#results'); await click('#again');
  await click('[data-choice]');
  await wait('#undoRound:enabled');
  await click('#pauseRound');
  await p.reload(); await wait('.manualRound');
  assert.equal(await p.evaluate(()=>transactions.filter(r=>r.review_status==='reviewed').length),2);
  assert.equal(await snapshot(),original);
  await p.setViewportSize({width:375,height:780});
  await click('.aiRound');
  await click('#backManual');
  await click('#manualAI');
  assert.match(await p.innerText('#manualAdvice'),/separate Codex task/);
  await click('#openResearch');
  assert.equal(await p.locator('.publicName').count(),0);
  assert.equal(await p.isEnabled('#copyBatch'),true);
  await click('#copyBatch');
  const prompt=await p.inputValue('#promptBatch');
  assert.doesNotMatch(prompt,/Private reference|Shop Alpha|2026-01|t[0123]"/);
  const batch=JSON.parse(prompt.split('\n').at(-1));
  assert.deepEqual(batch.businesses.map(b=>b.name).sort(),["Coles","Woolworths"]);
  const reply={version:1,batch:batch.batch,results:batch.businesses.map(({id})=>({id,category:'Groceries',confidence:'high',mixed:false,explanation:'Synthetic',sources:['https://example.org']}))};
  await p.fill('#replyBatch',JSON.stringify({...reply,batch:'wrong'})); await click('#validateBatch');
  assert.equal(await p.locator('#saveBatch').count(),0);
  for (const malformed of [
    JSON.stringify(reply).replace('["https://example.org"]','[1]'),
    JSON.stringify(reply).replace('"version":1','"version":1,"version":1'),
    JSON.stringify({...reply,results:[reply.results[0],reply.results[0]]}),
    JSON.stringify(reply).replace('Groceries','Private category'),
    JSON.stringify(reply).replace('Groceries','Dining &amp;amp; Takeaway'),
    JSON.stringify(reply).replace('"version"', '“version"'),
    'No results here', JSON.stringify([reply]), '['+JSON.stringify(reply), JSON.stringify(reply)+'}',
    'Results '+JSON.stringify(reply).slice(0,-1),
    JSON.stringify({wrapper:reply}),
    JSON.stringify(reply)+' revised '+JSON.stringify(reply).replace('Groceries','Travel')
  ]) {
    await p.fill('#replyBatch',malformed); await click('#validateBatch');
    assert.equal(await p.locator('#saveBatch').count(),0);
  }
  for(const result of reply.results) {
    let text=JSON.stringify({...reply,results:[result]});
    if(result===reply.results[0]) {
      const fence=String.fromCharCode(96).repeat(3);
      text=fence+'json\n'+text.replace('https://example.org','[Menu](https://example.org)').replace('Groceries','Dining &amp; Takeaway').replace(/"([^"]*)"/g,'“$1”')+'\n'+fence;
    } else text=text.replace('https://example.org','<https://example.org>').replace('Synthetic','A “quoted” description } {');
    const ticks=String.fromCharCode(96).repeat(3);
    text='[Example](url) {"sample":1,}\n'+ticks+'json\n{"unused":"}"}\n'+ticks+'\nHere is the reply\n'+text+'\nPlease review.';
    await p.fill('#replyBatch',text); await click('#validateBatch');
  }
  assert.equal(await p.locator('[data-label]').first().innerText(),'Dining & Takeaway');
  assert.match(await p.innerText('#answers'),/A “quoted” description } {/);
  assert.equal(await p.isEnabled('#saveBatch'),false);
  await click('#includeSingles');
  assert.equal(await p.locator('[data-include]:checked').count(),2);
  await p.locator('[data-include]').first().uncheck();
  await click('#includeSingles');
  assert.equal(await p.locator('[data-include]:checked').count(),1);
  await p.locator('[data-include]').first().check();
  await p.locator('[data-edit]').first().selectOption('Travel');
  assert.equal(await p.locator('[data-label]').first().innerText(),'Travel');
  await click('#saveBatch'); await wait('#undoRound:enabled');
  assert.match(await p.innerText('#reviewCounts'),/2 groups applied \(2 payments\)/);
  assert.equal(await p.locator('#copyBatch').count(),0);
  await click('#undoRound'); await wait('#undoRound:disabled');
  await click('#backManual');
  await click('#manualAI');
  assert.match(await p.innerText('#manualAdvice'),/high confidence/);
  await click('#useAdvice'); await wait('#undoRound:enabled');
  await click('#undoRound'); await wait('#undoRound:disabled');
  await p.waitForFunction(()=>{const d=document.querySelector("#round");return d.scrollWidth<=d.clientWidth},null,{timeout:3000});
  assert.equal(await p.evaluate(()=>document.querySelector('#round').scrollWidth<=document.querySelector('#round').clientWidth),true);
  await click('#pauseRound');
  await p.reload(); await wait('.manualRound');
  assert.equal(await snapshot(),original);
  assert.equal(await p.evaluate(()=>transactions.filter(r=>r.review_status==='review').length),2);
  assert.equal(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
  await click('.aiRound');
  assert.equal(await p.locator('#answers article').count(),2);
  assert.equal(await p.locator('#copyBatch').count(),0);
  assert.equal(await p.isEnabled('#saveBatch'),false);
  await click('#pauseRound');
  await tab('Overview');
  await click('#reviewKpiButton');
  await p.locator('.review-expense').first().check();
  await p.selectOption('#selectedCategory',{label:'Travel'});
  await click('#saveSelection');
  await wait('#saveStatus.ok');
  await p.reload();
  await p.waitForFunction(()=>webEditor);
  assert.equal(await p.evaluate(()=>transactions.filter(r=>r.category==='Travel').length),1);
  assert.equal(await snapshot(),original);
  await tab('Data Input');
  await p.setInputFiles('#pdfFiles',process.argv[4]+'/test.pdf');
  await click('#importSelected');
  await p.waitForFunction(()=>document.querySelector('#importState')?.textContent.includes('1 transactions added'));
  await p.setInputFiles('#pdfFolder',process.argv[4],{timeout:30000});
  await p.waitForFunction(()=>document.querySelector('#importState')?.textContent.includes('1 selected'));
  await click('#importSelected');
  await p.waitForFunction(()=>document.querySelector('#importState')?.textContent.includes('0 transactions added'));
  assert.equal(await p.evaluate(()=>transactions.length),5);
  assert.deepEqual(errors,[]);
  console.log('Browser checks passed');
 } finally { await browser.close(); }
})().catch(e=>{console.error(e);process.exitCode=1});
