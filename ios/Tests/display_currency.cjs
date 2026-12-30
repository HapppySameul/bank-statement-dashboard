// Exercise the actual template's display functions without loading any ledger.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const html = fs.readFileSync(__dirname+'/../../src/dashboard_template.html','utf8');
const block = (start,end) => html.slice(html.indexOf(start),html.indexOf(end,html.indexOf(start)));
const Plotly = {react: (id,traces,layout)=>({traces,layout})};
const nativeDashboard=true, netWorth={}, visits=[{index:0}], sections=[{id:'overview'}];
let position=0;
const closeSheet=()=>{}, render=()=>{}, byId=()=>({});
const api = eval(block('    const CURRENCY_SYMBOL', '    const integer')+
    block('    function addSource','    const parseDate')+
    block('    const inputReport=', '    let switchingTab')+
    block('    let ledgerRatio','    const plotConfig')+
    block('    function wealthMoney','    function drawWealth')+
    '({wealthMoney,sum,setLedgerCurrency,plot,format:value=>currency.format(value)})');
const original = [{x:['May'],y:[0.07+81.99],hovertemplate:'%{y:$,.2f}'}];
const source = JSON.stringify(original);
for (const code of ['USD','JPY','KRW','AUD','USD']) {
    const zero = code==='JPY'||code==='KRW';
    const [quote,aud]=zero?[102n,1n]:code==='USD'?[10695n,16412n]:[1n,1n];
    api.setLedgerCurrency(code,quote,aud);
    if (code==='AUD') {
        const tiny=api.plot('cashflowChart',[{y:[null,0.01,-0.01]}],{yaxis:{tickformat:'~s'}});
        assert.equal(tiny.layout.yaxis.tickformat,'.4~f');
    }
    if (code!=='AUD') assert.equal(api.wealthMoney(99),api.format(0.99));
    else assert.equal(api.wealthMoney(99),'AUD 0.99');
    const result=api.plot('chart',original,{yaxis:{tickprefix:'$'}});
    assert.equal(JSON.stringify(original),source);
    if (code!=='AUD') assert.equal(result.traces[0].hovertext[0],api.format(original[0].y[0]));
    if (zero) assert.match(api.format(1.25),/128$/);
    else if (code==='USD') {
        assert.match(api.format(original[0].y[0]),/53\.48$/);
        const total=api.sum(Array(4805).fill({debit:82.06}),'debit');
        assert.equal(total,394298.30);
        assert.match(api.format(total),/256,947\.38$/);
        assert.match(api.format(-82.06),/53\.48$/);
        assert.match(api.format(1/3),/0\.22$/);
        assert.equal(result.layout.yaxis.tickprefix,'USD ');
        const horizontal=api.plot('bars',[{orientation:'h',x:[16412],y:['Food']}],{});
        assert.equal(horizontal.traces[0].x[0],10695);
        assert.equal(horizontal.traces[0].y[0],'Food');
    } else assert.match(api.format(82.06),/82\.06$/);
}
console.log('Display currency checks passed');
