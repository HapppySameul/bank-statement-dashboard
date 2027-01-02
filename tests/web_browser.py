"""Run with PYTHONPATH=src python tests/web_browser.py and Node Playwright installed."""
import json
import subprocess
import tempfile
import sys
from pathlib import Path

import pandas as pd

from bank_statement_dashboard import build_dashboard
from statement_fixtures import write_boq_statement, write_sample_ing_statement, write_unrelated_pdf



def welcome(root):
    ledger = root / "ledger"
    ledger.mkdir()
    pdf = write_sample_ing_statement(root / "ING.pdf")
    invalid = write_unrelated_pdf(root / "invoice.pdf")
    for mode in ("welcome", "relaunch"):
        with subprocess.Popen([sys.executable, "-u", "src/dashboard_server.py", "--directory", str(ledger),
                               "--port", "0"], stdout=subprocess.PIPE, text=True) as server:
            try:
                url = next(line.split()[-1] for line in server.stdout if line.startswith("Dashboard available at "))
                subprocess.run(["node", Path(__file__).with_name("web_welcome.cjs"), url, str(pdf), mode, str(invalid)], check=True)
            finally:
                server.terminate()
        if mode == "welcome":
            assert not (ledger / "bank_transactions.csv").exists()
            assert not (ledger / "statement_reconciliation.json").exists()


def main(root):
    periods = [
        ("A", "2026-01-01", "2026-01-31"), ("A", "2026-03-01", "2026-03-31"),
        ("B", "2026-01-01", "2026-03-31"), ("B", "2026-04-01", "2026-06-30"),
        ("B", "2026-07-01", "2026-09-30")
    ]
    reports = [dict(account_currency="AUD", account_id=a, account_label=a, statement_start=start, statement_end=end,
                    reconciled=True, opening_balance=80 if i == 1 else 100, closing_balance=80 if a == "A" else 100,
                    transaction_count=4 if i == 0 else 0, computed_debits=20 if i == 0 else 0,
                    computed_credits=0, balance_difference=0) for i, (a, start, end) in enumerate(periods)]
    frame = pd.DataFrame([dict(transaction_id=f"t{i}", merchant=name, account_id="A",
                               date="2026-01-05", statement_start=periods[0][1], statement_end=periods[0][2],
                               debit=5, signed_amount=-5, amount=5, credit=0, raw_description="Private reference 998",
                               category="Uncategorised", review_status="review", kind="expense")
                          for i, name in enumerate(["Shop Alpha", "Shop Alpha", "Woolworths", "Coles"])])
    frame.to_csv(root / "bank_transactions.csv", index=False)
    (root / "statement_reconciliation.json").write_text(json.dumps(reports))
    build_dashboard(frame, root / "index.html", reports)
    folder = root / "samples"
    folder.mkdir()
    write_boq_statement(folder / "test.pdf", "01 Jan 2026 - 31 Jan 2026", 100,
                        [("05-Jan", "SAMPLE CAFE", "10.00", None)], account_number="123456789")
    with subprocess.Popen([sys.executable, "-u", "src/dashboard_server.py", "--directory", str(root),
                           "--port", "0"], stdout=subprocess.PIPE, text=True) as server:
        try:
            url = next(line.split()[-1] for line in server.stdout if line.startswith("Dashboard available at "))
            assert url.startswith("http://127.0.0.1:") and url.endswith("/index.html")
            subprocess.run(["node", Path(__file__).with_suffix(".cjs"), url,
                            (root / "index.html").as_uri(), str(folder)], check=True)
        finally:
            server.terminate()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        welcome(Path(directory))
        main(Path(directory))
