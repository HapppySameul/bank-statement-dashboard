'use strict';
// Only the tracked template is evaluated. Private reports are parsed as JSON, never executed.
const fs=require('node:fs'), path=require('node:path');
const root=path.resolve(__dirname,'../..');
const html=fs.readFileSync(path.join(root,'src/dashboard_template.html'),'utf8');
function block(a,b) {
  const start=html.indexOf(a),end=html.indexOf(b,start);
  if(start<0 || end<0) throw Error('Template boundary changed');
  return html.slice(start,end);
}
const check=(ok,message)=>{if(!ok) throw Error(message)};
function projection(template,transactions,statements,netWorth,accounts,baseline=false) {
  const segment=(a,b)=>template.slice(template.indexOf(a),template.indexOf(b,template.indexOf(a)));
  const TRANSFER_KINDS=new Set(['incoming_transfer','outgoing_transfer']), fmtDay=String;
  return eval(segment('function addSource','const fmtMonth')+segment('function flowOf','const spendRows')+
    segment('function statementCoverage','function renderAccounts')+
    segment('const selectedBanks','function deltaText')+
    segment('function datedObservations','function renderObservations')+
    segment('function wealthHistory','function portfolioInsights')+segment('function allocationRows','function groupAllocation')+
    `const activity=[...recordedRows].map(r=>{
      const flow=flowOf(r);
      // The old report classified a manually corrected credit by its original
      // income kind. Only an explicit, reviewed spending correction moves it.
      const corrected=baseline && r.category_source==='dashboard_manual' && r.review_status==='reviewed' &&
        ['income','cashback'].includes(r.kind) && r.credit>0 && r.debit===0 && r.category &&
        !['Uncategorised','Income','Transfers','Investments'].includes(r.category);
      return {...r,flow:corrected?'refund':flow};
    });
    const series=datedObservations(statements,netWorth.investmentStatements||[]);
    const history=wealthHistory(series,null,new Date().toISOString().slice(0,10));
    JSON.stringify([activity.map(r=>[r.transaction_id,r.signed_amount,r.flow]),accounts.length,history.map(p=>[p.day,p.total,p.broker,p.assets,p.debt,
      p.rows.map(r=>[r.name,r.day,r.code,r.value,r.cents])]),activity.length,activity.reduce((n,r)=>addSource(n,r.signed_amount),0),
      activity.reduce((n,r)=>addSource(n,incomeValue(r)),0),activity.reduce((n,r)=>addSource(n,spendValue(r)),0),
      accounts.map(a=>verifiedPeriods.get(a).map(s=>[s.statement_end,s.closing_balance])),
      allocationRows(null,netWorth.holdings).map(({exchange,quote,name,price,...financial})=>financial)])`);
}
function run(local) {
  let statements=[],transactions=[],netWorth={holdings:[],investmentStatements:[]};
  if(local) {
    const source=fs.readFileSync(path.join(root,'data/index.html'),'utf8');
    const read=k=>JSON.parse(source.split('const '+k+' = ')[1].split(';\n')[0]);
    statements=read('statements'); transactions=read('transactions'); netWorth=read('netWorth');
  } else {
    for(const [start,end,value] of [['2026-01-01','2026-01-31',12],['2026-02-01','2026-02-28',21]]) {
      statements.push({account:'Sample',account_label:'Sample',bank:'Example',account_id:'a',
        statement_start:start,statement_end:end,opening_balance:value,closing_balance:value,
        balance_difference:0,transaction_count:0,reconciled:true});
    }
    netWorth.investmentStatements.push({account_label:'Demo',coverage_id:1,currency:'USD',
      statement_start:'2026-03-01',statement_end:'2026-03-31',closing_value:45,reconciled:true});
    netWorth.holdings.push({symbol:'TEST',account:'Demo',currency:'USD',statementValue:45,units:3,priceDate:'2026-03-31'});
  }
  const before=JSON.stringify([transactions,statements,netWorth]);
  const accounts=[...new Set(statements.map(s=>s.account))],nodes={};
  if(local) {
    const prior=require('node:child_process').execFileSync('git',['show','c17f6679735ee8dff467265b9af3226e1a7dc0a3:src/dashboard_template.html'],{cwd:root,encoding:'utf8'});
    const project=template=>projection(template,transactions,statements,netWorth,accounts,template===prior);
    check(project(prior)===project(html),'Private activity or holdings totals changed');
  }
  const byId=k=>nodes[k]??={value:'',firstElementChild:{},querySelectorAll:()=>[]};
  const selectedBanks=()=>accounts,selectedStatements=()=>statements,fmtDay=d=>d,esc=String,displayCurrency='AUD',integer={format:String};
  const moneyFormat=code=>({format:v=>code+' '+v}),currency=moneyFormat('AUD');
  const nativeDashboard=false,accountColor=()=>'',moneyCell=String;
  const api=eval(block('const localDate =','const fmtMonth')+block('function bankAUD','function observedFlow')+
    block('function statementCoverage','function renderQuality')+block('function datedObservations','function renderStatementValuations')+
    block('function allocationRows','function groupAllocation')+
    '({renderAccounts,renderObservations,allocationRows,overview(range){'+block('// Account cards, styled','// Latest transactions')+'}})');
  const end=local?statements.map(s=>s.statement_end).sort().at(-1):'2026-03-31';
  const draw=end=>{const range={start:'2025-01-01',end};api.overview(range);api.renderAccounts(range)};
  draw(end);api.renderObservations();
  for(const account of accounts) {
    const latest=statements.filter(s=>s.account===account).sort((a,b)=>a.statement_end.localeCompare(b.statement_end)).at(-1);
    check(latest.reconciled===true,'Check unverified local account before release');
    const amount='AUD '+latest.closing_balance;
    for(const id of ['walletCards','coverageAlerts','datedCloses']) {
      const chunks=nodes[id].innerHTML.split(id==='datedCloses'?'<h3>':id==='walletCards'?'<button ':'<article ');
      const markup=chunks.find(chunk=>chunk.includes(account))||'';
      const heading=markup.split('<details>')[0];
      check(heading.includes(amount)&&heading.includes(latest.statement_end),'Close mismatch in '+id);
    }
  }
  const positions=api.allocationRows(null,netWorth.holdings);
  check(positions.length===netWorth.holdings.filter(r=>r.units!=null&&r.symbol).length,'Holding count changed');
  if(!local) {
    check(nodes.datedCloses.innerHTML.includes('USD 45') && positions[0].cents===null,'Missing FX must retain original value');
    check(nodes.datedCloses.innerHTML.includes('2 dated closes'),'History chart absent');
    draw('2026-02-15');
    for(const id of ['walletCards','coverageAlerts']) check(nodes[id].innerHTML.includes('AUD 12')&&!nodes[id].innerHTML.includes('AUD 21'),'Future closing value leaked');
  }
  check(before===JSON.stringify([transactions,statements,netWorth]),'Input data changed');
  console.log(local?'Local read-only':'Synthetic',accounts.length,'accounts',transactions.length,'transactions',positions.length,'positions checked');
}
try { run(false); if(process.argv.includes('--local')) run(true); }
catch(error) { console.error('Release check failed:',process.argv.includes('--local')?'inspect local fixture privately':error.stack); process.exitCode=1; }
