"""Synthetic local editor integration checks. Never use a working ledger."""
import json

import pandas as pd
import pytest

import bank_statement_dashboard as dashboard
from test_dashboard_server import request, server


@pytest.fixture
def ledger(server):
    port, root = server
    ledger_path = root / "bank_transactions.csv"
    row = pd.read_csv(ledger_path, dtype=str, keep_default_na=False).iloc[0].to_dict()
    row.update(signed_amount="-4.50", debit="4.50", amount="4.50", account_id="003", merchant="Example Shop",
               raw_description="Example Shop ABN 18 123 456 789", quality_flag="needs_category_review;other")
    data = [
        dict(row, transaction_id="001"),
        dict(row, transaction_id="002", account_id="008"),
        dict(row, transaction_id="003", merchant="Alias Shop"),
        dict(row, transaction_id="004", raw_description="Example Shop"),
        dict(row, transaction_id="005", review_status="reviewed", category="Gifts"),
        dict(row, transaction_id="006", kind="outgoing_transfer", category="Transfers"),
        dict(row, transaction_id="007", review_status="auto", confidence=0.99, category="Groceries"),
        dict(row, transaction_id="008", signed_amount="4.50", debit="0", credit="4.50", kind="refund"),
    ]
    frame = pd.DataFrame(data)
    frame.to_csv(ledger_path, index=False)
    dashboard.build_dashboard(frame, root / "index.html", [], {"available": False, "problems": ["fixture"]})
    return port, root, data


def post(port, body, endpoint="update-category", status=200):
    response, content = request(port, "POST", "/api/" + endpoint, headers={"Content-Type": "application/json"},
                                body=json.dumps(body))
    assert response.status == status, content
    return json.loads(content)


def group(*ids, grouping="merchant", category="Services", remember=False):
    return dict(transaction_id=ids[0], category=category, selected_expenses=list(ids), group_ids=list(ids),
                grouping=grouping, apply_to_future=remember)


def snapshot(root):
    return {name: (root / name).read_bytes() for name in ("bank_transactions.csv", "statement_reconciliation.json",
                                                          "index.html", "merchant_categories.json")
            if (root / name).exists()}


def test_group_undo_reloads_exact_dashboard_and_restores_rules(ledger):
    port, root, data = ledger
    assert json.loads(request(port, "GET", "/api/editor")[1]) == {"ok": True}
    before = snapshot(root)
    change = group("001", "002", remember=True)
    saved = post(port, change)
    assert saved["updated_count"] == 2
    assert b'"category":"Services"' in request(port, "GET", "/index.html")[1]
    assert dashboard._previous_net_worth(root / "index.html")["problems"] == ["fixture"]
    history = pd.read_csv(root / "bank_transactions.csv", dtype=str, keep_default_na=False)
    assert history["category"].tolist() == ["Services", "Services"] + [r["category"] for r in data[2:]]
    assert history.loc[0, "quality_flag"] == "other"
    for field in ("signed_amount", "amount", "date", "account_id", "transaction_id", "raw_description"):
        assert history[field].tolist() == [r[field] for r in data]
    assert snapshot(root)["statement_reconciliation.json"] == before["statement_reconciliation.json"]
    rules = dashboard.load_known_categories(root / "merchant_categories.json")
    imports = [dict(r) for r in data[:4]] + [dict(data[0], account_id="009"), dict(data[5])]
    dashboard._apply_future_rules(imports, rules)
    assert [r["category"] for r in imports] == ["Services"] * 2 + ["Uncategorised"] * 3 + ["Transfers"]
    post(port, change, status=400)
    token = {"undo_token": saved["undo_token"]}
    undone = post(port, token, "undo-category")
    assert [row["transaction_id"] for row in undone["rows"]] == ["001", "002"]
    assert all(row["review_eligible"] for row in undone["rows"])
    assert snapshot(root) == before
    post(port, token, "undo-category", 400)


def test_split_abn_prevents_stale_choices_and_undo(ledger):
    port, root, data = ledger
    choice = group("001", "002", "003", grouping="abn", remember=True)
    choice["selected_expenses"] = ["001"]
    post(port, choice, status=400)
    choice["apply_to_future"] = False
    single = post(port, choice)
    assert single["updated_transaction_ids"] == ["001"]
    assert not (root / "merchant_categories.json").exists()
    post(port, choice, status=400)
    second = post(port, group("002", "003", grouping="abn", remember=True, category="Travel"))
    rules = dashboard.load_known_categories(root / "merchant_categories.json")
    alias = dict(data[0], merchant="New alias")
    dashboard._apply_future_rules([alias], rules)
    assert alias["category"] == "Travel"
    post(port, {"undo_token": single["undo_token"]}, "undo-category", 400)
    (root / "index.html").write_text("Another build")
    post(port, {"undo_token": second["undo_token"]}, "undo-category", 400)
    assert (root / "index.html").read_text() == "Another build"


def test_batch_atomic_validation_and_recovery(ledger, monkeypatch):
    port, root, _ = ledger
    before = snapshot(root)
    first = group("001", "002")
    for invalid in [first, group("001"), group("003", category="Transfers"), group("003", category="Income"),
                    group("003", category="Bogus"), group("003", remember=True), group("004", "004"),
                    group("005"), group("006"), group("007"), group("008")]:
        post(port, {"groups": [first, invalid]}, status=400)
        assert snapshot(root) == before
    replace = dashboard._replace_file

    def interrupt(path, blob):
        if path.name == "index.html":
            monkeypatch.setattr(dashboard, "_replace_file", replace)
            raise OSError("Injected interruption")
        replace(path, blob)

    monkeypatch.setattr(dashboard, "_replace_file", interrupt)
    post(port, group("001", "002", remember=True), status=500)
    assert snapshot(root) == before
    saved = post(port, {"groups": [first, group("003", category="Education")]})
    assert saved["updated_count"] == 3
    assert dashboard.load_history(root / "bank_transactions.csv")["category"].tolist()[:3] == [
        "Services", "Services", "Education"]
    post(port, {"undo_token": saved["undo_token"]}, "undo-category")
    assert snapshot(root) == before


def test_future_rules_only_affect_new_rows_in_matching_account(tmp_path, monkeypatch):
    import sys
    from statement_fixtures import write_hsbc_multi_account_statement

    monkeypatch.chdir(tmp_path)
    monkeypatch.setattr(sys, "argv", ["bank_statement_dashboard.py", "--statement-dir", "."])
    merchant = "EFTPOS VISA AUD MYSTERY SHOP 77712345"
    write_hsbc_multi_account_statement(
        tmp_path / "april.pdf", "01 Apr 2026 TO 30 Apr 2026",
        [(100.0, [("02 Apr", merchant, "10.00", None)])], account_numbers=["123456789"])
    dashboard.main()
    path = tmp_path / "bank_transactions.csv"
    categories = tmp_path / "merchant_categories.json"
    summary = tmp_path / "statement_reconciliation.json"
    original = dashboard.load_history(path).iloc[0]
    dashboard.update_transaction_category(path, categories, summary, tmp_path / "index.html",
                                          **group(original.transaction_id, remember=True))
    write_hsbc_multi_account_statement(
        tmp_path / "may.pdf", "01 May 2026 TO 31 May 2026",
        [(90.0, [("02 May", merchant, "11.00", None)]),
         (50.0, [("02 May", merchant, "11.00", None)])], account_numbers=["123456789", "987654321"])
    dashboard.main()
    rows = dashboard.load_history(path)
    assert rows.transaction_id.nunique() == len(rows) == 3
    assert rows.signed_amount.sum() == -32
    assert rows.loc[rows.account_id == original.account_id, "category"].tolist() == ["Services", "Services"]
    assert rows.loc[rows.account_id != original.account_id, "category"].tolist() == ["Uncategorised"]
    assert rows.loc[rows.transaction_id == original.transaction_id, "category_source"].item() == "dashboard_manual"
    assert sorted(r["closing_balance"] for r in dashboard.load_reconciliation(summary)) == [39, 79, 90]
    assert all(r["reconciled"] for r in dashboard.load_reconciliation(summary))
    before = path.read_bytes()
    dashboard.main()
    assert path.read_bytes() == before


def test_low_confidence_and_prior_suggestions_do_not_change_the_ledger():
    base = dict(transaction_id="x", merchant="Example Vendor", signed_amount=-10, account_id="A", kind="expense",
                review_status="review", category="Uncategorised", category_source="unmatched", confidence=0)
    manual = dict(base, transaction_id="manual", review_status="reviewed",
                  category="Gifts", category_source="dashboard_manual", confidence=1)
    auto = dict(base, transaction_id="auto", review_status="auto",
                category="Travel", category_source="category_rule", confidence=0.90)
    frame = pd.DataFrame([base, manual, auto, dict(auto, transaction_id="high", confidence=0.98),
                          dict(base, transaction_id="other", account_id="B")])
    before = frame.copy()
    rows = dashboard._dashboard_records(frame, [])
    assert rows[0]["suggested_category"] == "Gifts"
    assert rows[2]["review_eligible"] and rows[2]["suggested_category"] == "Travel"
    assert not rows[1]["review_eligible"] and not rows[3]["review_eligible"]
    assert "suggested_category" not in rows[4]
    pd.testing.assert_frame_equal(frame, before)
    frame.loc[len(frame)] = dict(manual, transaction_id="conflict", category="Travel")
    assert "suggested_category" not in dashboard._dashboard_records(frame, [])[0]


def test_stale_index_serves_current_editor_without_modifying_files(ledger):
    port, root, _ = ledger
    (root / "index.html").write_text('const netWorth = {"available":false,"problems":["prior valuation"]};')
    before = {p.name: p.read_bytes() for p in root.iterdir()}
    response, body = request(port, "GET", "/index.html")
    assert response.status == 200
    assert b"prior valuation" in body and b"Example Shop" in body and b'"review_eligible":true' in body
    assert b"/api/undo-category" in body or b"undo-category" in body
    assert request(port, "HEAD", "/")[0].status == 200
    assert {p.name: p.read_bytes() for p in root.iterdir()} == before


def test_broker_import_keeps_reconciliation_and_coverage_id(tmp_path, monkeypatch):
    import sys
    from test_investment_statements import betashares_statement, ibkr_statement

    betashares_statement(tmp_path / "first.pdf")
    ibkr_statement(tmp_path / "second.pdf")
    monkeypatch.chdir(tmp_path)
    monkeypatch.setattr(sys, "argv", ["dashboard", "--bulk"])
    dashboard.main()
    output = tmp_path / "index.html"
    assert 'title="All statements reconciled"' in output.read_text()
    investments = dashboard._previous_net_worth(output)["investmentStatements"]
    assert len(investments) == 2 and all(item["reconciled"] for item in investments)
    assert len({item["coverage_id"] for item in investments}) == 2
    output.write_text('const netWorth = {"available":false,"problems":["older"]};')
    restored = dashboard._editor_net_worth(output)
    assert restored["investmentStatements"] == investments and restored["problems"] == ["older"]


def test_large_batch_single_undo(ledger):
    port, root, data = ledger
    frame = pd.DataFrame([dict(data[0], transaction_id=f"item{i}", merchant=f"Store {chr(65+i//26)}{chr(65+i%26)}")
                          for i in range(105)])
    frame.to_csv(root / "bank_transactions.csv", index=False)
    before = snapshot(root)
    saved = post(port, {"groups": [group(key) for key in frame.transaction_id]})
    assert saved["updated_count"] == 105
    post(port, {"undo_token": saved["undo_token"]}, "undo-category")
    assert snapshot(root) == before


def test_cleared_transfers_survive_editor_reload(ledger):
    port, root, rows = ledger
    rows[5].update(debit="100", signed_amount="-100", amount="100")
    rows.append(dict(rows[5], transaction_id="009", kind="incoming_transfer",
                     signed_amount="100", debit="0", credit="100"))
    path = root / "bank_transactions.csv"
    pd.DataFrame(rows).to_csv(path, index=False)
    for index, category in [(5, "Travel"), (8, "Income")]:
        row = rows[index]
        for label in (category, "Uncategorised"):
            post(port, dict(transaction_id=row["transaction_id"], category=label))
            saved = pd.read_csv(path, dtype=str, keep_default_na=False).iloc[index]
            assert saved["category"] == label
            assert saved["kind"] == row["kind"]
            assert float(saved["signed_amount"]) == float(row["signed_amount"])
            assert row["kind"].encode() in request(port, "GET", "/index.html")[1]
