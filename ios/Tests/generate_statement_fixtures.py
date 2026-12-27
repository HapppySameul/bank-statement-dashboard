"""Generate fictional PDFs with the same source builders used by the desktop tests."""
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(root / "src"), str(root / "tests")]

import fitz
from statement_fixtures import (
    write_hsbc_multi_account_statement,
    write_sample_hsbc_statement,
    write_sample_ing_statement,
)
from test_bank_profiles import BRAND_TEXT, make_pdf, test_up_grouped_statement
from test_investment_statements import betashares_statement, ibkr_statement
from test_retail_statements import (
    anz_statement, cba_statement, row, table, test_commbank_zero_activity_and_nil_totals, text,
)


def generate(out):
    out.mkdir(parents=True, exist_ok=True)
    for bank in BRAND_TEXT:
        make_pdf(out / f"{bank}.pdf", bank)
    for name, options in {
        "reverse": {"reverse_columns": True},
        "bad-total": {"no_balances": True, "bad_totals": True},
        "missing": {"no_balances": True, "missing_totals": True},
        "printed-only": {"no_balances": True},
    }.items():
        make_pdf(out / f"{name}.pdf", "ANZ", **options)
    for name, options in {
        "anz-multi": {}, "anz-bad": {"wrong_column": True}, "anz-incomplete": {"incomplete": True},
    }.items():
        anz_statement(out / f"{name}.pdf", **options)
    cba_statement(out / "cba-signed.pdf", signed=True)
    cba_statement(out / "cba-bad.pdf", signed=True, bad_closing=True)
    grouped = out / "grouped"
    grouped.mkdir(exist_ok=True)
    test_up_grouped_statement(grouped)
    (grouped / "up.pdf").replace(out / "up-grouped.pdf")
    grouped.rmdir()
    test_commbank_zero_activity_and_nil_totals(out)
    with fitz.open() as next_period:
        page = next_period.new_page(width=595, height=842)
        text(page, 40, 40, "Commonwealth Bank of Australia")
        text(page, 40, 60, "Account Number 06 0000 12345678")
        text(page, 40, 80, "Statement Period 16 Jan - 31 Jan 2026")
        text(page, 40, 100, "Closing Balance $80.50 CR")
        table(page, 145, "CBA")
        row(page, 165, "16 Jan", "OPENING BALANCE", balance="$85.50 CR")
        row(page, 185, "18 Jan", "SAMPLE CAFE", debit="5.00", balance="$80.50 CR")
        row(page, 205, "31 Jan", "CLOSING BALANCE", balance="$80.50 CR")
        next_period.save(out / "cba-next.pdf")
    write_sample_ing_statement(out / "ING.pdf")
    write_sample_hsbc_statement(out / "HSBC.pdf")
    write_hsbc_multi_account_statement(out / "hsbc-multi.pdf", "01 Jan 2026 TO 31 Jan 2026", [
        (100, [("02 Jan", "SAMPLE CAFE", "12.34", None)]),
        (150, [("03 Jan", "SAMPLE CREDIT", None, "15.44")]),
    ], account_numbers=["123456789", "987654321"])
    betashares_statement(out / "beta-cash.pdf")
    with fitz.open(out / "beta-cash.pdf") as document:
        document.delete_page(1)
        page = document.new_page(pno=1, width=595, height=842)
        text(page, 40, 50, "Account value as at 30 June 2026")
        for y, label, amounts in [
            (80, "Cash account balance", ["40.00", "0.00", "40.00"]),
            (100, "Sample Index Fund (EXM)", ["60.00", "0.50", "59.50"]),
            (120, "Total account value", ["100.00", "99.50"]),
        ]:
            text(page, 40, y, label)
            for x, amount in zip((360, 430, 500), amounts):
                text(page, x, y, amount)
        text(page, 260, 100, "3.50")
        document.save(out / "Betashares.pdf")
    betashares_statement(out / "beta-bad.pdf", closing="105.00")
    ibkr_statement(out / "IBKR.pdf")
    ibkr_statement(out / "ibkr-bad.pdf", ending="110.00")
    locked = out / "locked"
    locked.mkdir(exist_ok=True)
    for bank in ("ANZ", "UP", "ING"):
        destination = out / "encrypted.pdf" if bank == "ANZ" else locked / f"{bank}.pdf"
        with fitz.open(out / f"{bank}.pdf") as document:
            document.save(destination, encryption=fitz.PDF_ENCRYPT_AES_256,
                          owner_pw="fictional-owner-password", user_pw="fictional-user-password")


if __name__ == "__main__":
    generate(Path(sys.argv[1]))
