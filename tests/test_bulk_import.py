"""Bulk import deduplication, overlapping coverage, and per-file reporting."""
import json
import shutil
import sys
from pathlib import Path

import pandas as pd
import pytest

import bank_statement_dashboard as dashboard
from statement_fixtures import write_boq_statement


ACCOUNT = "123456789"


def statement(path, period, opening, rows, *, account=ACCOUNT, wrong_balance=None):
    return write_boq_statement(
        path, period, opening, rows,
        account_number=account, misprinted_balance_row=wrong_balance,
    )


def import_batch(monkeypatch, folder, *args):
    monkeypatch.chdir(folder)
    monkeypatch.setattr(sys, "argv", ["bank_statement_dashboard.py", "--archive", "--bulk", *args])
    dashboard.main()


def report(folder):
    return json.loads((folder / "import_report.json").read_text())


def test_bulk_handles_old_new_mixed_and_problem_pdfs(tmp_path, monkeypatch, capsys):
    original = statement(
        tmp_path / "initial.pdf", "01 Jan 2026 - 31 Jan 2026", 100,
        [("05-Jan", "SAMPLE CAFE", "10.00", None),
         ("20-Jan", "Bonus Interest", None, "30.00"),
         ("25-Jan", "SAMPLE SHOP", "5.00", None)],
    )
    import_batch(monkeypatch, tmp_path)
    old_history = pd.read_csv(tmp_path / "bank_transactions.csv")
    inbox = tmp_path / "inbox"
    (inbox / "BOQ").mkdir(parents=True)

    # An identical PDF, renamed and nested in the intake folder.
    shutil.copy2(tmp_path / "archive" / original.name, inbox / "BOQ" / "renamed (9).PDF")
    # A regenerated statement contained entirely within previously captured history.
    statement(inbox / "A-contained.pdf", "18 Jan 2026 - 28 Jan 2026", 90,
              [("20-Jan", "Bonus Interest", None, "30.00"), ("25-Jan", "SAMPLE SHOP", "5.00", None)])
    # A longer statement has two old transactions and two genuine additions.
    statement(inbox / "B-overlap.pdf", "15 Jan 2026 - 15 Feb 2026", 90,
              [("20-Jan", "Bonus Interest", None, "30.00"), ("25-Jan", "SAMPLE SHOP", "5.00", None),
               ("03-Feb", "SAMPLE CAFE", "6.00", None), ("10-Feb", "Bonus Interest", None, "20.00")])
    # A different account may contain transactions with identical descriptions and dates.
    statement(inbox / "C-new-account.pdf", "15 Jan 2026 - 15 Feb 2026", 100,
              [("20-Jan", "Bonus Interest", None, "30.00")], account="987654321")
    # The statement itself reconciles but disagrees with the old transaction history.
    conflicting = statement(inbox / "D-conflict.pdf", "18 Jan 2026 - 28 Jan 2026", 90,
                            [("20-Jan", "Different credit", None, "30.00"), ("25-Jan", "SAMPLE SHOP", "5.00", None)])
    broken = statement(inbox / "E-damaged.pdf", "01 Mar 2026 - 31 Mar 2026", 129,
                       [("02-Mar", "SAMPLE SHOP", "4.00", None)], wrong_balance=0)
    with pytest.raises(SystemExit) as exc:
        import_batch(monkeypatch, tmp_path)
    assert exc.value.code == 3
    current = pd.read_csv(tmp_path / "bank_transactions.csv")
    pd.testing.assert_frame_equal(current.iloc[:len(old_history)].reset_index(drop=True), old_history)
    assert len(current) == 6
    assert current.transaction_id.nunique() == 6
    summary = report(tmp_path)
    assert summary["transactions_added"] == 3
    assert summary["counts"] == {"captured": 2, "mixed": 1, "added": 1, "review": 2}
    by_file = {Path(item["file"]).name: item for item in summary["files"]}
    assert by_file["B-overlap.pdf"]["added"] == 2
    assert by_file["B-overlap.pdf"]["captured"] == 2
    assert by_file["renamed (9).PDF"]["status"] == "captured"
    assert all(by_file[name]["archive"].startswith("archive/") for name in (
        "renamed (9).PDF", "A-contained.pdf", "B-overlap.pdf", "C-new-account.pdf"))
    assert conflicting.exists() and broken.exists()
    summaries = dashboard.load_reconciliation(tmp_path / "statement_reconciliation.json")
    assert all(item["reconciled"] for item in summaries)
    extension = next(item for item in summaries if item.get("source_statement_start") == "2026-01-15")
    assert (extension["statement_start"], extension["statement_end"]) == ("2026-02-01", "2026-02-15")
    assert extension["opening_balance"] == 115
    assert extension["closing_balance"] == 129
    assert extension["transaction_count"] == 2
    assert (tmp_path / "import_report.html").exists()
    assert "[6/6] Checking" in capsys.readouterr().out


def test_larger_statement_fills_middle_gap_and_can_be_downloaded_again(tmp_path, monkeypatch):
    statement(tmp_path / "first.pdf", "01 Jan 2026 - 10 Jan 2026", 100,
              [("05-Jan", "SAMPLE CAFE", "10.00", None)])
    statement(tmp_path / "last.pdf", "20 Jan 2026 - 31 Jan 2026", 95,
              [("25-Jan", "Bonus Interest", None, "5.00")])
    import_batch(monkeypatch, tmp_path)

    rows = [("05-Jan", "SAMPLE CAFE", "10.00", None),
            ("15-Jan", "Bonus Interest", None, "5.00"),
            ("25-Jan", "Bonus Interest", None, "5.00")]
    statement(tmp_path / "all-january.pdf", "01 Jan 2026 - 31 Jan 2026", 100, rows)
    import_batch(monkeypatch, tmp_path)
    assert report(tmp_path)["transactions_added"] == 1
    assert report(tmp_path)["files"][0]["captured"] == 2
    periods = dashboard.load_reconciliation(tmp_path / "statement_reconciliation.json")
    gap = next(item for item in periods if item.get("source_statement_start"))
    assert (gap["statement_start"], gap["statement_end"]) == ("2026-01-11", "2026-01-19")
    assert (gap["opening_balance"], gap["closing_balance"]) == (90, 95)
    before = (tmp_path / "bank_transactions.csv").read_bytes()
    statement(tmp_path / "all-january (1).pdf", "01 Jan 2026 - 31 Jan 2026", 100, rows)
    import_batch(monkeypatch, tmp_path)
    assert (tmp_path / "bank_transactions.csv").read_bytes() == before
    assert report(tmp_path)["files"][0]["status"] == "captured"
    assert report(tmp_path)["files"][0]["captured"] == 3


def test_identical_purchases_are_matched_by_occurrence_count(tmp_path, monkeypatch):
    same = ("20-Jan", "SAME CAFE", "5.00", None)
    statement(tmp_path / "historical.pdf", "01 Jan 2026 - 31 Jan 2026", 100, [same, same])
    import_batch(monkeypatch, tmp_path)
    # One visually identical purchase is absent from this alternative PDF.
    statement(tmp_path / "missing-purchase.pdf", "15 Jan 2026 - 31 Jan 2026", 100, [same])
    before = (tmp_path / "bank_transactions.csv").read_bytes()
    with pytest.raises(SystemExit):
        import_batch(monkeypatch, tmp_path)
    assert (tmp_path / "bank_transactions.csv").read_bytes() == before
    assert report(tmp_path)["files"][0]["status"] == "review"


def test_read_only_preview_compares_ledger_and_never_archives(tmp_path, monkeypatch, capsys):
    statement(tmp_path / "initial.pdf", "01 Jan 2026 - 31 Jan 2026", 100,
              [("20-Jan", "Bonus Interest", None, "10.00")])
    import_batch(monkeypatch, tmp_path)
    duplicate = statement(tmp_path / "old-new-download.pdf", "15 Jan 2026 - 31 Jan 2026", 100,
                          [("20-Jan", "Bonus Interest", None, "10.00")])
    extra = statement(tmp_path / "extension.pdf", "15 Jan 2026 - 28 Feb 2026", 100,
                      [("20-Jan", "Bonus Interest", None, "10.00"), ("10-Feb", "SAMPLE CAFE", "5.00", None)])
    ledger = (tmp_path / "bank_transactions.csv").read_bytes()
    last_report = (tmp_path / "import_report.json").read_bytes()
    monkeypatch.setattr(sys, "argv", ["bank_statement_dashboard.py", "--check", "--statement-file", str(duplicate), str(extra)])
    dashboard.main()
    output = capsys.readouterr().out
    assert "Already captured: old-new-download.pdf" in output
    assert "1 new transactions, 1 already captured" in output
    assert duplicate.exists() and extra.exists()
    assert (tmp_path / "bank_transactions.csv").read_bytes() == ledger
    assert (tmp_path / "import_report.json").read_bytes() == last_report


def test_restored_overlapping_historical_account_is_identified_without_duplicate_rows(tmp_path, monkeypatch):
    statement(tmp_path / "verified.pdf", "01 Jan 2026 - 31 Jan 2026", 100,
              [("20-Jan", "SAMPLE CAFE", "10.00", None)])
    old_other = statement(tmp_path / "other.pdf", "15 Jan 2026 - 15 Feb 2026", 50,
                          [("25-Jan", "Bonus Interest", None, "2.00")], account="987654321")
    import_batch(monkeypatch, tmp_path)
    ledger = dashboard.load_history(tmp_path / "bank_transactions.csv")
    original_ids = ledger.transaction_id.tolist()
    original_account_ids = set(ledger.account_id)
    summaries = dashboard.load_reconciliation(tmp_path / "statement_reconciliation.json")
    verified = next(item for item in summaries if item["statement_start"] == "2026-01-01")
    inferred = next(item for item in summaries if item["statement_start"] == "2026-01-15")
    # Simulate the former migration that inferred the account for a missing PDF.
    ledger.loc[ledger.account_id.eq(inferred["account_id"]), "account_id"] = verified["account_id"]
    inferred.update(account_id=verified["account_id"], account_label=verified["account_label"])
    dashboard._save_history_atomically(tmp_path / "bank_transactions.csv", ledger)
    dashboard.save_reconciliation(tmp_path / "statement_reconciliation.json", summaries)
    (tmp_path / "archive" / old_other.name).unlink()
    # A new download with a different filename and fingerprint can prove the
    # original identity through its exact period, balance and transactions.
    statement(tmp_path / "restored (6).pdf", "15 Jan 2026 - 15 Feb 2026", 50,
              [("25-Jan", "Bonus Interest", None, "2.00")], account="987654321")
    import_batch(monkeypatch, tmp_path)
    recovered = dashboard.load_history(tmp_path / "bank_transactions.csv")
    assert recovered.transaction_id.tolist() == original_ids
    assert set(recovered.account_id) == original_account_ids
    assert report(tmp_path)["files"][0]["status"] == "captured"
    assert report(tmp_path)["transactions_added"] == 0
