import json

import pytest

import manual_holdings as lots
from test_dashboard_server import server, request
from test_broker_csv import post


LOT = dict(symbol="VOO", exchange="arca", broker="Interactive Brokers", currency="USD",
           units="2", amount="40.25", basis="unit", date="2025-03-01", issuer=False)


def api(port, action, status=200, origin=None, **data):
    headers = {"Origin": origin or f"http://127.0.0.1:{port}", "Content-Type": "application/json",
               "X-Ledger-Import": "manual"}
    response, body = request(port, "POST", "/api/manual-lots", headers=headers,
                             body=json.dumps(dict(data, action=action)))
    assert response.status == status, body
    return json.loads(body)


@pytest.mark.parametrize("change", [dict(units="0"), dict(units="1e5"), dict(amount="-1"),
                         dict(date="9999-01-01"), dict(date="2025-02-29"), dict(symbol="VOO.AX"),
                         dict(units="9999999999", amount="999999999"), dict(issuer=True),
                         dict(exchange=""), dict(currency="ZZZ"), dict(broker="***")])
def test_invalid(change):
    with pytest.raises(lots.LotError):
        lots.validate({**LOT, **change})


def test_lifecycle(server, monkeypatch):
    port, root = server
    monkeypatch.setattr(lots, "read_rates", lambda: {"rates": {"AUD": 1}})
    originals = {p: p.read_bytes() for p in root.iterdir()}
    api(port, "list", 403, origin="https://example.org")
    draft = api(port, "preview", lot=LOT, id="", revision="")
    row = draft["preview"]
    assert row["cost"] == "80.50" and "price" not in row and "audRate" not in row
    assert set(root.iterdir()) == set(originals)
    api(port, "save", 400, **{**draft, "lot": {**draft["lot"], "units": "4"}})
    api(port, "save", **draft)
    api(port, "save", 400, **draft)
    saved = api(port, "list")
    key = saved["lots"][0]["id"]
    api(port, "preview", 400, id="", revision=saved["revision"],
        lot={**LOT, "broker": "IBKR", "units": "2.00", "exchange": "NYSE ARCA", "amount": "50"})
    edit = api(port, "preview", id=key, revision=saved["revision"], lot={**LOT, "basis": "total"})
    api(port, "save", **edit)
    changed = api(port, "list")
    assert len(changed["lots"]) == 1 and changed["lots"][0]["cost"] == "40.25"
    api(port, "undo", revision=changed["revision"])
    assert api(port, "list")["lots"] == saved["lots"]
    for p, content in originals.items():
        assert p.read_bytes() == content
    assert request(port, "GET", "/manual_holdings.json")[0].status == 404


@pytest.mark.parametrize("remove", [False, True])
def test_import_wins(server, remove):
    port, root = server
    api(port, "save", **api(port, "preview", lot=LOT, id="", revision=""))
    saved = api(port, "list")
    if remove:
        api(port, "remove", id=saved["lots"][0]["id"], revision=saved["revision"])
    rev = api(port, "list")["revision"]
    draft = api(port, "preview", lot={**LOT, "units": "3"}, id="", revision=rev)
    before = (root / "manual_holdings.json").read_bytes()
    assert post(port, token=post(port)[1]["token"])[0] == 200
    api(port, "save", 400, **draft)
    if remove:
        api(port, "undo", 400, revision=rev)
    else:
        assert api(port, "list")["lots"][0]["covered"]
    assert before == (root / "manual_holdings.json").read_bytes()


def test_quote(monkeypatch):
    import io

    class Response(io.BytesIO):
        status = 200

    def fetch(request, timeout):
        assert request.full_url == "https://www.betashares.com.au/wp-admin/admin-ajax.php?action=fund_nav_csv&ticker=QLTY"
        assert request.get_header("User-agent").startswith("MonthlyLedger/")
        assert request.data is None
        return Response(b"Fund,Date,NAV,Distribution,Total Fund Return\nQLTY,2025-11-06,35.28348,,0")
    monkeypatch.setattr(lots, "urlopen", fetch)
    raw = {**LOT, "symbol": "QLTY", "exchange": "ASX", "currency": "AUD", "issuer": True}
    lot, _ = lots.validate(raw, refresh=True)
    assert lot["quote"]["price"] == "35.28348"
    assert "quote" not in lots.validate({**raw, "date": "2025-11-07"}, refresh=True)[0]
    lot["quote"]["covered"] = False
    with pytest.raises(lots.LotError):
        lots.display("id", lot, {"ibkr"}, {})


def test_cached_broker_still_blocks_with_partial_log(server):
    from bank_statement_dashboard import build_dashboard, load_history
    port, root = server
    worth = {"investmentStatements": [dict(provider="Interactive Brokers", account_label="IBKR",
             statement_start="2025-01-01", statement_end="2025-01-31", currency="USD",
             closing_value=20, checks=[], reconciled=True, holding_count=1)]}
    build_dashboard(load_history(root / "bank_transactions.csv"), root / "index.html", [], worth)
    (root / "statement_import_log.json").write_text(json.dumps({"files": {
        "other": {"investment_statement": {"provider": "Betashares Direct"}}}}))
    assert "cover" in api(port, "preview", 400, lot=LOT, id="", revision="")["error"]
    (root / "index.html").write_text("broken")
    api(port, "preview", 400, lot=LOT, id="", revision="")
    assert not (root / "manual_holdings.json").exists()


def test_rates_and_offline_nav(monkeypatch):
    monkeypatch.setattr(lots, "urlopen", lambda *a, **kw: (_ for _ in ()).throw(TimeoutError()))
    assert lots.nav("QLTY") is None
    lot, _ = lots.validate(LOT)
    row = lots.display("", lot, set(), {"date": "2025-01-01", "rates": {"AUD": 3, "USD": 2}})
    assert row["audRate"] == 1.5 and row["fxDate"] == "2025-01-01" and "price" not in row
