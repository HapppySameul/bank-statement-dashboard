"""Synthetic coverage of every configured retail issuer and common layout family."""
import sys
from pathlib import Path

import fitz
import pandas as pd
import pytest

import bank_statement_dashboard as dashboard
from bank_profiles import BANK_PROFILES


BRAND_TEXT = {
    "BANKWEST": "Bankwest, a division of Commonwealth Bank of Australia",
    "ST.GEORGE": "St.George Bank - A Division of Westpac Banking Corporation",
    "BANK OF MELBOURNE": "Bank of Melbourne - A Division of Westpac Banking Corporation",
    "BANKSA": "BankSA - A Division of Westpac Banking Corporation",
    "UBANK": "Ubank is a division of National Australia Bank Limited",
    "UP": "Up is a brand of Bendigo and Adelaide Bank Limited",
    "ME": "Members Equity Bank Limited",
    "VIRGIN MONEY": "Virgin Money Australia",
    "SUNCORP": "Suncorp-Metway Ltd",
    "GREAT SOUTHERN BANK": "Great Southern Bank",
    "PEOPLE FIRST BANK": "People First Bank",
    "HERITAGE BANK": "Heritage Bank",
    "PEOPLE'S CHOICE": "People's Choice Credit Union",
    "BANK AUSTRALIA": "Bank Australia Limited",
    "BEYOND BANK": "Beyond Bank Australia",
    "TEACHERS MUTUAL BANK": "Teachers Mutual Bank",
    "P&N BANK": "P&N Bank",
    "IMB BANK": "IMB Bank",
    "NEWCASTLE PERMANENT": "Newcastle Permanent",
    "GREATER BANK": "Greater Bank",
    "BANK OF SYDNEY": "Bank of Sydney",
    "AMP BANK": "AMP Bank Limited",
    "MACQUARIE": "Macquarie Bank Limited",
    "BENDIGO": "Bendigo and Adelaide Bank Limited",
    "NAB": "National Australia Bank Limited",
    "WESTPAC": "Westpac Banking Corporation",
    "CBA": "Commonwealth Bank of Australia",
    "ANZ": "Australia and New Zealand Banking Group Limited",
}


def put(page, x, y, text):
    page.insert_text((x, y), text, fontsize=9)


def right(page, x, y, text):
    put(page, x - fitz.get_text_length(text, fontsize=9), y, text)


def make_pdf(path, bank, *, no_balances=False, bad_totals=False, reverse_columns=False, missing_totals=False):
    doc = fitz.open()
    p = doc.new_page(width=595, height=842)
    put(p, 40, 40, BRAND_TEXT[bank])
    put(p, 40, 60, "Transaction Account Statement")
    put(p, 40, 80, "Page 1 of 1")
    # Test bank-specific date and account labels using invented account IDs.
    if bank == "NAB":
        put(p, 40, 100, "Statement starts 1 January 2026")
        put(p, 40, 114, "Statement ends 31 January 2026")
    elif bank == "BANKWEST":
        put(p, 40, 100, "Period 01 Jan 26 - 31 Jan 26")
    elif bank == "UBANK":
        put(p, 40, 100, "1st Jan 2026 - 31st Jan 2026")
    elif bank == "MACQUARIE":
        put(p, 40, 100, "Statement Period: from 01/01/2026 to 31/01/2026")
    else:
        put(p, 40, 100, "Statement Period 01/01/2026 - 31/01/2026")
    if bank == "MACQUARIE":
        put(p, 40, 130, "BSB")
        put(p, 150, 130, "Account No.")
        put(p, 280, 130, "Account Name")
        put(p, 40, 145, "000-000")
        put(p, 150, 145, "1234-56789")
        put(p, 280, 145, "Example Account")
    else:
        put(p, 40, 130, "BSB Number 000-000")
        account = "123456-7" if bank == "BANKWEST" else "123456789"
        put(p, 40, 145, f"Account Number {account}")
    if bank == "BENDIGO":
        put(p, 40, 170, "Opening balance on 1 Jan 2026")
        put(p, 40, 185, "Withdrawals & debits")
        put(p, 40, 200, "Deposits & credits")
        put(p, 40, 215, "Closing balance on 31 Jan 2026")
    else:
        put(p, 40, 170, "Opening Balance")
        if not missing_totals:
            put(p, 40, 185, "Total money out" if bank == "UBANK" else "Total Debits")
            put(p, 40, 200, "Total money in" if bank == "UBANK" else "Total Credits")
        put(p, 40, 215, "Closing Balance")
    for y, amount in [(170, "$100.00"), (185, "$15.00" if bad_totals else "$10.00"), (200, "$20.00"), (215, "$110.00")]:
        right(p, 565, y, amount)
    put(p, 40, 245, "Date")
    put(p, 150, 245, "Particulars" if bank in ("BANKWEST", "NAB") else "Transaction Details")
    debit_x, credit_x = (448, 365) if reverse_columns else (365, 448)
    put(p, debit_x - 58, 245, "Money out" if bank == "UBANK" else "Debits")
    put(p, credit_x - 58, 245, "Money in" if bank == "UBANK" else "Credits")
    if not no_balances:
        put(p, 500, 245, "Balance")
    put(p, 40, 265, "02JAN26" if bank == "BANKWEST" else "02/01/26")
    put(p, 150, 265, "SAMPLE CAFE")
    right(p, debit_x, 265, "10.00")
    if not no_balances:
        right(p, 565, 265, "90.00")
    put(p, 40, 285, "03JAN26" if bank == "BANKWEST" else "03/01/26")
    put(p, 150, 285, "SALARY")
    right(p, credit_x, 285, "20.00")
    if not no_balances:
        right(p, 565, 285, "110.00")
    doc.save(path)
    doc.close()
    return path


@pytest.mark.parametrize("bank", list(BANK_PROFILES))
def test_every_registered_bank_can_import_standard_layout(tmp_path, bank):
    assert set(BRAND_TEXT) == set(BANK_PROFILES)
    path = make_pdf(tmp_path / "download (2).pdf", bank)
    assert dashboard.detect_statement_bank(path) == bank.lower()
    rows, [summary] = dashboard.parse_statement_pdf_with_summary(path, {})
    assert summary["reconciled"], bank
    assert summary["bank"] == bank
    assert summary["transaction_count"] == 2
    assert summary["computed_debits"] == 10
    assert summary["computed_credits"] == 20
    assert [row["kind"] for row in rows] == ["expense", "income"]
    assert [row["date"] for row in rows] == ["2026-01-02", "2026-01-03"]


def test_statement_with_no_running_balances_requires_both_printed_totals(tmp_path):
    path = make_pdf(tmp_path / "statement.pdf", "AMP BANK", no_balances=True)
    rows, [summary] = dashboard.parse_statement_pdf_with_summary(path, {})
    assert summary["reconciled"]
    assert len(rows) == 2
    path = make_pdf(tmp_path / "incorrect.pdf", "AMP BANK", no_balances=True, bad_totals=True)
    _, [summary] = dashboard.parse_statement_pdf_with_summary(path, {})
    assert not summary["reconciled"]
    path = make_pdf(tmp_path / "missing-totals.pdf", "AMP BANK", no_balances=True, missing_totals=True)
    with pytest.raises(ValueError, match="require both printed"):
        dashboard.parse_statement_pdf_with_summary(path, {})


def test_reverse_order_amount_columns(tmp_path):
    path = make_pdf(tmp_path / "statement.pdf", "MACQUARIE", reverse_columns=True)
    rows, [summary] = dashboard.parse_statement_pdf_with_summary(path, {})
    assert summary["reconciled"]
    assert rows[0]["debit"] == 10
    assert rows[1]["credit"] == 20


def test_up_grouped_statement(tmp_path):
    path = tmp_path / "up.pdf"
    doc = fitz.open()
    p = doc.new_page(width=595, height=842)
    put(p, 40, 40, "Up is a brand of Bendigo and Adelaide Bank Limited")
    put(p, 40, 60, "January 2026 Statement")
    put(p, 40, 80, "BSB 633 123")
    put(p, 40, 95, "Account 123456789")
    put(p, 40, 120, "Opening Balance $100.00")
    put(p, 40, 135, "Money In Money Out Saved")
    put(p, 40, 150, "Closing Balance $110.00 +$20.00 $10.00 $0.00")
    put(p, 40, 190, "Friday, 2nd Jan")
    put(p, 40, 210, "9:30am SAMPLE CAFE Mastercard Purchase")
    right(p, 565, 210, "$10.00")
    put(p, 40, 240, "Saturday, 3rd Jan")
    put(p, 40, 260, "10:30am SALARY Direct Credit")
    right(p, 565, 260, "+$20.00")
    doc.save(path)
    doc.close()
    rows, [summary] = dashboard.parse_statement_pdf_with_summary(path, {})
    assert summary["reconciled"]
    assert len(rows) == 2
    assert summary["bank"] == "UP"
    assert rows[0]["debit"] == 10
    assert rows[1]["credit"] == 20


def test_many_banks_import_into_separate_accounts_and_archive(tmp_path, monkeypatch):
    for bank in BANK_PROFILES:
        make_pdf(tmp_path / f"{bank}.pdf", bank)
    monkeypatch.chdir(tmp_path)
    monkeypatch.setattr(sys, "argv", ["bank_statement_dashboard.py", "--archive"])
    dashboard.main()
    ledger = pd.read_csv(tmp_path / "bank_transactions.csv")
    assert len(ledger) == len(BANK_PROFILES) * 2
    assert ledger.account_id.nunique() == len(BANK_PROFILES)
    assert len(list((tmp_path / "archive").glob("*.pdf"))) == len(BANK_PROFILES)
    assert all(summary["reconciled"] for summary in dashboard.load_reconciliation(tmp_path / "statement_reconciliation.json"))


def test_check_is_read_only_even_for_unreconciled_pdfs(tmp_path, monkeypatch, capsys):
    valid = make_pdf(tmp_path / "good.pdf", "MACQUARIE")
    invalid = make_pdf(tmp_path / "bad.pdf", "NAB", bad_totals=True)
    monkeypatch.chdir(tmp_path)
    monkeypatch.setattr(sys, "argv", ["bank_statement_dashboard.py", "--check", "--statement-file", str(valid), str(invalid)])
    with pytest.raises(SystemExit) as exc:
        dashboard.main()
    assert exc.value.code == 1
    output = capsys.readouterr().out
    assert "Ready: good.pdf" in output
    assert "Needs attention: bad.pdf" in output
    assert {path.name for path in tmp_path.iterdir()} == {"good.pdf", "bad.pdf"}


def test_bank_names_in_transaction_descriptions_do_not_override_issuer(tmp_path):
    path = make_pdf(tmp_path / "westpac.pdf", "WESTPAC")
    with fitz.open(path) as doc:
        doc[0].insert_text((40, 780), "Payment from Bank of Melbourne")
        updated = tmp_path / "westpac-with-transfer.pdf"
        doc.save(updated)
    assert dashboard.detect_statement_bank(updated) == "westpac"
