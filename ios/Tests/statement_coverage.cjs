"use strict";
// Run the dashboard's shipped functions against synthetic periods and rows.
const assert = require('node:assert/strict');
const html = require('node:fs').readFileSync(__dirname+'/../../src/dashboard_template.html','utf8');
function block(start,end) {
    const a=html.indexOf(start), b=html.indexOf(end,a);
    assert(a>=0 && b>a);
    return html.slice(a,b);
}
const nativeDashboard=true, selection=null, byId=()=>({value:''});
const TRANSFER_KINDS=new Set(['outgoing_transfer','incoming_transfer']);
const fmtDay=x=>x, transactions=[];
const {statementCoverage:coverage,flowOf,filteredRows,totals}=eval(
    block('function addSource','const sum =')+block('const localDate =','const fmtMonth')+
    block('function statementCoverage','function renderAccounts')+
    block('function flowOf','const spendRows')+block('function filteredRows','function selectedStatements')+
    block('function totals(rows)','function renderKpis')+'({statementCoverage,flowOf,filteredRows,totals})');
const row=(statement_start,statement_end)=>({statement_start,statement_end,reconciled:true});
const a=row('2026-06-29','2026-07-29'), b=row('2026-08-28','2026-09-29');
const bridge=row('2026-07-29','2026-08-28');
assert.deepEqual(coverage([b,a]).gaps,[['2026-07-30','2026-08-27']]);
assert.equal(coverage([a,b,bridge,bridge]).ok,3);
assert.match(coverage([a,b,bridge],'2026-10-05').warnings[0],/overlap/);
assert.equal(coverage([a,b,bridge].map(r=>({...r,opening_balance:1,closing_balance:1,transaction_count:0})),'2026-10-05').warnings.length,0);
assert.equal(coverage([a,{...a,reconciled:false}]).ok,0);
assert.equal(coverage([{...a,closing_balance:2},{...a,closing_balance:3}]).ok,0);
for (const values of [[2,3],[3,2]]) {
    const conflict=coverage(values.map(closing_balance=>({...a,closing_balance})));
    assert.equal(conflict.items[0].closing_balance,undefined);
    assert.match(conflict.warnings[0],/Conflicting copies/);
}
const nested=coverage([row('2026-01-01','2026-12-31'),b,a]);
assert.equal(nested.end,'2026-12-31');
assert.equal(nested.gaps.length,0);
assert.match(nested.warnings[0],/overlap/);
const life={...a,account_opened:'2026-06-01',account_closed:'2026-08-01'};
assert.deepEqual(coverage([life],'2026-09-01').gaps,[['2026-06-01','2026-06-28'],['2026-07-30','2026-08-01']]);
assert.equal(coverage([life],'2026-08-05').gaps.length,1);
assert.match(coverage([a]).edges,/unknown/);
const q=[row('2026-01-01','2026-03-31'),row('2026-04-01','2026-06-30'),row('2026-07-01','2026-09-30')];
assert.equal(coverage(q,'2027-01-03').warnings.length,0);
assert.match(coverage(q,'2027-02-01').warnings[0],/newer/);
assert.equal(coverage([...q,row('2026-10-01','2026-10-08')],'2027-06-10').warnings.length,0);
for(const [date,kind,debit,credit,category,category_source] of [
 ['07-31','expense',200],['08-01','expense',50],['08-31','expense',20],['09-01','expense',500],
 ['08-02','refund',0,5],['08-04','outgoing_transfer',500],['08-05','unknown',70,0,'Uncategorised'],
 ['08-07','expense',30,0,'Transfers','dashboard_manual'],['08-08','outgoing_transfer',10,0,'Rent','dashboard_manual']
]) {
    const r={date:'2026-'+date,kind,debit,credit,category,category_source};
    transactions.push({...r,flow:flowOf(r)});
}
assert.equal(totals(filteredRows({start:'2026-08-01',end:'2026-08-31'})).spend,75);
console.log('Statement coverage and August aggregation passed');

// Exercise reminder navigation and the PDF-picker bridge without opening Files.
{
    const nodes={}, actions=[];
    const byId=id=>nodes[id]??={value:'',firstElementChild:{},querySelectorAll:()=>[],
        prepend(button){this.button=button;}};
    const window={canImportStatements:true}, document={createElement:()=>({})};
    const nativeDashboard={postMessage:message=>actions.push(message)};
    const netWorth={}, accountColor=()=>'', esc=String, integer={format:String};
    const moneyCell=String, displayCurrency='EUR';
    const moneyFormat=(code,extra)=>new Intl.NumberFormat('en-AU',{style:'currency',currency:code,...extra});
    const currency={format:n=>'€'+(n*2).toFixed(2)};
    let selectedStatements=()=>[a,b].map(x=>({...x,account:'Bank',coverage_id:0}))
        .concat({...bridge,account:'Bank',coverage_id:1});
    const statementCoverage=coverage;
    const render=eval(block('function bankAUD','function observedFlow')+block('function closingCurrency','function renderQuality')+'renderAccounts');
    render({start:'2026-08-01',end:'2026-08-31'});
    assert.match(nodes.coverageAlerts.innerHTML,/2026-07-30 – 2026-08-27/);
    assert.equal(nodes.coverageReminder.hidden,false);
    assert.equal(actions.length,0);
    nodes.coverageAlerts.button.onclick();
    assert.deepEqual(actions,[{action:'importStatements'}]);
    const cards=(rows,brokers=[])=>{
        selectedStatements=()=>rows.map(x=>({account:'Bank',account_currency:'AUD',...x}));
        netWorth.investmentStatements=brokers;
        render({start:'2026-01-01',end:'2026-12-31'});
        return nodes.coverageAlerts.innerHTML.replaceAll('\u00a0',' ');
    };
    const first={...a,closing_balance:20}, next={...bridge,closing_balance:30};
    assert.match(cards([]),/No statement balances/);
    assert.match(cards([first,next,next]),/2 statement closes/);
    assert.match(cards([first,next]),/€60.00/);
    assert.match(cards([first,next]),/AUD 30.00/);
    assert.doesNotMatch(cards([first,{...b,closing_balance:35}]),/<svg/);
    assert.doesNotMatch(cards([first,{...next,account_currency:'USD'}]),/<svg/);
    assert.match(cards([{...first,account_currency:'USD',closing_balance:0}]),/USD 0.00/);
    assert.match(cards([first,{...first,closing_balance:25}]),/<strong>Unknown/);
    assert.match(cards([{...first,account_opened:'2026-05-01'}]),/<b style=/);
    assert.match(cards([{...first,reconciled:false}]),/background:var\(--warn/);
    assert.match(cards([first,{...next,reconciled:false}]),/Last reconciled · 2026-07-29/);
    const broker={...a,account_label:'Bank',currency:'USD',closing_value:500};
    const both=cards([first],[broker]);
    assert.equal(both.match(/<article/g).length,2);
    assert.match(both,/USD 500.00/);
    assert.match(cards([],[{...broker,currency:null}]),/<strong>Unknown/);
    console.log('Account isolation, reminder and import action passed');
}

{
  const currentRange=()=>({}), firstDate='2026-07-01', lastDate='2026-08-31';
  const accounts=['A','B'], transactions=[];
  const statements=[{...row('2026-07-01','2026-07-31'),account:'A'},
    {...row('2026-08-01','2026-08-31'),account:'B'}].map(r=>({...r,currency:'AUD',opening_balance:5,closing_balance:5}));
  const report=eval(block('function addSource','const fmtMonth')+
    block('function statementCoverage','function renderAccounts')+
    block('const selectedBanks','function deltaText')+'({balanceAt,totalBalanceAt,monthCoverage})');
  assert.equal(report.balanceAt('A','2026-07-31'),5);
  assert.equal(report.balanceAt('A','2026-08-31'),null);
  for(const month of ['2026-07','2026-08']) {
    assert.equal(report.totalBalanceAt(accounts,month+'-31'),null);
    assert.equal(report.monthCoverage(month),'Partial');
  }
  assert.equal(report.monthCoverage('2026-09'),'Unobserved');
}

{
  const accounts=['A','B'], currentRange=()=>({});
  const period=(account,start,end)=>({...row(start,end),account,account_id:account,bank:'Example',
    account_label:account,balance_difference:0,opening_balance:5,closing_balance:15,transaction_count:1});
  const statements=[period('A','2026-07-01','2026-07-31'),period('B','2026-08-01','2026-08-31'),
    period('A','2026-09-01','2026-09-30'),period('A','2026-09-10','2026-10-09')];
  const transactions=statements.map(s=>({...s,date:s.statement_start.slice(0,7)+'-15',raw_description:'Test',signed_amount:10,credit:10,debit:0,flow:'income',month:s.statement_start.slice(0,7)}));
  const api=eval(block('function addSource','const fmtMonth')+
    block('function statementCoverage','function renderAccounts')+
    block('const selectedBanks','function deltaText')+'({balanceAt,totalBalanceAt,monthCoverage,recordedRows,observedFlow,bankAUD})');
  assert.equal(api.balanceAt('A','2026-07-31'),15);
  assert.equal(api.balanceAt('A','2026-08-31'),null);
  assert.equal(api.balanceAt('B','2026-08-31'),15);
  assert.equal(api.totalBalanceAt(accounts,'2026-08-31'),null);
  assert.equal(api.monthCoverage('2026-08'),'Partial');
  assert.equal(api.observedFlow({'2026-08':10},'2026-08',false),10);
  assert.equal(api.observedFlow({},'2026-08',false),null);
  assert.equal(api.observedFlow({},'2026-08',true),0);
  assert.equal(api.recordedRows.size,2);
  const rows=transactions, months=['2026-07','2026-08','2026-09'];
  const t={}, lime='', orange='', plotConfig={}, stripes=()=>{}, baseLayout=()=>{}, resetCashflowPreview=()=>{};
  let chart;
  const plot=(id,traces)=>{ chart=traces; };
  eval(block('function addSource','const fmtMonth')+block('function statementCoverage','function renderAccounts')+
    block('const spendValue','const incomeLabel')+block('const selectedBanks','function deltaText')+
    block('const sumBy','const amountFor')+block('function monthlyFlows','function renderCharts')+
    block('// Money in vs money out (hero chart)','// Category share'));
  assert.deepEqual(chart.map(trace=>trace.y),[[10,10,null],[null,null,null],[10,10,null],[null,null,null]]);
  assert.equal(api.balanceAt('A','2026-09-15'),null);
  for(const change of [{currency:'USD'},{currency:null},{bank:null},{account_currency:'GBP'}])
    assert.equal(api.bankAUD({...statements[0],...change}),false);
}

// A missing side is not a verified zero. Net includes only recorded, classified activity.
const flowCode=block('function addSource','const fmtMonth')+block('const spendValue','const incomeLabel')+
  block('const sumBy','const amountFor')+block('function monthlyFlows','function renderCharts');
{
  const months=['07','08','09','10','11','12'].map(m=>'2026-'+m);
  const monthCoverage=m=>m===months[0]?'Verified complete':'Partial';
  const entry=(i,flow,credit,debit)=>({month:months[i],flow,credit,debit});
  const rows=[entry(0,'income',100,0),entry(0,'expense',0,70),entry(1,'income',100,0),
    entry(1,'expense',0,80),entry(2,'expense',0,90),entry(3,'expense',0,100),
    entry(3,'refund',100,0),entry(4,'transfer',500,0),entry(5,'income',0.29,0),
    entry(5,'expense',0,0.31),entry(5,'pending',999,0)];
  const recordedRows=new Set(rows);
  rows.push(entry(5,'income',999,0));
  const summary=eval(flowCode+'cashFlow');
  assert.equal(summary([],false).net,null);
  assert.equal(summary([],true).net,0);
  assert.equal(summary(rows,false).net,-40.02);
  assert.equal(summary(rows.slice(0,2),true).complete,true);
  const overlap=summary([rows[0],rows.at(-1)],true);
  assert.equal(overlap.complete,false);
  assert.equal(overlap.net,100);
  const result=eval(flowCode+'monthlyFlows(months,rows)');
  assert.deepEqual(result.map(p=>[p.complete,p.moneyIn,p.moneyOut,p.net]),[
    [true,100,70,30],[false,100,80,20],[false,null,90,-90],[false,null,0,0],
    [false,null,null,null],[false,.29,.31,-.02]]);
  assert.equal(result.at(-1).entries.length,2);
  const pending=entry(0,'pending',0,90);
  recordedRows.add(pending);
  const july=eval(flowCode+'monthlyFlows(months,[...rows,pending])[0]');
  assert.equal(july.complete,false);
  assert.equal(july.pending,true);
  assert.equal(july.net,30);
  console.log('Partial cash flow, missing sides, exclusions and zero checks passed');
}

if(process.argv.includes('--local')) {
  const source=require('node:fs').readFileSync(__dirname+'/../../data/index.html','utf8');
  const read=k=>JSON.parse(source.split('const '+k+' = ')[1].split(';\n')[0]);
  const statements=read('statements'), transactions=read('transactions');
  const accounts=[...new Set(statements.map(s=>s.account))];
  const dates=statements.flatMap(s=>[s.statement_start,s.statement_end]).sort();
  const currentRange=()=>({start:dates[0],end:dates.at(-1)});
  const months=['07','08','09','10','11','12'].map(m=>'2026-'+m);
  for(const r of transactions) {r.flow=flowOf(r);r.month=r.date.slice(0,7)}
  const points=eval(flowCode+block('function statementCoverage','function renderAccounts')+
    block('const selectedBanks','function deltaText')+'monthlyFlows(months,transactions)');
  const aggregate=eval(flowCode+block('function statementCoverage','function renderAccounts')+
    block('const selectedBanks','function deltaText')+'cashFlow(transactions,false)');
  assert.equal(Math.round(aggregate.net*100),aggregate.entries.reduce((n,r)=>n+Math.round(r.signed_amount*100),0));
  assert.ok(aggregate.entries.every(r=>!['transfer','pending'].includes(r.flow)));
  for(const p of points) {
    const cents=p.entries.reduce((s,r)=>s+Math.round(r.signed_amount*100),0);
    if(p.net==null?p.entries.length!==0:Math.round(p.net*100)!==cents) throw Error('Local monthly net mismatch');
  }
  console.log('Local read-only through',dates.at(-1),points.map(p=>p.month+':'+(p.complete?'complete':p.entries.length?'recorded':'missing')).join(' '));
}

// Two dimensions intersect. Statement balances always use the full source rows.
{
  const accounts=['A','B','C'], controls={}, byId=id=>controls[id]??={value:''};
  const currentRange=()=>({start:'2026-07-01',end:'2026-07-31'});
  const statements=accounts.map((account,i)=>({...row('2026-07-01',i===2?'2026-07-20':'2026-07-31'),
    account,currency:'AUD',opening_balance:100,closing_balance:[152,117,95][i]}));
  const transactions=[
    [0,'Income','income',100],[0,'Food','expense',-30],[0,'Food','refund',2],
    [0,'Transfers','outgoing_transfer',-20],[1,'Transfers','incoming_transfer',20],
    [1,'Rent','expense',-3],[2,'Food','expense',-5]
  ].map(([i,category,kind,signed_amount],index)=>{
    const r={...statements[i],category,kind,signed_amount,date:'2026-07-1'+index,month:'2026-07',
      credit:Math.max(0,signed_amount),debit:Math.max(0,-signed_amount)};
    return {...r,flow:flowOf(r)};
  });
  const api=eval(block('function addSource','const fmtMonth')+block('function statementCoverage','function renderAccounts')+
    block('const spendValue','const incomeLabel')+block('const selectedBanks','function deltaText')+
    block('const sumBy','const amountFor')+block('function monthlyFlows','function renderCharts')+
    block('function filteredRows','// Daily running balance')+block('function totals(rows)','function renderKpis')+
    '({filteredRows,selectedStatements,selectedBanks,totalBalanceAt,monthlyFlows,totals})');
  function check(banks,categories,count,net,balance,complete=true) {
    byId('accountFilter').value=banks?JSON.stringify(banks):'';
    byId('categoryFilter').value=categories?JSON.stringify(categories):'';
    const rows=api.filteredRows(), point=api.monthlyFlows(['2026-07'],rows)[0];
    assert.equal(rows.length,count);
    assert.equal(api.totals(rows).net,net??0);
    assert.equal(point.net,net);
    assert.equal(point.complete,complete);
    assert.deepEqual(api.selectedStatements().map(r=>r.account),banks??accounts);
    assert.equal(api.totalBalanceAt(api.selectedBanks(),currentRange().end),balance);
  }
  check(null,null,7,64,null,false);
  check([],null,0,null,null,false);
  check(['A'],[],0,0,152);
  check(['A'],['Food'],2,-28,152);
  check(['A','B'],['Food','Rent'],3,-31,269);
  assert.deepEqual(api.filteredRows({start:'2026-07-12',end:'2026-07-14'}).map(r=>r.signed_amount),[2]);
  check(['A','B'],['Transfers'],2,0,269);
  check(['A','B'],null,6,69,269);
  console.log('Overview account/category choices, closes and cash flows passed');
}

// Staggered statement closes, missing periods and an orphaned legacy row.
{
  const accounts=['A','B','C'], transactions=[], statements=[];
  const currentRange=()=>({start:'2026-01-01',end:'2026-03-31'});
  function load(account,start,end,opening,amounts,currency='AUD') {
    const s={...row(start,end),account,currency,opening_balance:opening,transaction_count:amounts.length,
      closing_balance:opening+amounts.reduce((n,v)=>n+v,0)};
    statements.push(s);
    for(const v of amounts) transactions.push({...s,date:start,month:start.slice(0,7),signed_amount:v,
      credit:Math.max(0,v),debit:Math.max(0,-v),raw_description:v>0?'From: Example Employer':'Cafe',
      flow:v>0?'income':'expense'});
  }
  load('A','2026-01-01','2026-01-31',100,[500,-4,-4]);
  load('A','2026-03-01','2026-03-31',592,[500]);
  load('B','2026-01-01','2026-02-28',12,[-2]);
  load('C','2026-01-01','2026-03-10',9,[]);
  transactions.push({...transactions[0],statement_end:'2026-01-25'});
  const api=eval(block('function addSource','const fmtMonth')+block('function statementCoverage','function renderAccounts')+
    block('const selectedBanks','function deltaText')+'({buildBalanceHistory,recordedRows,coverageFor,latestBalances})');
  assert.equal(api.recordedRows.size,5);
  assert.deepEqual(api.latestBalances(accounts,'2026-03-31'),{value:1111,count:3,first:'2026-02-28',last:'2026-03-31'});
  assert.equal(api.latestBalances(accounts,'2026-02-01').value,592);
  assert.equal(api.latestBalances(accounts,'2025-12-31').value,null);
  assert.deepEqual(coverage(statements.filter(s=>s.account==='A')).gaps,[['2026-02-01','2026-02-28']]);
  load('A','2026-02-01','2026-02-28',592,[]);
  api.buildBalanceHistory();
  assert.equal(coverage(statements.filter(s=>s.account==='A')).ranges.length,1);
  load('C','2026-03-11','2026-03-31',9,[800],'USD');
  api.buildBalanceHistory();
  assert.equal(api.latestBalances(accounts,'2026-03-31').value,1102);
  assert.equal(api.recordedRows.size,5);
  statements[1].closing_balance++;
  api.buildBalanceHistory();
  assert.equal(api.latestBalances(['A'],'2026-03-31').value,592);
  assert.equal(api.recordedRows.size,4);
  console.log('Staggered closes, duplicate purchases, invalid references, supplementation and currencies passed');
}

// A jump in the opening balance breaks continuity, even without missing dates.
{
  const accounts=['A'],transactions=[];
  const statements=[100,1000].map((amount,i)=>({
    ...row('2026-01-0'+(i+1),'2026-01-0'+(i+1)),account:'A',currency:'AUD',
    opening_balance:amount,closing_balance:amount,transaction_count:0
  }));
  const report=eval(block('function addSource','const fmtMonth')+
    block('function statementCoverage','function renderAccounts')+
    block('const selectedBanks','function deltaText')+'({coverageFor,latestBalances,statementCoverage,buildBalanceHistory})');
  const range={start:'2026-01-01',end:'2026-01-02'};
  assert.equal(report.coverageFor(range),'Partial');
  assert.equal(report.coverageFor({...range,start:range.end}),'Verified complete');
  assert.equal(report.latestBalances(accounts,range.end).value,1000);
  const result=report.statementCoverage(statements);
  assert.equal(result.verified.length,2);
  assert.match(result.warnings[0],/opening balance.*2026-01-02/i);
  statements[1].opening_balance=statements[1].closing_balance=100;
  report.buildBalanceHistory();
  assert.equal(report.coverageFor(range),'Verified complete');
}

// Applying a payroll rule can change the source kind while a saved correction remains.
{
  const payment={credit:125,debit:0,category_source:'dashboard_manual',category:'Groceries'};
  for (const kind of ['unknown','income','cashback','incoming_transfer']) {
    const credit={...payment,kind};
    const flow=flowOf(credit);
    assert.equal(flow,'refund');
    assert.deepEqual(totals([{...credit,flow}]),{income:0,spend:-125,net:125,rate:null});
    assert.equal(flowOf({...credit,category:'Transfers'}),'transfer');
    assert.equal(flowOf({...credit,category:'Income'}),'income');
  }
  assert.equal(flowOf({...payment,kind:'income',category:'Income',category_source:'income_salary'}),'income');
}
