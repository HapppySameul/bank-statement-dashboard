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
    await page.goto(process.argv[2]);
    const fill=async term=>{
      await page.click('#addLot');
      await page.fill('#lotSearch',term);
      await page.click('#lotMatches button');
      for(const [key,value] of Object.entries({broker:'Local broker',units:'2',amount:'20',date:'2025-03-01'}))
        await page.fill('#lotForm [name='+key+']',value);
      await page.click('#lotForm fieldset button:not([type])');
    };
    const save=async()=>{
      await page.waitForSelector('#saveLot');
      await Promise.all([page.waitForEvent('load'),page.click('#saveLot')]);
    };
    await tab('Data Input');
    await fill('Apple');
    await page.waitForSelector('#saveLot');
    assert.match(await page.innerText('#lotStatus'),/Quote unavailable · FX unavailable/);
    await page.click('#cancelLot');
    await page.reload();
    await tab('Data Input');
    await page.waitForSelector('#addLot:enabled');
    assert.equal(await page.locator('#lotList p').count(),0);
    await fill('Global Quality');
    await page.waitForSelector('#saveLot');
    assert.match(await page.innerText('#lotStatus'),/NAV 40.25 .*stale/);
    await save();
    await page.reload();
    await tab('Wealth');
    await page.waitForSelector('#positionList button');
    assert.equal(await page.locator('#positionList button').count(),1);
    assert.match(await page.innerText('#positionList'),/QLTY .*ASX/);
    assert.equal(await page.innerText('#knownWealth .big'),'AUD 80.50');
    await tab('Data Input');
    await fill('QLTY');
    await page.waitForFunction(()=>document.querySelector('#lotStatus').textContent.includes('already saved'));
    await page.click('#cancelLot');
    await fill('Apple');
    await save();
    await tab('Wealth');
    await page.waitForSelector('#positionList button');
    assert.match(await page.innerText('#positionList'),/Quote unavailable/);
    assert.equal(await page.innerText('#knownWealth .big'),'AUD 80.50');
    assert.deepEqual(errors,[]);
  } finally {await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
