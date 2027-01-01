const assert = require('node:assert/strict');
const {chromium} = require('playwright');
(async () => {
  const browser = await chromium.launch(process.env.CI ? {} : {channel:'chrome'});
  try {
    const page = await browser.newPage({viewport:{width:390,height:844}});
    page.setDefaultTimeout(6000);
    const errors = [];
    page.on('pageerror', e=>errors.push(e.message));
    const tab = label => page.click('.nav a[aria-label="'+label+'"]');
    const file = {name:'positions.csv',mimeType:'text/csv',buffer:Buffer.from(process.argv[3])};
    const preview = async () => {
      await page.setInputFiles('#positionsFile', file);
      await page.waitForSelector('#confirmPositions');
      assert.match(await page.innerText('#positionsStatus'), /Cash USD 10.00 · Total USD 90.50/);
      assert.match(await page.innerText('#positionsPreview'), /VOO · 2 × 40.25 = USD 80.50/);
    };
    await page.goto(process.argv[2]);
    await tab('Data Input');
    await preview();
    await page.click('#cancelPositions');
    assert.match(await page.innerText('#positionsStatus'),/Nothing saved/);
    await page.reload();
    assert.equal(await page.locator('#investmentStatementBody tr').count(),0);
    await tab('Data Input');
    await preview();
    await page.evaluate(()=>{
      const write=Storage.prototype.setItem;
      Storage.prototype.setItem=function(key,value) {
        if(key==='ledgerImportResult') throw new Error('Storage unavailable');
        return write.call(this,key,value);
      };
    });
    let blocked;
    await page.route('**/api/positions/confirm', async route=>{
      blocked=await page.locator('#pickFiles').evaluate(button=>!!button.closest('[inert]'));
      await route.continue();
    });
    await Promise.all([page.waitForEvent('load'),page.click('#confirmPositions')]);
    assert.equal(blocked,true);
    await page.reload();
    await tab('Wealth');
    await page.waitForSelector('#investmentStatementBody tr');
    assert.equal(await page.locator('#investmentStatementBody tr').count(),1);
    assert.match(await page.innerText('#investmentStatementBody'), /USD 90\.50/);
    assert.match(await page.innerText('#knownBreakdown'), /USD 90\.5 · FX missing/);
    assert.equal(await page.innerText('#knownWealth .big'),'—');
    await tab('Data Input');
    await page.setInputFiles('#positionsFile', file);
    await page.waitForFunction(()=>document.querySelector('#positionsStatus').textContent.includes('already imported'));
    assert.deepEqual(errors,[]);
    console.log('Broker CSV browser checks passed');
  } finally { await browser.close(); }
})().catch(e=>{console.error(e);process.exitCode=1;});
