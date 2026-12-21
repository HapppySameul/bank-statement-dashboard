"""Synthetic ANZ and CommBank statement layouts and import regressions."""
import json
import sys
from pathlib import Path

import fitz
import pandas as pd
import pytest

import bank_statement_dashboard as dashboard


def text(page, x, y, value):
    page.insert_text((x, y), value, fontsize=9)


def right(page, x, y, value):
    text(page, x - fitz.get_text_length(value, fontsize=9), y, value)


def table(page, y, bank, signed=False):
    text(page, 40, y, "Date")
    text(page, 105, y, "Transaction Details" if bank == "ANZ" else "Transaction")
    if signed:
        text(page, 405, y, "Amount")
    else:
        text(page, 305, y, "Withdrawals ($)" if bank == "ANZ" else "Debit")
        text(page, 395, y, "Deposits ($)" if bank == "ANZ" else "Credit")
    text(page, 500, y, "Balance ($)" if bank == "ANZ" else "Balance")


def row(page, y, day, description, debit="", credit="", balance="", *, signed=False):
    if day:
        text(page, 40, y, day)
    text(page, 105, y, description)
    if signed:
        amount = f"-{debit}" if debit else credit
        if amount:
            right(page, 447, y, amount)
    else:
        if debit:
            right(page, 366, y, debit)
        if credit:
            right(page, 447, y, credit)
    if balance:
        right(page, 565, y, balance)


def anz_statement(path: Path, account="1234-56789", bad_balance=False, incomplete=False, wrong_column=False):
    doc = fitz.open()
    cover = doc.new_page(width=595, height=842)
    text(cover, 40, 40, "ANZ ACCESS ADVANTAGE STATEMENT")
    text(cover, 40, 60, "STATEMENT NUMBER 1")
    text(cover, 40, 80, "29 DECEMBER 2025 TO 16 JANUARY 2026")
    text(cover, 40, 105, "Account Number " + account)
    for y, label, value in [(180, "Opening Balance:", "$100.00"), (200, "Total Deposits:", "$250.00"),
                            (220, "Total Withdrawals:", "$60.00"), (240, "Closing Balance:", "$290.00")]:
        text(cover, 300, y, label)
        right(cover, 565, y, value)
    text(cover, 40, 800, "Australia and New Zealand Banking Group Limited (ANZ)")
    text(cover, 480, 800, "Page 1 of 3")

    p = doc.new_page(width=595, height=842)
    text(p, 40, 40, "ANZ ACCESS ADVANTAGE STATEMENT")
    text(p, 40, 60, "Account Number " + account)
    table(p, 100, "ANZ")
    row(p, 125, "29 DEC", "OPENING BALANCE", balance="100.00")
    row(p, 150, "30 DEC", "VISA DEBIT PURCHASE CARD 1234", "40.00", balance="60.00")
    text(p, 105, 162, "SAMPLE GROCER")
    text(p, 105, 174, "EFFECTIVE DATE 29 DEC 2025")
    row(p, 195, "02 JAN", "SALARY", debit="200.00" if wrong_column else "", credit="" if wrong_column else "200.00",
        balance="261.00" if bad_balance else "260.00")
    row(p, 220, "", "TOTALS AT END OF PAGE", "40.00", "200.00")
    text(p, 480, 800, "Page 2 of 3")

    if not incomplete:
        p = doc.new_page(width=595, height=842)
        text(p, 40, 40, "ANZ ACCESS ADVANTAGE STATEMENT")
        text(p, 40, 60, "Account Number " + account)
        table(p, 100, "ANZ")
        row(p, 130, "03 JAN", "ANZ MOBILE BANKING PAYMENT", "20.00", balance="240.00")
        text(p, 105, 142, "TO SAVINGS")
        row(p, 170, "10 JAN", "TRANSFER FROM SAVINGS", credit="50.00", balance="290.00")
        row(p, 200, "", "TOTALS AT END OF PAGE", "20.00", "50.00")
        text(p, 105, 230, "TOTALS AT END OF PERIOD")
        text(p, 305, 244, "Withdrawals ($)")
        text(p, 395, 244, "Deposits ($)")
        text(p, 500, 244, "Balance ($)")
        right(p, 366, 258, "$60.00")
        right(p, 447, 258, "$250.00")
        right(p, 565, 258, "$290.00")
        text(p, 480, 800, "Page 3 of 3")
        doc.new_page(width=595, height=842)  # ANZ may pad the PDF for duplex printing.
    doc.save(path)
    doc.close()
    return path


def cba_statement(path: Path, account="06 0000 12345678", signed=False, bad_closing=False):
    doc = fitz.open()
    p = doc.new_page(width=595, height=842)
    text(p, 40, 40, "Commonwealth Bank of Australia")
    text(p, 40, 60, "Your Statement 1 (Page 1 of 1)")
    text(p, 40, 80, "Account Number " + account)
    text(p, 40, 100, "Statement Period 29 Dec - 16 Jan 2026")
    text(p, 40, 120, "Closing Balance $85.50 CR")
    table(p, 170, "CBA", signed=signed)
    row(p, 190, "29 Dec", "2025 OPENING BALANCE", balance="$100.00 CR", signed=signed)
    row(p, 210, "31 Dec", "SAMPLE CAFE", signed=signed)
    text(p, 15, 210, "X")  # CommBank can print marginal reference marks.
    row(p, 222, "", "Card purchase", "25.00", balance="$75.00 CR", signed=signed)
    row(p, 245, "02 Jan", "Direct Credit REFUND", credit="10.00", balance="$85.00 CR", signed=signed)
    row(p, 265, "16 Jan", "Credit Interest", credit="0.50", balance="$85.50 CR", signed=signed)
    row(p, 285, "16 Jan", "CLOSING BALANCE", balance="$84.50 CR" if bad_closing else "$85.50 CR", signed=signed)
    text(p, 40, 310, "Account Balance Summary")
    for x, label, amount in [(40, "Opening balance", "$100.00 CR"), (170, "Total debits", "$25.00"),
                             (300, "Total credits", "$10.50"), (430, "Closing balance", "$85.50 CR")]:
        text(p, x, 335, label)
        text(p, x, 350, amount)
    doc.save(path)
    doc.close()
    return path


def test_anz_statement_reconciles_across_pages_and_year_boundary(tmp_path):
    path = anz_statement(tmp_path / "download (1).PDF")
    assert dashboard.detect_statement_bank(path) == "anz"
    records, [summary] = dashboard.parse_statement_pdf_with_summary(path, {})
    assert summary["reconciled"]
    assert summary["computed_debits"] == summary["printed_debits"] == 60
    assert summary["computed_credits"] == summary["printed_credits"] == 250
    assert summary["opening_balance"] == 100
    assert summary["closing_balance"] == 290
    assert [record["date"] for record in records] == ["2025-12-30", "2026-01-02", "2026-01-03", "2026-01-10"]
    assert [record["kind"] for record in records] == ["expense", "income", "outgoing_transfer", "incoming_transfer"]
    assert "SAMPLE GROCER" in records[0]["raw_description"]
    assert records[1]["subcategory"] == "Salary"
    assert summary["account_label"].endswith("6789")


@pytest.mark.parametrize("signed", [False, True])
def test_commbank_statement_reconciles_and_categorises_refund(tmp_path, signed):
    path = cba_statement(tmp_path / "statement.pdf", signed=signed)
    assert dashboard.detect_statement_bank(path) == "cba"
    records, [summary] = dashboard.parse_statement_pdf_with_summary(path, {})
    assert summary["reconciled"]
    assert summary["computed_debits"] == summary["printed_debits"] == 25
    assert summary["computed_credits"] == summary["printed_credits"] == 10.5
    assert summary["closing_balance"] == 85.5
    assert [record["kind"] for record in records] == ["expense", "refund", "income"]
    assert records[-1]["subcategory"] == "Interest"


@pytest.mark.parametrize("options", [{"bad_balance": True}, {"wrong_column": True}])
def test_anz_inconsistent_pdf_does_not_reconcile(tmp_path, options):
    path = anz_statement(tmp_path / "statement.pdf", **options)
    _, [summary] = dashboard.parse_statement_pdf_with_summary(path, {})
    assert not summary["reconciled"]


def test_incomplete_anz_statement_is_rejected(tmp_path):
    path = anz_statement(tmp_path / "incomplete.pdf", incomplete=True)
    with pytest.raises(ValueError, match="complete numbered statement"):
        dashboard.parse_statement_pdf_with_summary(path, {})


def test_cba_conflicting_closing_balances_are_rejected(tmp_path):
    path = cba_statement(tmp_path / "statement.pdf", bad_closing=True)
    _, [summary] = dashboard.parse_statement_pdf_with_summary(path, {})
    assert not summary["reconciled"]


def test_commbank_zero_activity_and_nil_totals(tmp_path):
    path = tmp_path / "zero.pdf"
    doc = fitz.open()
    p = doc.new_page(width=595, height=842)
    text(p, 40, 40, "Your Statement 1 (Page 1 of 1)")
    text(p, 40, 60, "Account Number 06 0000 12345678")
    text(p, 40, 80, "Statement Period 1 Jan - 31 Jan 2026")
    text(p, 40, 100, "Closing Balance $20.00 DR")
    text(p, 40, 120, "CommBank App")
    table(p, 145, "CBA")
    row(p, 165, "01 Jan", "OPENING BALANCE", balance="$20.00 DR")
    row(p, 185, "31 Jan", "CLOSING BALANCE", balance="$20.00 DR")
    for x, label, amount in [(40, "Opening balance", "$20.00 DR"), (170, "Total debits", "Nil"),
                             (300, "Total credits", "Nil"), (430, "Closing balance", "$20.00 DR")]:
        text(p, x, 210, label)
        text(p, x, 225, amount)
    doc.save(path)
    doc.close()
    assert dashboard.detect_statement_bank(path) == "cba"
    records, [summary] = dashboard.parse_statement_pdf_with_summary(path, {})
    assert records == []
    assert summary["reconciled"]
    assert summary["opening_balance"] == summary["closing_balance"] == -20
    assert summary["printed_debits"] == summary["printed_credits"] == 0


def test_new_banks_use_same_import_and_archive_workflow(tmp_path, monkeypatch):
    anz_statement(tmp_path / "statement.pdf")
    cba_statement(tmp_path / "statement (1).pdf")
    monkeypatch.chdir(tmp_path)
    monkeypatch.setattr(sys, "argv", ["bank_statement_dashboard.py", "--archive"])
    dashboard.main()
    ledger = pd.read_csv(tmp_path / "bank_transactions.csv")
    assert len(ledger) == 7
    assert ledger.account_id.nunique() == 2
    summaries = json.loads((tmp_path / "statement_reconciliation.json").read_text())
    assert {summary["bank"] for summary in summaries} == {"ANZ", "CBA"}
    assert all(summary["reconciled"] for summary in summaries)
    assert len(list((tmp_path / "archive").iterdir())) == 2
    before = (tmp_path / "bank_transactions.csv").read_bytes()
    dashboard.main()
    assert (tmp_path / "bank_transactions.csv").read_bytes() == before


def test_consecutive_commbank_statements_can_share_boundary_date(tmp_path, monkeypatch):
    cba_statement(tmp_path / "first.pdf")
    next_path = tmp_path / "next.pdf"
    doc = fitz.open()
    p = doc.new_page(width=595, height=842)
    text(p, 40, 40, "Commonwealth Bank of Australia")
    text(p, 40, 60, "Account Number 06 0000 12345678")
    text(p, 40, 80, "Statement Period 16 Jan - 31 Jan 2026")
    text(p, 40, 100, "Closing Balance $80.50 CR")
    table(p, 145, "CBA")
    row(p, 165, "16 Jan", "OPENING BALANCE", balance="$85.50 CR")
    row(p, 185, "18 Jan", "SAMPLE CAFE", debit="5.00", balance="$80.50 CR")
    row(p, 205, "31 Jan", "CLOSING BALANCE", balance="$80.50 CR")
    doc.save(next_path)
    doc.close()
    monkeypatch.chdir(tmp_path)
    monkeypatch.setattr(sys, "argv", ["bank_statement_dashboard.py", "--archive"])
    dashboard.main()
    assert len(pd.read_csv(tmp_path / "bank_transactions.csv")) == 4
    summaries = dashboard.load_reconciliation(tmp_path / "statement_reconciliation.json")
    assert len(summaries) == 2
    assert all(summary["reconciled"] for summary in summaries)
