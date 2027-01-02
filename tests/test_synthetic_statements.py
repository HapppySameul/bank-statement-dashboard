"""Parser and import tests that use generated sample statements, not private data."""

import json
import re
import sys
from collections import Counter
from pathlib import Path

import pandas as pd
import pytest

import bank_statement_dashboard
from bank_statement_dashboard import (
    DASHBOARD_SECURITY_HEADERS,
    detect_statement_bank,
    infer_category,
    parse_statement_pdf_with_summary,
)
from statement_fixtures import (
    write_hsbc_multi_account_statement,
    write_hsbc_statement,
    write_boq_statement,
    write_sample_boq_statement,
    write_sample_hsbc_statement,
    write_sample_ing_statement,
    write_unrelated_pdf,
)


ROOT = Path(__file__).resolve().parents[1]


@pytest.fixture
def hsbc(tmp_path):
    path = write_sample_hsbc_statement(tmp_path / "hsbc_sample.pdf")
    return parse_statement_pdf_with_summary(path, {})


@pytest.fixture
def ing(tmp_path):
    path = write_sample_ing_statement(tmp_path / "ing_sample.pdf")
    return parse_statement_pdf_with_summary(path, {})


def test_hsbc_periods_reconcile_to_printed_totals(hsbc):
    records, summaries = hsbc
    assert len(summaries) == 2
    assert len(records) == sum(summary["transaction_count"] for summary in summaries) == 10
    for summary in summaries:
        assert summary["reconciled"]
        assert summary["debit_difference"] == 0
        assert summary["credit_difference"] == 0
        assert summary["balance_difference"] == 0


def test_hsbc_statement_with_several_accounts_reconciles_across_all_of_them(tmp_path):
    path = write_hsbc_multi_account_statement(
        tmp_path / "hsbc_multi_account.pdf",
        "24 Sep 2026 TO 23 Oct 2026",
        [
            (100.00, [("25 Sep", "TRANSFER TO SAVINGS", "40.00", None)]),
            (0.00, [("25 Sep", "TRANSFER FROM EVERYDAY", None, "40.00")]),
            (
                250.00,
                [
                    ("26 Sep", "SAMPLE GROCER", "12.50", None),
                    ("", "SAMPLE CAFE", "4.50", None),
                    ("30 Sep", "SAMPLE REFUND", None, "7.00"),
                ],
            ),
        ],
    )

    records, summaries = parse_statement_pdf_with_summary(path, {})

    assert len(records) == 5
    assert len(summaries) == 1
    summary = summaries[0]
    assert summary["reconciled"]
    assert summary["printed_debits"] == summary["computed_debits"] == 57.00
    assert summary["printed_credits"] == summary["computed_credits"] == 47.00
    assert summary["opening_balance"] == 350.00
    assert summary["closing_balance"] == 340.00
    assert summary["balance_difference"] == 0


def test_hsbc_year_rollover_is_resolved_per_statement_period(hsbc):
    records, _ = hsbc
    dates = [record["date"] for record in records]
    assert min(dates) == "2025-12-20"
    assert max(dates) == "2026-02-03"
    assert "2026-01-05" in dates
    assert not any(value.startswith("2025-01") or value.startswith("2026-12") for value in dates)


def test_hsbc_reference_numbers_are_not_parsed_as_amounts(hsbc):
    records, _ = hsbc
    assert not any(record["amount"] in {1111.0, 2222.0} for record in records)
    costco = next(record for record in records if record["date"] == "2025-12-20")
    assert costco["debit"] == 120.95
    assert costco["raw_description"].endswith("Ref 1111")


def test_hsbc_debits_credits_and_transfers_are_preserved(hsbc):
    records, _ = hsbc
    kinds = Counter(record["kind"] for record in records)
    assert kinds["expense"] == 6
    assert kinds["cashback"] == 1
    assert kinds["incoming_transfer"] == 2
    assert kinds["outgoing_transfer"] == 1
    assert any(record["debit"] == 2000.0 and record["kind"] == "outgoing_transfer" for record in records)
    assert any(record["credit"] == 2000.0 and record["kind"] == "incoming_transfer" for record in records)
    rent = next(record for record in records if record["merchant"] == "Rent payment")
    assert rent["kind"] == "expense" and rent["category"] == "Housing & Rent"


def test_hsbc_identical_purchases_keep_distinct_ids_and_parsing_is_idempotent(tmp_path, hsbc):
    records, _ = hsbc
    mcdonalds = [record for record in records if record["merchant"] == "MCDONALDS SAMPLEVILLE"]
    assert len(mcdonalds) == 2
    assert len({record["transaction_id"] for record in records}) == len(records)

    again = write_sample_hsbc_statement(tmp_path / "hsbc_sample.pdf")
    second_records, _ = parse_statement_pdf_with_summary(again, {})
    assert [record["transaction_id"] for record in records] == [
        record["transaction_id"] for record in second_records
    ]


def test_records_have_auditable_category_metadata(hsbc, ing):
    records = hsbc[0] + ing[0]
    assert all(0 <= float(record["confidence"]) <= 1 for record in records)
    assert all(record["category_source"] and record["rule_id"] for record in records)
    assert all(record["review_status"] in {"auto", "review", "reviewed"} for record in records)
    unmatched = [record for record in records if record["category"] == "Uncategorised"]
    assert {record["merchant"] for record in unmatched} == {"COSTCO SAMPLEVILLE", "MYSTERY SHOP"}
    assert all(record["review_status"] == "review" for record in unmatched)


def test_ing_statement_reconciles_from_balances(ing):
    records, summaries = ing
    assert len(summaries) == 1
    summary = summaries[0]
    assert summary["reconciled"]
    assert summary["opening_balance"] == 250.0
    assert summary["closing_balance"] == 3204.8
    assert summary["computed_credits"] == 3500.0
    assert summary["computed_debits"] == 545.2
    assert [record["kind"] for record in records] == [
        "incoming_transfer",
        "expense",
        "outgoing_transfer",
        "income",
    ]


def test_category_aliases_and_word_boundaries():
    config = {
        "version": 2,
        "manual_overrides": {},
        "aliases": [
            {"match": "ww metro", "category": "Groceries", "subcategory": "Supermarket"},
        ],
    }
    mcdonalds = infer_category("MCDONALDS SAMPLEVILLE", 1.49, "EFTPOS VISA AUD MCDONALDS SAMPLEVILLE", config)
    woolworths_metro = infer_category("WW METRO", 20.0, "EFTPOS VISA AUD WW METRO CNR MAIN ST", config)
    # "gas" must not match inside an unrelated word such as "vegas".
    vegas = infer_category("VEGAS BURGERS", 18.0, "EFTPOS VISA AUD VEGAS BURGERS", config)
    assert mcdonalds["category"] == "Dining & Takeaway"
    assert woolworths_metro["category"] == "Groceries"
    assert woolworths_metro["category_source"] == "merchant_alias"
    assert vegas["category"] != "Utilities"


def test_bank_detection(tmp_path):
    assert detect_statement_bank(write_sample_hsbc_statement(tmp_path / "a.pdf")) == "hsbc"
    assert detect_statement_bank(write_sample_ing_statement(tmp_path / "b.pdf")) == "ing"
    assert detect_statement_bank(write_unrelated_pdf(tmp_path / "c.pdf")) is None
    assert detect_statement_bank(write_sample_boq_statement(tmp_path / "d.pdf")) == "boq"


def test_boq_statement_reconciles_every_row_and_resolves_the_year(tmp_path):
    categories = {"rule_patterns": {"income_salary": [r"\bacme payroll\b"]}}
    records, (summary,) = parse_statement_pdf_with_summary(write_sample_boq_statement(tmp_path / "boq.pdf"), categories)

    assert summary["bank"] == "BOQ" and summary["account_name"] == "Future Saver"
    assert summary["reconciled"] and summary["mismatched_rows"] == 0
    assert summary["closing_balance"] == pytest.approx(3762.34)
    assert [row["date"] for row in records] == ["2025-12-14", "2025-12-20", "2025-12-31", "2026-01-05"]
    assert [row["kind"] for row in records] == ["income", "unknown", "income", "unknown"]
    assert (records[0]["category"], records[0]["subcategory"]) == ("Income", "Salary")
    assert (records[2]["category"], records[2]["subcategory"]) == ("Income", "Interest")
    # Continuation lines join the description; notes further down the page do not.
    assert records[1]["raw_description"] == "To: Everyday Account 123456789"
    assert records[3]["raw_description"] == "From: Everyday Account 123456789"
    assert records[1]["merchant"] == "Everyday Account"


def test_boq_row_with_a_wrong_running_balance_does_not_reconcile(tmp_path):
    path = write_sample_boq_statement(tmp_path / "boq.pdf", misprinted_balance_row=1)
    _, (summary,) = parse_statement_pdf_with_summary(path, {})

    assert summary["mismatched_rows"] == 1
    assert not summary["reconciled"]


def test_account_aware_import_and_archive(tmp_path, monkeypatch):
    period = "10 Dec 2025 - 09 Jan 2026"
    # Same date, description and amount in two legitimate bank accounts.
    rows = [("14-Dec", "Bonus Interest", None, "12.34")]
    write_boq_statement(tmp_path / "statement.pdf", period, 100.0, rows,
                        account_number="123456789")
    write_boq_statement(tmp_path / "statement (1).PDF", period, 0.0, rows,
                        account_name="Everyday Account", account_number="987654321", credit_x=368)
    monkeypatch.chdir(tmp_path)
    monkeypatch.setattr(sys, "argv", ["bank_statement_dashboard.py", "--archive"])
    bank_statement_dashboard.main()

    history = pd.read_csv(tmp_path / "bank_transactions.csv")
    assert len(history) == history.transaction_id.nunique() == history.account_id.nunique() == 2
    summaries = json.loads((tmp_path / "statement_reconciliation.json").read_text())
    assert len(summaries) == 2 and all(item["reconciled"] for item in summaries)
    assert all(item["account_currency"] == "AUD" for item in summaries)
    assert all(item["computed_credits"] == 12.34 for item in summaries)
    assert len(list((tmp_path / "archive").iterdir())) == 2
    assert not bank_statement_dashboard.discover_statement_files(tmp_path)

    # A re-download, even with different PDF bytes/name, is deduplicated by
    # account and validated transaction content.
    write_boq_statement(tmp_path / "statement (2).pdf", period, 100.0, rows,
                        account_number="123456789")
    before = (tmp_path / "bank_transactions.csv").read_bytes()
    bank_statement_dashboard.main()
    assert (tmp_path / "bank_transactions.csv").read_bytes() == before
    assert len(list((tmp_path / "archive").iterdir())) == 3


def test_hsbc_identified_accounts_reconcile_independently(tmp_path):
    path = write_hsbc_multi_account_statement(
        tmp_path / "multiple.pdf", "01 Apr 2026 TO 30 Apr 2026",
        [(100.0, [("02 Apr", "TRANSFER TO SAVINGS", "10.00", None)]),
         (50.0, [("02 Apr", "TRANSFER FROM EVERYDAY", None, "10.00")])],
        account_numbers=["123456789", "987654321"],
    )
    records, summaries = parse_statement_pdf_with_summary(path, {})
    assert len(summaries) == 2 and all(item["reconciled"] for item in summaries)
    assert all(item["account_currency"] == "AUD" for item in summaries)
    assert len({row["account_id"] for row in records}) == 2
    assert sorted(item["closing_balance"] for item in summaries) == [60, 90]


def test_selected_downloads_with_same_filename_are_copied_and_archived(tmp_path, monkeypatch):
    root = tmp_path / "data"
    root.mkdir()
    paths = []
    for index, number in enumerate(["123456789", "987654321"]):
        download = tmp_path / f"download-{index}"
        download.mkdir()
        paths.append(write_hsbc_multi_account_statement(
            download / "Statement.pdf", "01 Apr 2026 TO 30 Apr 2026",
            [(100.0, [("02 Apr", "SAMPLE GROCER", "10.00", None)])],
            account_numbers=[number],
        ))
    monkeypatch.chdir(root)
    monkeypatch.setattr(sys, "argv", ["bank_statement_dashboard.py", "--archive",
                                     "--copy-statements", *map(str, paths)])
    bank_statement_dashboard.main()
    assert all(path.exists() for path in paths)
    assert len(list((root / "archive").iterdir())) == 2
    assert not bank_statement_dashboard.discover_statement_files(root)
    history = pd.read_csv(root / "bank_transactions.csv")
    assert history.account_id.nunique() == history.transaction_id.nunique() == 2


def test_legacy_combined_account_summary_migrates_without_replacing_ids(tmp_path, monkeypatch):
    path = write_hsbc_multi_account_statement(
        tmp_path / "historical.pdf", "01 Apr 2026 TO 30 Apr 2026",
        [(100.0, [("02 Apr", "SAMPLE GROCER", "10.00", None)]),
         (100.0, [("02 Apr", "SAMPLE GROCER", "10.00", None)])],
        account_numbers=["123456789", "987654321"],
    )
    records, summaries = parse_statement_pdf_with_summary(path, {})
    for record in records:
        record.pop("account_id")
    bank_statement_dashboard.assign_transaction_ids(records)
    pd.DataFrame(records).to_csv(tmp_path / "bank_transactions.csv", index=False)
    original_ids = [row["transaction_id"] for row in records]
    aggregate = {key: value for key, value in summaries[0].items()
                 if key not in ("account_id", "account_label")}
    for field in ("opening_balance", "closing_balance", "printed_debits", "printed_credits",
                  "computed_debits", "computed_credits", "transaction_count"):
        aggregate[field] = sum(item[field] for item in summaries)
    bank_statement_dashboard.save_reconciliation(tmp_path / "statement_reconciliation.json", [aggregate])
    bank_statement_dashboard.save_import_log(tmp_path / "statement_import_log.json", {
        "version": 1, "files": {bank_statement_dashboard.file_sha256(path): {
            "status": "validated_and_appended", "transaction_count": len(records),
        }},
    })
    run_import(monkeypatch, tmp_path)
    history = pd.read_csv(tmp_path / "bank_transactions.csv")
    assert history.transaction_id.tolist() == original_ids
    assert history.account_id.nunique() == 2
    assert len(bank_statement_dashboard.load_reconciliation(tmp_path / "statement_reconciliation.json")) == 2


def test_interrupted_import_recovers_before_archiving(tmp_path, monkeypatch):
    statement = write_sample_boq_statement(tmp_path / "statement.pdf")
    monkeypatch.chdir(tmp_path)
    monkeypatch.setattr(sys, "argv", ["bank_statement_dashboard.py", "--archive"])
    copyfile = bank_statement_dashboard.shutil.copyfile

    def interrupted_copy(source, destination):
        if Path(source).name == "reconciliation.json":
            raise OSError("simulated interruption")
        return copyfile(source, destination)

    with monkeypatch.context() as interrupted:
        interrupted.setattr(bank_statement_dashboard.shutil, "copyfile", interrupted_copy)
        with pytest.raises(OSError, match="simulated interruption"):
            bank_statement_dashboard.main()
    assert statement.exists()
    assert (tmp_path / ".pending-statement-import").exists()
    bank_statement_dashboard.main()
    assert not statement.exists()
    assert len(pd.read_csv(tmp_path / "bank_transactions.csv")) == 4
    assert not (tmp_path / ".pending-statement-import").exists()


def run_import(monkeypatch, folder: Path) -> None:
    monkeypatch.chdir(folder)
    monkeypatch.setattr(sys, "argv", ["bank_statement_dashboard.py", "--statement-dir", "."])
    bank_statement_dashboard.main()


def test_monthly_import_appends_new_statements_and_skips_unrelated_pdfs(tmp_path, monkeypatch, capsys):
    write_sample_hsbc_statement(tmp_path / "hsbc_2026-02.pdf")
    write_sample_ing_statement(tmp_path / "ing_2026-03.pdf")
    write_unrelated_pdf(tmp_path / "coffee_grinder_receipt.pdf")

    run_import(monkeypatch, tmp_path)
    output = capsys.readouterr().out
    assert "Imported 2 new PDF(s)" in output
    assert "Skipped coffee_grinder_receipt.pdf: not a recognised bank statement" in output

    history = pd.read_csv(tmp_path / "bank_transactions.csv")
    assert len(history) == 14
    import_log = json.loads((tmp_path / "statement_import_log.json").read_text(encoding="utf-8"))
    assert sorted(entry["source_file"] for entry in import_log["files"].values()) == [
        "hsbc_2026-02.pdf",
        "ing_2026-03.pdf",
    ]
    reconciliation = json.loads((tmp_path / "statement_reconciliation.json").read_text(encoding="utf-8"))
    assert len(reconciliation) == 3 and all(item["reconciled"] for item in reconciliation)
    dashboard = (tmp_path / "index.html").read_text(encoding="utf-8")
    assert '<meta name="robots" content="noindex, nofollow, noarchive">' in dashboard
    assert '<meta name="referrer" content="no-referrer">' in dashboard

    csv_before = (tmp_path / "bank_transactions.csv").read_bytes()
    run_import(monkeypatch, tmp_path)
    output = capsys.readouterr().out
    assert "No new statements found; transaction CSV left unchanged" in output
    assert "Skipped 2 previously imported PDF(s)" in output
    assert (tmp_path / "bank_transactions.csv").read_bytes() == csv_before


def test_unreconciled_statement_stops_the_import_without_touching_the_ledger(tmp_path, monkeypatch):
    statement = write_sample_ing_statement(tmp_path / "ing_2026-03.pdf")
    run_import(monkeypatch, tmp_path)
    csv_before = (tmp_path / "bank_transactions.csv").read_bytes()

    write_hsbc_statement(
        tmp_path / "hsbc_2026-04.pdf",
        [("01 Apr 2026 TO 30 Apr 2026", 10.0, [("02 Apr", "EFTPOS VISA AUD SHOP 12345678", "1.00", None)])],
        misprinted_debits=5.0,
    )

    with pytest.raises(ValueError, match="did not reconcile"):
        run_import(monkeypatch, tmp_path)
    assert (tmp_path / "bank_transactions.csv").read_bytes() == csv_before
    assert statement.exists()


def test_cloudflare_headers_file_matches_dashboard_security_headers():
    lines = [
        line.strip()
        for line in (ROOT / "deploy" / "_headers").read_text(encoding="utf-8").splitlines()
        if line.strip() and not line.lstrip().startswith("#")
    ]
    assert lines[0] == "/*"
    headers = dict(line.split(": ", 1) for line in lines[1:])
    assert headers == DASHBOARD_SECURITY_HEADERS


def test_cloudflare_only_publishes_the_dashboard():
    config = json.loads(
        "\n".join(
            line
            for line in (ROOT / "deploy" / "wrangler.jsonc").read_text(encoding="utf-8").splitlines()
            if not line.lstrip().startswith("//")
        )
    )
    assert config["assets"] == {"directory": "./site"}
    launcher = (ROOT / "Dashboard.command").read_text(encoding="utf-8")
    assert "rm -rf deploy/site" in launcher
    assert 'cp "$DATA/index.html" deploy/_headers deploy/site/' in launcher
    assert "--config deploy/wrangler.jsonc" in launcher
    ignored = (ROOT / ".gitignore").read_text(encoding="utf-8").splitlines()
    for private in ("data/", "index.html", "site/"):
        assert private in ignored


def test_dashboard_labels_each_statement_and_transaction_with_its_account(tmp_path, hsbc, ing):
    hsbc_records, hsbc_summaries = hsbc
    ing_records, ing_summaries = ing
    assert {item["bank"] for item in hsbc_summaries} == {"HSBC"}
    assert {item["bank"] for item in ing_summaries} == {"ING"}

    # Reconciliation files written before summaries recorded their bank.
    legacy = [{key: value for key, value in item.items() if key != "bank"} for item in hsbc_summaries + ing_summaries]
    assert [bank_statement_dashboard.statement_account(item) for item in legacy] == ["HSBC"] * len(hsbc_summaries) + ["ING"]

    output = tmp_path / "index.html"
    bank_statement_dashboard.build_dashboard(pd.DataFrame(hsbc_records + ing_records), output, legacy)
    dashboard = output.read_text(encoding="utf-8")
    for heading in ("Income statement", "Statement register", "Recurring payments", "Account balance", "Transaction drill-down"):
        assert heading in dashboard
    # Charts are tapped for details rather than zoomed.
    assert "layout.dragmode=false" in dashboard and "scrollZoom:false" in dashboard
    assert 'id="sheet"' in dashboard and "plotly_click" in dashboard
    assert "HSBC and ING" in dashboard
    # Every template placeholder was filled in.
    assert not re.search(r"__[A-Z_]+__", dashboard.split("<script>", 2)[0])
    embedded = dashboard.split("const transactions = ", 1)[1].split(";\n", 1)[0]
    accounts = Counter(item["account"] for item in json.loads(embedded))
    assert accounts == {"HSBC": len(hsbc_records), "ING": len(ing_records)}


@pytest.mark.parametrize("blank_rows,reconciled", [((0,), True), ((0, 1), False)])
def test_boq_blank_running_balance_only_valid_at_zero(tmp_path, blank_rows, reconciled):
    path = write_boq_statement(
        tmp_path / "statement.pdf", "01 Jan 2026 - 31 Jan 2026", 20,
        [("03-Jan", "Sample debit", "20.00", None),
         ("04-Jan", "Sample credit", None, "10.00")],
        blank_balance_rows=blank_rows,
    )
    rows, (summary,) = parse_statement_pdf_with_summary(path, {})
    assert len(rows) == 2
    assert summary["blank_zero_balances"] == 1
    assert summary["reconciled"] is reconciled


def test_boq_reciprocal_import_and_edit(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    monkeypatch.setattr(sys, "argv", ["bank_statement_dashboard.py", "--archive"])
    period = "01 Jan 2026 - 31 Jan 2026"
    ledger = tmp_path / "bank_transactions.csv"
    reports = tmp_path / "statement_reconciliation.json"
    output = tmp_path / "index.html"
    write_boq_statement(tmp_path / "a.pdf", period, 100,
                        [("05-Jan", "To: Everyday Account\n987654321", "10.01", None),
                         ("06-Jan", "Base Interest", None, "0.01")], account_number="123456789")
    bank_statement_dashboard.main()
    first = pd.read_csv(ledger)
    assert first.kind.tolist() == ["unknown", "income"]
    assert first.subcategory.tolist() == ["Check transfer", "Interest"]
    write_boq_statement(tmp_path / "b.pdf", period, 0,
                        [("05-Jan", "From: Future Saver\n123456789", None, "10.01")],
                        account_name="Everyday Account", account_number="987654321")
    bank_statement_dashboard.main()
    history = pd.read_csv(ledger)
    assert history.kind.tolist() == ["outgoing_transfer", "income", "incoming_transfer"]
    assert history.signed_amount.tolist() == [-10.01, 0.01, 10.01]
    assert history.transaction_id[:2].tolist() == first.transaction_id.tolist()
    summaries = json.loads(reports.read_text())
    assert len(summaries) == 2 and all(s["reconciled"] for s in summaries)
    assert sorted(s["closing_balance"] for s in summaries) == [10.01, 90.0]
    paths = ledger, tmp_path / "merchant_categories.json", reports, output
    undo = {}
    change = bank_statement_dashboard.update_transaction_category(
        *paths, history.transaction_id[2], "Income", undo=undo)
    assert change["updated_count"] == 1
    peer, = change["transfer_updates"]
    assert peer["transaction_id"] == history.transaction_id[0] and peer["kind"] == "unknown"
    bank_statement_dashboard.main()
    edited = pd.read_csv(ledger)
    assert edited.kind[0] == "unknown"
    assert edited.category[2] == "Income" and edited.category_source[2] == "dashboard_manual"
    assert json.loads(reports.read_text()) == summaries
    restored = bank_statement_dashboard.update_transaction_category(
        *paths, "", "", undo=undo, undo_token=change["undo_token"])
    assert {r["kind"] for r in restored["rows"]} == {"incoming_transfer", "outgoing_transfer"}
    pd.testing.assert_frame_equal(history, pd.read_csv(ledger))
    bank_statement_dashboard.update_transaction_category(*paths, history.transaction_id[2], "Uncategorised")
    assert pd.read_csv(ledger).kind.tolist() == ["unknown", "income", "unknown"]


def test_boq_pending_merchant_edit_respects_direction(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    monkeypatch.setattr(sys, "argv", ["bank_statement_dashboard.py", "--archive"])
    write_boq_statement(tmp_path / "a.pdf", "01 Jan 2026 - 31 Jan 2026", 100,
                        [("05-Jan", "To: OTHER", "10.01", None), ("06-Jan", "From: OTHER", None, "10.01")],
                        account_number="123456789")
    bank_statement_dashboard.main()
    ledger = tmp_path / "bank_transactions.csv"
    result = bank_statement_dashboard.update_transaction_category(
        ledger, tmp_path / "merchant_categories.json", tmp_path / "statement_reconciliation.json",
        tmp_path / "index.html", pd.read_csv(ledger).transaction_id[1], "Income", apply_to_merchant=True)
    assert result["updated_count"] == 1
    assert pd.read_csv(ledger).category.tolist() == ["Uncategorised", "Income"]


@pytest.mark.parametrize("case", ["same", "date", "amount", "direction", "suffix", "duplicate",
                                  "salary_competitor", "reference", "reference_conflict", "manual"])
def test_boq_legacy_ambiguity_is_pending(case):
    account = lambda number: bank_statement_dashboard.account_details("BOQ", number)["account_id"]
    sender, recipient = account("123456789"), account("987654321")
    statements = [dict(bank="BOQ", account_id=a, account_label="Test", statement_start="2026-01-01",
                       statement_end="2026-01-31", reconciled=True) for a in (sender, recipient)]
    debit = dict(account_id=sender, raw_description="To: Everyday Account 987654321",
                 transaction_id="a", date="2026-01-05", signed_amount=-10, kind="outgoing_transfer",
                 category="Transfers", category_source="system", rule_id="transaction_direction", review_status="auto")
    credit = dict(debit, account_id=recipient, raw_description="From: Future Saver 123456789",
                  transaction_id="b", signed_amount=10, kind="incoming_transfer")
    rows = [debit, credit]
    if case == "same":
        credit["account_id"] = sender
        debit["raw_description"] = "To: Everyday Account 123456789"
    elif case == "date":
        credit["date"] = "2026-01-06"
    elif case == "amount":
        credit["signed_amount"] = 10.01
    elif case == "direction":
        credit["signed_amount"] = -10
    elif case == "suffix":
        credit["raw_description"] = "From: Future Saver 999996789"
    elif case in ("duplicate", "salary_competitor"):
        rows.append(dict(credit, transaction_id="c"))
        if case == "salary_competitor":
            rows[-1].update(category="Income", category_source="local_rule", rule_id="income_salary", kind="income")
    elif case.startswith("reference"):
        for row in rows:
            row["raw_description"] += " Ref ABC123-A" if case == "reference" else " Ref ABC123 Trace XYZ789"
    else:
        credit.update(category="Income", category_source="dashboard_manual", review_status="reviewed")
    result = bank_statement_dashboard._dashboard_records(pd.DataFrame(rows), statements)
    for original, row in zip(rows, result):
        if original["category_source"] == "system":
            assert (row["kind"], row["review_status"]) == ("unknown", "review")
        else:
            assert row["category"] == "Income"
        assert row["signed_amount"] == original["signed_amount"]
