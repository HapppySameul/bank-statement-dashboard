import json
import shutil
import sys

import fitz
import pytest

import bank_statement_dashboard as dashboard
from investment_statements import parse_investment_statement
from statement_fixtures import write_boq_statement


def betashares_statement(path, closing="100.00", *, year=2026, title="Annual"):
    with fitz.open() as doc:
        page = doc.new_page(width=595, height=842)
        page.insert_text((40, 40), f"Betashares Direct {title} Statement")
        page.insert_text((40, 65), "Account number 12345678")
        page.insert_text((40, 90), f"Statement period: 1 January {year} - 30 June {year}")
        for y, label, amount in [
            (120, f"Opening Balance as at 1 January {year}", "0.00"),
            (140, "Deposits into the cash account", "100.00"),
            (160, "Withdrawals from the cash account", "0.00"),
            (180, f"Closing Balance as at 30 June {year}", closing),
        ]:
            page.insert_text((40, y), label)
            page.insert_text((485, y), amount)
        page = doc.new_page(width=595, height=842)
        page.insert_text((40, 50), f"Account value as at 30 June {year}")
        for y, label, amounts in [
            (80, "Cash account balance", ["100.00", "0.00", "100.00"]),
            (100, "Total account value", ["100.00", "100.00"]),
        ]:
            page.insert_text((40, y), label)
            for x, amount in zip((360, 430, 500), amounts):
                page.insert_text((x, y), amount)
        page = doc.new_page(width=595, height=842)
        page.insert_text((40, 50), "Transaction list")
        for x, value in [(35, f"02/01/{year}"), (105, "Deposit"), (178, "Sample deposit"),
                         (360, "100.00"), (430, "0.00"), (500, "100.00")]:
            page.insert_text((x, 90), value, fontsize=9)
        page.insert_text((40, 120), "Total")
        for x, amount in zip((360, 430, 500), ("100.00", "0.00", "100.00")):
            page.insert_text((x, 120), amount)
        doc.save(path)


def ibkr_statement(path, *, year=2026, end="December 18", ending="105.00"):
    with fitz.open() as doc:
        page = doc.new_page(width=842, height=595)
        lines = [
            "Interactive Brokers", "MTM Summary", f"January 1, {year} - {end}, {year}",
            "Account", "U1234567 (Custom Consolidated)", "Base Currency", "USD",
            "Net Asset Value", "Change",
            "Cash", "20.00", "20.00", "0.00", "20.00", "0.00",
            "Stock", "80.00", "85.00", "0.00", "85.00", "5.00",
            "Total", "100.00", "105.00", "0.00", "105.00", "5.00",
            "Time Weighted Rate of Return",
            "Starting Value", "100.00", "Mark-to-Market", "5.00", "Ending Value", ending,
        ]
        for index, line in enumerate(lines):
            page.insert_text((35, 20 + index * 15), line, fontsize=9)
        page = doc.new_page(width=842, height=595)
        page.insert_text((35, 40), "Positions and Mark-to-Market Profit and Loss")
        page.insert_text((35, 60), "USD")
        page.insert_text((35, 85), "SAMPLE", fontsize=9)
        for x, value in zip(range(210, 760, 50),
                            ("1", "1", "80.00", "85.00", "80.00", "85.00",
                             "5.00", "0.00", "0.00", "0.00", "5.00")):
            page.insert_text((x, 85), value, fontsize=8)
        page.insert_text((35, 110), "Total Stocks", fontsize=9)
        for x, value in zip(range(410, 760, 50),
                            ("80.00", "85.00", "5.00", "0.00", "0.00", "0.00", "5.00")):
            page.insert_text((x, 110), value, fontsize=8)
        doc.save(path)


def test_broker_snapshot_import_and_duplicate(tmp_path, monkeypatch):
    write_boq_statement(tmp_path / "bank.pdf", "01 Jan 2026 - 31 Jan 2026", 20,
                        [("03-Jan", "Sample debit", "10.00", None)])
    betashares_statement(tmp_path / "broker.pdf")
    ibkr_statement(tmp_path / "multi.pdf")
    monkeypatch.chdir(tmp_path)
    monkeypatch.setattr(sys, "argv", ["dashboard", "--bulk", "--archive"])
    dashboard.main()
    report = json.loads((tmp_path / "import_report.json").read_text())
    assert report["counts"] == {"added": 1, "investment": 2}
    assert report["transactions_after"] == 1
    original = (tmp_path / "bank_transactions.csv").read_bytes()
    shutil.copy2(tmp_path / "archive" / "broker.pdf", tmp_path / "broker (1).pdf")
    # A re-downloaded broker PDF has different bytes but the same financial data.
    with fitz.open(tmp_path / "archive" / "multi.pdf") as document:
        document.set_metadata({"title": "Downloaded again"})
        document.save(tmp_path / "multi (2).pdf")
    assert dashboard.file_sha256(tmp_path / "archive" / "multi.pdf") != dashboard.file_sha256(tmp_path / "multi (2).pdf")
    # New periods must be accepted, including an expanded year-to-date range.
    betashares_statement(tmp_path / "anything.PDF", year=2027, title="Periodic")
    ibkr_statement(tmp_path / "new statement.pdf", end="December 31")
    dashboard.main()
    report = json.loads((tmp_path / "import_report.json").read_text())
    assert report["counts"] == {"captured": 2, "investment": 2}
    assert (tmp_path / "bank_transactions.csv").read_bytes() == original
    stored = dashboard.investment_snapshots(dashboard.load_import_log(tmp_path / "statement_import_log.json")["files"])
    assert len(stored) == 4
    assert {item["statement_end"] for item in stored.values()} == {
        "2026-06-30", "2026-12-18", "2027-06-30", "2026-12-31"
    }
    assert not dashboard.discover_statement_files(tmp_path)


def test_broker_summary_mismatch_is_rejected(tmp_path):
    path = tmp_path / "bad.pdf"
    betashares_statement(path, closing="101.00")
    with fitz.open(path) as document, pytest.raises(ValueError, match="closing value"):
        parse_investment_statement(document, "Betashares Direct")



def test_ibkr_nav_mismatch_is_rejected(tmp_path):
    path = tmp_path / "incorrect.pdf"
    ibkr_statement(path, ending="106.00")
    with fitz.open(path) as document, pytest.raises(ValueError, match="NAV table and movements disagree"):
        parse_investment_statement(document, "Interactive Brokers")
