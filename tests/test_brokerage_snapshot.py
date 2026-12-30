"""Exercise the local report using synthetic input and a disposable browser profile."""
import os
import shutil
import subprocess
from pathlib import Path

import pandas as pd
import pytest

from bank_statement_dashboard import EXPECTED_COLUMNS, build_dashboard


def test_local_snapshot(tmp_path):
    # Ubuntu runners ship both packaged Chrome and a standalone Chromium snapshot.
    # Prefer the package, which installs its sandbox integration.
    chrome = shutil.which("google-chrome") or shutil.which("chromium") or (
        "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
    if not Path(chrome).is_file():
        if os.environ.get("CI"):
            pytest.fail("The snapshot smoke test requires Chrome or Chromium in CI")
        pytest.skip("Local Chrome or Chromium required")
    row = dict.fromkeys(EXPECTED_COLUMNS, "")
    row.update(transaction_id="sample", date="2026-01-01", statement_start="2026-01-01",
               statement_end="2026-01-31", merchant="Example", debit=1, credit=0,
               kind="expense", category="Test", review_status="review", confidence=0)
    page = tmp_path / "index.html"
    build_dashboard(pd.DataFrame([row]), page, [], {"available": False, "holdings": [
        {"account": "Existing", "valueAUD": 999}]})
    checks = """
    <script>
    (async()=>{
      const check=(ok,label)=>{if(!ok)throw Error(label)};
      const el=id=>document.getElementById('brokerage'+id);
      check(roundBasisPoints(-5000n)===-1 && roundBasisPoints(5000n)===1,'rounding');
      const day='2026-01-31';
      const dates=['2025-12-31','2026-01-01','2026-01-23',day].map(date=>({date}));
      check(periodRows(dates,'1W').length===1 && periodRows(dates,'YTD').length===3 &&
        periodRows(dates,'1M').length===4 && periodRows(dates,'MAX').length===4,'period');
      check(groupAllocation([{sleeve:'A',cents:99},{sleeve:'A',cents:102}],'sleeve')[0][1]===201,'aggregate');
      check(document.querySelector('.nav a[href="#net-worth"]').textContent.includes('Wealth'),'nav');
      for(const [kind,credit,flow] of [['incoming_transfer',100,'transfer'],['outgoing_transfer',0,'transfer'],['refund',100,'refund'],['expense',0,'expense']]) {
        const row={kind,credit,debit:credit?0:100,date:day,merchant:'Demo'};
        updateLocalCategory(row,credit?'Income':'Rent');
        check(flowOf(row)===(credit?'income':'expense'),'explicit override');
        updateLocalCategory(row,'Uncategorised');
        const restored=JSON.parse(JSON.stringify(row));
        prepare(restored);
        check(restored.flow===flow && incomeValue(restored)===0 &&
          spendValue(restored)===(flow==='transfer'?0:credit?-100:100),'cleared flow '+kind);
      }
      const bank={account:'Bank',currency:'AUD',reconciled:true,statement_end:day,closing_balance:15,coverage_id:1};
      for(const change of [{currency:undefined},{currency:'USD'},{account_currency:'USD'},{reconciled:undefined},{reconciled:1},{reconciled:false}]) {
        for(const rows of [[bank,{...bank,...change}],[{...bank,...change},bank]])
          check(!snapshotBanks(rows).banks.length,'unverified');
      }
      const jan={...bank,statement_start:'2026-01-01',transaction_count:1};
      const feb={...bank,statement_start:day,statement_end:'2026-02-28',transaction_count:1};
      const warnings=(a,b)=>statementCoverage([a,b]).warnings.length;
      check(warnings(jan,feb)===1,'shared day');
      check(!warnings(jan,{...feb,opening_balance:15,transaction_count:0}),'verified shared boundary');
      for(const r of [jan,feb]) transactions.push({...r,date:day,debit:5});
      check(warnings(jan,{...feb,opening_balance:15})===1,'duplicate activity');
      transactions.splice(-2);
      const other={...bank,coverage_id:2}, conflict={...bank,closing_balance:16};
      for(const rows of [[bank,conflict,other],[conflict,other,bank]]) {
        const {banks,skipped}=snapshotBanks(rows);
        check(banks.length===1 && skipped.length===1,'conflict');
      }
      check(snapshotBanks([bank,other]).banks.length===2,'identity');
      check(!snapshotBanks([{...bank,closing_balance:null}]).banks.length,'unknown');
      const account={broker:'Demo',currency:'USD',account_value:10.01,cash:2,holdings:[{market_value:7}]};
      const doc={version:1,source:'Example',as_of:day,accounts:[account],
        fx:{as_of:day,source:'Fixture',aud_per_unit:{AUD:1,USD:1.5}}};
      const noFX={...doc,fx:{...doc.fx,aud_per_unit:{AUD:1}},accounts:[account,{broker:'Other',currency:'AUD',account_value:8}]};
      const partialHTML=brokeragePreview(noFX,[]);
      check(partialHTML.includes('AUD 8.00') && partialHTML.includes('USD 10.01 · Missing FX') &&
        allocationRows(noFX,[])[0].cents===null,'missing conversion keeps known account and native holding');
      const partial={broker:'IBKR',currency:'AUD',account_value:1000,cash:200,holdings:[{market_value:480}]};
      check(incompleteAccount(partial) && brokeragePreview({...doc,accounts:[partial]},[]).includes('Incomplete coverage'),'incomplete allocation');
      check(!incompleteAccount({...partial,holdings:[...partial.holdings,{market_value:320}]}),'balanced allocation');
      const result=brokeragePreview(doc,snapshotBanks([bank]).banks);
      check(result.includes('AUD 30.02') && result.includes('Residual 1.01'),'FX and cash');
      const review=async value=>{
        el('Text').value=JSON.stringify(value);
        el('Text').dispatchEvent(new Event('input'));
        await el('Review').onclick();
      };
      const one={broker:'IBKR',currency:'AUD',account_value:100};
      const two={...one,broker:'My IBKR'};
      const component={...two,coverage:'individual',account_id:'U2'};
      const separate=[{...one,coverage:'individual',account_id:'U1'},component];
      check(brokeragePreview({...doc,accounts:separate},[]).includes('AUD 200.00'),'separate accounts');
      for(const bad of [{...doc,accounts:[component,{...component,account_id:'Combined'}]},
          {...doc,accounts:[one,two]},{...doc,accounts:[one,component]},
          {...doc,accounts:[component,{...component,account_id:'u-2'}]},{...doc,accounts:[{...account,broker:'IBKR'},{...account,broker:'Interactive Brokers'}]},
          {...doc,accounts:[account,account]},{...doc,fx:null},
          {...doc,as_of:'2026-02-31'},{...doc,accounts:[{...account,account_value:null}]}]) {
        await review(bad);
        check(el('Apply').hidden,'invalid input');
      }
      const confirm=()=>{
        el('Preview').querySelector('input').checked=true;
        el('Apply').click();
        const select=el('Preview').querySelector('select');
        check(select && el('Status').textContent.includes('Review every'),'explicit mapping');
        select.selectedIndex=1;
        el('Apply').click();
      };
      const transfer=new DataTransfer();
      transfer.items.add(new File([JSON.stringify(doc)],'sample.json',{type:'application/json'}));
      el('File').files=transfer.files;
      el('File').dispatchEvent(new Event('change'));
      await el('Review').onclick();
      confirm();
      const current=()=>el('Current').textContent;
      check(current().includes('Brokerage only') && current().includes('AUD 15.02') &&
        current().includes('Existing → Demo') && !current().includes('999'),'file and replacement');
      const saved=current();
      for(const section of ['net-worth','accounts','overview','income-statement','net-worth']) {
        window.selectLedgerPage(section);
        check(current()===saved,'snapshot changed on navigation');
      }
      check(!document.querySelector('#net-worth input,#net-worth textarea,#net-worth #brokerageCard'),'Wealth input leak');
      check(document.querySelector('#income-statement #brokerageCard'),'missing Data Input');
      const missing={...account,holdings:null,reported_market_value:8.01};
      check(brokeragePreview({...doc,accounts:[missing]},[]).includes('Captured positions unknown · Residual 0.00'),'unknown positions');
      const fields=document.querySelectorAll('#allocationPlan input');
      fields[0].value='100';fields[1].value='-50';
      fields[1].dispatchEvent(new Event('input'));
      check(document.getElementById('allocationResult').textContent.includes('Result AUD 5.25'),'shock');
      await review({...doc,accounts:[{...account,broker:'Other'}]});
      el('Preview').querySelector('select').selectedIndex=1;
      el('Preview').querySelectorAll('input')[1].checked=true;
      el('Apply').click();
      check(current().includes('Demo') && !current().includes('Other'),'partial guard');
      account.account_value=20;
      await review(doc); confirm();
      check(current().includes('AUD 30.00'),'paste');
      await review(Object.fromEntries(Object.entries(doc).reverse())); confirm();
      el('Undo').click();
      check(current().includes('AUD 15.02'),'idempotent undo');
      el('Undo').click();
      check(!current() && netWorth.holdings[0].valueAUD===999,'history');
      await review({...doc,accounts:separate}); confirm();
      await review({...doc,accounts:[separate[0]]});
      check(el('Preview').querySelectorAll('input').length===2 && el('Preview').textContent.includes('U2'),'omitted account');
      document.body.textContent='PASS';
    })().catch(e=>document.body.textContent='FAIL '+e.message);
    </script>"""
    page.write_text(page.read_text().replace("</body>", checks + "</body>"))
    command = [chrome, "--headless", "--disable-background-networking",
               f"--user-data-dir={tmp_path / 'profile'}", "--virtual-time-budget=4000",
               "--dump-dom", page.as_uri()]
    try:
        run = subprocess.run(command, capture_output=True, text=True, errors="replace", timeout=45)
    except subprocess.TimeoutExpired as exc:
        stderr = (exc.stderr or b"").decode(errors="replace")
        pytest.fail(f"{chrome} timed out after 45s\nstderr:\n{stderr[-4000:]}", pytrace=False)
    if run.returncode or ">PASS</body>" not in run.stdout:
        pytest.fail(f"{chrome} exited {run.returncode}\nstderr:\n{run.stderr[-4000:]}\n"
                    f"DOM tail:\n{run.stdout[-240:]}", pytrace=False)
