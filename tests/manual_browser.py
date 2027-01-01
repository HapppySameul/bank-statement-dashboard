"""Run with PYTHONPATH=src pytest tests/manual_browser.py and Node Playwright installed."""
from pathlib import Path
import subprocess

import manual_holdings
from test_dashboard_server import server


def test_manual_browser(server, monkeypatch):
    port, root = server
    monkeypatch.setattr(manual_holdings, "nav", lambda symbol: {"price": "40.25", "asOf": "2025-04-01"})
    monkeypatch.setattr(manual_holdings, "read_rates", lambda: {"rates": {"AUD": 1}})
    subprocess.run(["node", Path(__file__).with_suffix(".cjs"), f"http://127.0.0.1:{port}/index.html"], check=True)
