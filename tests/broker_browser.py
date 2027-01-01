"""Run with PYTHONPATH=src pytest -s tests/broker_browser.py and Node Playwright installed."""
import subprocess
from pathlib import Path

from test_broker_csv import csv
from test_dashboard_server import server


def test_positions_browser(server):
    port, root = server
    subprocess.run(["node", Path(__file__).with_suffix(".cjs"),
                    f"http://127.0.0.1:{port}/index.html", csv().decode()], check=True)
