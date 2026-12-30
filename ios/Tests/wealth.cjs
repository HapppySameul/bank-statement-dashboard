'use strict';
const assert=require('node:assert/strict');
const html=require('node:fs').readFileSync(__dirname+'/../../src/dashboard_template.html','utf8');
const {portfolioInsights,wealthHistory}=eval(html.slice(html.indexOf('function convertedCents'),html.indexOf('function drawWealth'))+'({portfolioInsights,wealthHistory})');
const series=[
  {identity:'bank',code:'AUD',points:[{day:'2025-01-31',value:-10}]},
  {identity:'broker',broker:true,code:'AUD',points:[{day:'2025-01-31',value:100}]},
  {identity:'broker',broker:true,code:'USD',points:[{day:'2025-02-28',value:100,audValue:150},{day:'2025-03-31',value:120}]}
];
const history=wealthHistory(series,null,'2025-04-01');
assert.deepEqual(history.map(p=>p.total),[9000,14000,-1000]);
assert.equal(history.at(-1).rows[1].value,120);
assert.equal(history.at(-1).broker,null);
const months=[{date:'2024-12-31',nav:100}];
for(let i=1;i<=12;i++) {
  const r=i%2?0.1:-0.05;
  months.push({date:new Date(Date.UTC(2025,i,0)).toISOString().slice(0,10),nav:100,flow:i%2?-10:5,
    QQQ:r/2,'S&P 500':r,assets:{a:r}});
}
const doc={as_of:'2025-12-31',fx:{aud_per_unit:{AUD:1}},accounts:[{currency:'AUD',account_value:100,
  cash:0,holdings:[{symbol:'A',series_id:'a',market_value:100}]}],analytics:{
  basis:'AUD total return · month-end flows',coverage:'all snapshot accounts',source:'Synthetic',risk_free:0,
  realised:10,unrealised_change:15,dividends:5,other:0,months}};
assert.equal(wealthHistory(series,doc,doc.as_of).at(-1).total,9000);
const get=()=>portfolioInsights(doc,10000);
const close=(x,y)=>assert.ok(Math.abs(x-y)<1e-9);
const m=get();
assert.equal(m.gain,3000);
assert.equal(m.flows,-3000);
assert.equal(m.attribution[2],5);
close(m.total,1.045**6-1);
close(m.annual,m.total);
close(m.backtest,m.total);
close(m.drawdown,-.05);
close(m.indices[0].beta,2);
close(m.indices[0].alpha,0);
close(m.vol,.075*12/Math.sqrt(11));
close(m.sharpe,.3/m.vol);
delete months[1].assets;
assert.equal(get().backtest,undefined);
delete months[2].QQQ;
assert.equal(get().indices.length,1);
delete doc.analytics.risk_free;
assert.equal(get().indices[0].alpha,undefined);
delete months[3].flow;
assert.ok(get().error);
console.log('Signed balances, source replacement, missing FX, flows, performance and risk passed');

const {manualPositions,securityGroups,allocationRows}=eval(html.slice(html.indexOf('function convertedCents'),html.indexOf('function drawWealth'))+'({manualPositions,securityGroups,allocationRows})');
const lot={symbol:'QLTY',broker:'One',currency:'AUD',exchange:'ASX',units:1.5,cost:30,price:35.25,
  asOf:'2026-02-02',date:'2026-02-01',audRate:1,id:'1'};
assert.throws(()=>manualPositions([lot,lot]),/Duplicate/);
const positions=manualPositions([lot,{...lot,id:'2',broker:'Two',symbol:'QLTY.AX',exchange:'XASX'},
  {...lot,id:'3',currency:'EUR',exchange:'XETRA',audRate:undefined},
  {...lot,id:'4',price:undefined,asOf:undefined,symbol:'VOO',exchange:'ARCA',currency:'USD'}]);
assert.deepEqual(positions.map(r=>r.cents),[5288,5288,null,null]);
assert.equal(positions[3].native,null);
const groups=securityGroups(positions);
assert.equal(groups.length,3);
assert.equal(groups[0].units,3);
assert.equal(groups[0].cents,10576);
assert.deepEqual(groups[0].lots.map(l=>l.broker),['One','Two']);
const h={symbol:'VOO',exchange:'NYSE ARCA',quote_currency:'USD',market_value:10,quantity:1};
const a={broker:'One',currency:'USD',holdings:[h]};
const snapshot={accounts:[a,{...a,broker:'Two',holdings:[{...h,exchange:'ARCX'}]}],fx:{aud_per_unit:{USD:1.5}}};
assert.equal(securityGroups(allocationRows(snapshot,[lot]))[0].cents,3000);
assert.equal(securityGroups([{...positions[0]},{...positions[0],quote:'USD'}]).length,2);
console.log('Listing aliases, broker lots, source replacement and missing valuations passed');
const conflict=securityGroups(allocationRows({...snapshot,accounts:[{...a,holdings:[h,{...h,exchange:'ARCA'}]}]},[]))[0];
assert.equal(conflict.ambiguous,true);
assert.equal(conflict.cents,null);
assert.equal(conflict.lots.length,2);
