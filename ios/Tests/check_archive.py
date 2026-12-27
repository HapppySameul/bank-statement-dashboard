"""Read-only local cross-check. Keep statement values in memory and print counts only."""
import contextlib
import io
import json
import os
import subprocess
import sys
import tempfile
from decimal import Decimal
from pathlib import Path

root = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(root / "src"))
import bank_statement_dashboard as desktop
import investment_statements as brokers

archive = root / "data" / "archive"


def swift_report():
    with tempfile.TemporaryDirectory() as scratch:
        binary = Path(scratch) / "archive-check"
        env = dict(os.environ, DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer")
        subprocess.run(["swiftc", "-module-cache-path", str(Path(os.environ.get("CLANG_MODULE_CACHE_PATH",str(Path(scratch) / "cache")))),
                        *sorted((root / "ios/StatementCore").glob("*.swift")), Path(__file__).parent / "ArchiveAudit/main.swift",
                        "-o", binary], check=True, env=env)
        result = subprocess.run([binary, archive], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True)
        return json.loads(result.stdout, parse_float=Decimal)


def cents(value):
    return Decimal(str(value)) * 100


def verify():
    result = swift_report()
    files = sorted((f for f in archive.rglob("*") if f.suffix.lower() == ".pdf"), key=lambda f: str(f.relative_to(archive)))
    assert len(files) == len(result["files"]) > 0
    bank = {}
    portfolio = {}
    sections = activity = positions = duplicates = 0
    for index, (source, item) in enumerate(zip(files, result["files"]), 1):
        assert "parsed" in item, f"PDF #{index}: native import failed"
        assert "conflict" not in item, f"PDF #{index}: ledger conflict"
        duplicates += item["added"] == 0
        actual = item["parsed"]
        with desktop._open_statement_pdf(source) as document:
            provider = brokers.detect_investment_statement(document[0].get_text())
            if provider:
                reference = brokers.parse_investment_statement(document, provider)
                assert reference["reconciled"]
                assert (actual["start"], actual["end"], actual["currency"]) == (
                    reference["statement_start"], reference["statement_end"], reference["currency"])
                for field, key in [("openingCents", "opening_value"), ("closingCents", "closing_value"), ("cashCents", "cash_value")]:
                    assert actual[field] == cents(reference[key]), f"PDF #{index}: {field}"
                holdings = sorted((h["symbol"], Decimal(quantity), h["marketValueCents"]) for h,quantity in zip(actual["holdings"],item["quantities"]))
                expected = sorted((h["symbol"], Decimal(str(h["quantity"])), cents(h["market_value"])) for h in reference["holdings"])
                assert holdings == expected, f"PDF #{index}: holding, units or currency value mismatch"
                positions += len(holdings)
                portfolio[reference["account_id"], actual["end"]] = reference
            else:
                rows, summaries = desktop._parse_open_statement_document(source, {}, document)
                assert len(actual) == len(summaries)
                for summary in summaries:
                    assert summary["reconciled"]
                    key = (summary["account_id"], summary["statement_start"], summary["statement_end"])
                    candidates = [s for s in actual if s["start"] == key[1] and s["end"] == key[2]
                                  and s["closingCents"] == cents(summary["closing_balance"])
                                  and s["openingCents"] == cents(summary["opening_balance"])]
                    assert len(candidates) == 1, f"PDF #{index}: statement period or balance mismatch"
                    native = candidates[0]
                    history = [r for r in rows if (r["account_id"], r["statement_start"], r["statement_end"]) == key]
                    expected = [(r["date"], cents(r["credit"]) - cents(r["debit"])) for r in history]
                    observed = [(r["date"], r["cents"]) for r in native["transactions"]]
                    assert observed == expected, f"PDF #{index}: date, direction or value mismatch"
                    assert native["openingCents"] + sum(v for _, v in expected) == native["closingCents"]
                    bank[key] = summary
                    sections += 1
                    activity += len(expected)
    assert result["conflicts"] == 0
    assert result["dashboard"]["months"] == result["reverse"]["months"]

    for month in result["dashboard"]["months"]:
        date = month["date"]
        def latest(records, field):
            accounts = {}
            for key, row in records.items():
                if key[-1] <= date and (key[0] not in accounts or key[-1] > accounts[key[0]][0]):
                    accounts[key[0]] = (key[-1], Decimal(str(row[field])))
            return sum(value for _, value in accounts.values())
        cash = latest(bank, "closing_balance")
        investments = latest({k: v for k, v in portfolio.items() if v["currency"] == "AUD"}, "closing_value")
        assert cents(month["netWorth"]).quantize(Decimal(1)) == cents(cash + investments)
        assert cents(month["cash"]).quantize(Decimal(1)) == cents(cash)
        assert cents(month["investments"]).quantize(Decimal(1)) == cents(investments)
    print(f"PASS: {len(files)} PDFs, {duplicates} duplicates, {sections} bank periods, "
          f"{activity} rows including repeats, {positions} positions, {len(result['dashboard']['months'])} month totals")


if __name__ == "__main__":
    try:
        with contextlib.redirect_stderr(io.StringIO()):
            verify()
    except Exception as error:
        import traceback
        print(str(error) if isinstance(error,AssertionError) else "", f"FAIL: {type(error).__name__}, audit line {traceback.extract_tb(error.__traceback__)[-1].lineno}")
        sys.exit(1)
