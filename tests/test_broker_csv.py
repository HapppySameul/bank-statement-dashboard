import base64
import json

import pytest
from broker_csv import HEADER, PositionError, parse_positions
from bank_statement_dashboard import _with_broker_coverage, build_dashboard, load_history
from test_dashboard_server import request, server
from test_investment_statements import ibkr_statement

ROW = "IBKR,U1234567,2025-03-31,USD,NYSE ARCA,VOO,2,40.25,80.50,10.00,90.50"


def csv(row=ROW):
    return (HEADER + "\r\n" + row + "\r\n").encode()


@pytest.mark.parametrize("row", [
    ROW.replace("90.50", "90.51"), ROW.replace("40.25", "40.26"), ROW.replace("40.25", ""),
    ROW.replace("2025", "9999"), ROW.replace("03-31", "02-30"), ROW.replace("USD", "AUD"),
    ROW.replace("U1234567", "U***4567"), ROW + "\n" + ROW.replace("U1234567", "U1234568"),
    (ROW + "\n" + ROW.replace("NYSE ARCA", "ARCX")).replace("90.50", "171.00"),
])
def test_reject(row):
    with pytest.raises(PositionError):
        parse_positions(csv(row))


def test_rounding_alias_and_listings():
    beta = parse_positions(csv("Betashares,123456,2025-03-31,AUD,XASX,ABC.AX,0.5,41.01,20.51,10,30.51"))
    assert beta["holdings"][0]["symbol"] == "ABC"
    assert beta["closing_value"] == 30.51
    two = (ROW + "\n" + ROW.replace("NYSE ARCA", "NASDAQ")).replace("90.50", "171.00")
    assert len(parse_positions(csv(two))["holdings"]) == 2


def post(port, data=csv(), token=None, origin=None):
    headers = {"Content-Type": "text/csv", "X-Ledger-Import": "positions",
               "Origin": origin or f"http://127.0.0.1:{port}"}
    if token:
        headers["X-Preview"] = token
    endpoint = "confirm" if token else "preview"
    response, body = request(port, "POST", "/api/positions/" + endpoint, headers=headers, body=data)
    return response.status, json.loads(body)


def test_confirm(server):
    port, root = server
    before = {p.name: p.read_bytes() for p in root.iterdir()}
    assert post(port, origin="https://example.org")[0] == 403
    status, preview = post(port)
    assert status == 200 and preview["statement"]["closing_value"] == 90.50
    assert {p.name: p.read_bytes() for p in root.iterdir()} == before
    token = preview["token"]
    assert post(port, csv(ROW.replace("03-31", "03-30")), token)[0] == 400
    assert post(port, token=token)[0] == 200
    assert post(port, token=token)[0] == 400
    assert post(port, csv(ROW.replace("U1234567", "U9994567")))[0] == 400
    assert post(port, csv(ROW.replace("NYSE ARCA", "ARCX")))[0] == 400
    assert (root / "bank_transactions.csv").read_bytes() == before["bank_transactions.csv"]
    assert (root / "index.html").read_bytes() == before["index.html"]
    assert len(json.loads((root / "statement_import_log.json").read_text())["files"]) == 1
    assert b"U1234567" not in request(port, "GET", "/index.html")[1]


def test_unbacked_cache(server):
    port, root = server
    worth = _with_broker_coverage(None, {1: parse_positions(csv())})
    build_dashboard(load_history(root / "bank_transactions.csv"), root / "index.html", [], worth)
    assert post(port)[0] == 400
    assert not (root / "statement_import_log.json").exists()


@pytest.mark.parametrize("pdf_first", [False, True])
def test_pdf_overlap(server, pdf_first):
    port, root = server
    token = post(port)[1]["token"]
    if not pdf_first:
        assert post(port, token=token)[0] == 200
    path = root / "example.pdf"
    ibkr_statement(path, year=2025)
    headers = {"Content-Type": "application/json", "X-Ledger-Import": "selected-pdfs",
               "Origin": f"http://127.0.0.1:{port}"}
    data = json.dumps([{"name": path.name, "content": base64.b64encode(path.read_bytes()).decode()}])
    response, result = request(port, "POST", "/api/import-statements", headers=headers, body=data)
    assert response.status == 200, result
    if pdf_first:
        assert post(port, token=token)[0] == 400
        assert post(port)[0] == 400
    entries = json.loads((root / "statement_import_log.json").read_text())["files"]
    assert len(entries) == 1
    assert (next(iter(entries.values()))["investment_statement"].get("source_format") == "csv") != pdf_first
