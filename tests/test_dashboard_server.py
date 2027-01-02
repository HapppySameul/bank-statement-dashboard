"""The local editing server must only answer the dashboard itself."""

import http.client
import json
import threading

import pandas as pd
import pytest

from bank_statement_dashboard import EXPECTED_COLUMNS, build_dashboard
from dashboard_server import make_server


@pytest.fixture
def server(tmp_path):
    row = {column: "" for column in EXPECTED_COLUMNS}
    row.update(
        transaction_id="t1",
        date="2026-01-01",
        statement_start="2026-01-01",
        statement_end="2026-01-31",
        merchant="Example Cafe",
        debit=4.5,
        credit=0.0,
        kind="expense",
        category="Uncategorised",
        review_status="review",
        confidence=0.0,
    )
    frame = pd.DataFrame([row])
    frame.to_csv(tmp_path / "bank_transactions.csv", index=False)
    (tmp_path / "statement_reconciliation.json").write_text("[]", encoding="utf-8")
    build_dashboard(frame, tmp_path / "index.html", [])
    (tmp_path / "README.md").write_text("not served", encoding="utf-8")

    httpd = make_server(tmp_path, 0)
    thread = threading.Thread(target=httpd.serve_forever, daemon=True)
    thread.start()
    yield httpd.server_address[1], tmp_path
    httpd.shutdown()
    httpd.server_close()


def request(port, method, path, host=None, headers=None, body=None):
    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    all_headers = {"Host": host or f"127.0.0.1:{port}", **(headers or {})}
    connection.request(method, path, body=body, headers=all_headers)
    response = connection.getresponse()
    payload = response.read()
    connection.close()
    return response, payload


def category_update(port, **headers):
    body = json.dumps({"transaction_id": "t1", "category": "Dining & Takeaway"})
    return request(
        port,
        "POST",
        "/api/update-category",
        headers={"Content-Type": "application/json", **headers},
        body=body,
    )


def test_dashboard_is_served_with_privacy_headers(server):
    port, _ = server
    response, body = request(port, "GET", "/index.html")
    assert response.status == 200
    assert b"Example Cafe" in body
    assert response.getheader("Cache-Control") == "no-store, private"
    assert response.getheader("X-Frame-Options") == "DENY"
    assert "frame-ancestors 'none'" in response.getheader("Content-Security-Policy")


def test_only_the_dashboard_file_is_served(server):
    port, _ = server
    for path in ("/README.md", "/bank_transactions.csv", "/statement_reconciliation.json"):
        assert request(port, "GET", path)[0].status == 404


def test_dns_rebinding_host_is_rejected(server):
    port, _ = server
    response, body = request(port, "GET", "/index.html", host=f"attacker.example:{port}")
    assert response.status == 421
    assert b"Example Cafe" not in body


def test_same_origin_category_edit_is_saved(server):
    port, root = server
    response, body = category_update(port, Origin=f"http://127.0.0.1:{port}", **{"Sec-Fetch-Site": "same-origin"})
    assert response.status == 200, body
    assert pd.read_csv(root / "bank_transactions.csv").loc[0, "category"] == "Dining & Takeaway"


def test_cross_site_category_edit_is_rejected(server):
    port, root = server
    response, _ = category_update(port, Origin="https://attacker.example", **{"Sec-Fetch-Site": "cross-site"})
    assert response.status == 403
    response, _ = request(
        port,
        "POST",
        "/api/update-category",
        headers={"Content-Type": "text/plain", "Origin": f"http://127.0.0.1:{port}"},
        body=json.dumps({"transaction_id": "t1", "category": "Gifts"}),
    )
    assert response.status == 415
    assert request(port, "OPTIONS", "/api/update-category")[0].status == 405
    assert pd.read_csv(root / "bank_transactions.csv").loc[0, "category"] == "Uncategorised"


def test_local_import_is_scoped_and_duplicate_safe(tmp_path):
    import base64
    from statement_fixtures import write_boq_statement

    root = tmp_path / "editor"
    root.mkdir()
    pdf = write_boq_statement(tmp_path / "sample.pdf", "01 Jan 2026 - 31 Jan 2026", 100,
                              [("05-Jan", "SAMPLE CAFE", "10.00", None)], account_number="123456789")
    data = base64.b64encode(pdf.read_bytes()).decode("ascii")
    httpd = make_server(root, 0)
    thread = threading.Thread(target=httpd.serve_forever, daemon=True)
    thread.start()
    try:
        port = httpd.server_port
        headers = {"Origin": f"http://127.0.0.1:{port}", "Content-Type": "application/json",
                   "X-Ledger-Import": "selected-pdfs"}

        def submit(name, **changes):
            return request(port, "POST", "/api/import-statements", headers={**headers, **changes},
                           body=json.dumps([{"name": name, "content": data}]))

        assert submit("test.pdf", Origin="https://outside.invalid")[0].status == 403
        assert submit("test.pdf", **{"X-Ledger-Import": ""})[0].status == 403
        assert submit("../test.pdf")[0].status == 400
        assert not (root / "inbox").exists()
        output = root / "index.html"
        output.write_text("invalid report")
        assert submit("test.pdf")[0].status == 409
        assert not (root / "inbox").exists()
        portfolio = {"available": True, "months": [{"cash": 100, "netWorth": 150}]}
        output.write_text("const netWorth = " + json.dumps(portfolio) + ";")
        for added in (1, 0):
            response, payload = submit("test.pdf")
            assert response.status == 200, payload
            assert json.loads(payload)["added"] == added
        from bank_statement_dashboard import _previous_net_worth
        assert _previous_net_worth(output) == {**portfolio, "cachedBeforeImport": True}
        history = pd.read_csv(root / "bank_transactions.csv")
        assert len(history) == 1 and history.debit.sum() == 10
        assert json.loads((root / "statement_reconciliation.json").read_text())[0]["reconciled"]
        assert request(port, "GET", "/api/reward/complete")[1][:4] == b"RIFF"
        assert request(port, "GET", "/api/reward/milestone")[1][:4] == b"RIFF"
    finally:
        httpd.shutdown()
        httpd.server_close()


def test_editor_welcome_uses_saved_state_and_protects_preference(tmp_path):
    with make_server(tmp_path, 0) as httpd:
        thread = threading.Thread(target=httpd.serve_forever, daemon=True)
        thread.start()
        try:
            port = httpd.server_port
            def welcome():
                return json.loads(request(port, "GET", "/api/editor")[1]).get("welcome", False)

            assert welcome()
            lots = tmp_path / "manual_holdings.json"
            lots.write_text("[]")
            assert not welcome()
            lots.unlink()
            headers = {"Origin": "https://outside.invalid", "X-Ledger-Guide": "dismiss"}
            assert request(port, "POST", "/api/dismiss-welcome", headers=headers)[0].status == 403
            assert welcome()
            headers["Origin"] = f"http://127.0.0.1:{port}"
            for _ in range(2):
                assert request(port, "POST", "/api/dismiss-welcome", headers=headers)[0].status == 200
                assert not welcome()
        finally:
            httpd.shutdown()
