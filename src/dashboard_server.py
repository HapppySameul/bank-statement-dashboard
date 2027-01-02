#!/usr/bin/env python3
"""Serve the offline dashboard and persist its category edits locally."""

import argparse
import base64
import tempfile
import hashlib
import hmac
import secrets
from datetime import datetime
from contextlib import nullcontext
from manual_holdings import LotError, operate
from broker_csv import parse_positions, PositionError
import json
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Lock
from urllib.parse import urlsplit

from bank_statement_dashboard import (
    DASHBOARD_SECURITY_HEADERS, _render_dashboard, _previous_net_worth, ledger_lock, recover_category_edit, render_editor,
    run_import, update_transaction_category,
    check_investment_snapshot, investment_snapshots, load_import_log, save_import_log,
)


def sample_dashboard() -> str:
    """Render fictional records in memory, without reading the local ledger."""
    import pandas as pd

    period = dict(account_id="demo", statement_start="2026-03-01", statement_end="2026-03-31")
    rows = [("03", "Salary", 750, "Income"), ("05", "Corner Market", -85, "Groceries"),
            ("12", "Train pass", -100, "Transport")]
    frame = pd.DataFrame([
        dict(**period, transaction_id="demo-" + day, merchant=name, raw_description=name,
             date="2026-03-" + day, debit=max(-amount, 0), credit=max(amount, 0),
             amount=abs(amount), signed_amount=amount, category=category,
             kind="income" if amount > 0 else "expense", review_status="reviewed")
        for day, name, amount, category in rows
    ])
    statement = dict(**period, account_label="Sample bank", account_currency="AUD", reconciled=True,
                     opening_balance=1000, closing_balance=1565, transaction_count=3,
                     computed_credits=750, computed_debits=185, balance_difference=0)
    return _render_dashboard(frame, None, [statement], None)


class DashboardRequestHandler(SimpleHTTPRequestHandler):
    history_path: Path
    categories_path: Path
    reconciliation_path: Path
    output_path: Path
    update_lock = Lock()

    def log_message(self, format_string: str, *args: object) -> None:
        print(f"[{self.log_date_time_string()}] {format_string % args}")

    def end_headers(self) -> None:
        for name, value in DASHBOARD_SECURITY_HEADERS.items():
            self.send_header(name, value)
        super().end_headers()

    def _allowed_hosts(self) -> set:
        port = self.server.server_address[1]
        return {f"127.0.0.1:{port}", f"localhost:{port}"}

    def _host_is_allowed(self) -> bool:
        """Reject DNS-rebinding requests that reach localhost under another site's name."""
        if self.headers.get("Host", "").lower() in self._allowed_hosts():
            return True
        self.send_error(421, "Misdirected Request")
        return False

    def _is_same_origin_request(self) -> bool:
        """Block other websites open in the browser from editing the ledger."""
        origin = self.headers.get("Origin")
        if origin is not None:
            parsed = urlsplit(origin)
            if parsed.scheme != "http" or parsed.netloc.lower() not in self._allowed_hosts():
                return False
        return self.headers.get("Sec-Fetch-Site", "same-origin") in {"same-origin", "none"}

    def do_GET(self) -> None:
        if not self._host_is_allowed():
            return
        cues = {"/api/reward/reveal": "ReviewReveal.wav",
                "/api/reward/complete": "ReviewComplete.wav", "/api/reward/milestone": "ReviewMilestone.wav"}
        cue = cues.get(urlsplit(self.path).path)
        if cue:
            path = Path(__file__).resolve().parents[1] / "ios" / "MonthlyLedger" / cue
            if not path.is_file():
                self.send_error(404)
                return
            body = path.read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", "audio/wav")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if urlsplit(self.path).path == "/api/editor":
            state = {"ok": True}
            root = self.history_path.parent
            if not any((root / name).exists() for name in (
                ".welcome-dismissed", "bank_transactions.csv", "statement_reconciliation.json",
                "statement_import_log.json", "merchant_categories.json", "manual_holdings.json"
            )):
                state["welcome"] = True
            self._send_json(200, state)
            return
        if urlsplit(self.path).path not in {"/", "/index.html", "/sample"}:
            self.send_error(404)
            return
        self._serve_editor(head=False)

    def do_HEAD(self) -> None:
        if not self._host_is_allowed():
            return
        if urlsplit(self.path).path not in {"/", "/index.html", "/sample"}:
            self.send_error(404)
            return
        self._serve_editor(head=True)

    def _serve_editor(self, head: bool) -> None:
        try:
            with self.update_lock:
                if urlsplit(self.path).path == "/sample":
                    body = sample_dashboard().encode("utf-8")
                else:
                    body = render_editor(self.history_path, self.reconciliation_path, self.output_path).encode("utf-8")
        except (OSError, ValueError, KeyError, TypeError):
            self.send_error(503, "Cannot load the ledger. Check the local data and retry.")
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if not head:
            self.wfile.write(body)

    def _send_json(self, status: int, payload: dict) -> None:
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_OPTIONS(self) -> None:
        # The dashboard only calls the API from its own origin, so cross-origin
        # preflights are refused rather than answered with CORS headers.
        self.send_error(405)

    def _import_pdfs(self) -> None:
        # Only a local editor page may submit selected files. Never accept paths or CLI options.
        if (not self._is_same_origin_request() or not self.headers.get("Origin")
                or self.headers.get("X-Ledger-Import") != "selected-pdfs"):
            self._send_json(403, {"error": "Open the local editor to import."})
            return
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= 35 * 1024**2 or self.headers.get_content_type() != "application/json":
                raise ValueError
            files = json.loads(self.rfile.read(size))
            if not isinstance(files, list) or not 1 <= len(files) <= 50:
                raise ValueError
            selected = []
            total = 0
            for item in files:
                name = item["name"]
                if (not isinstance(name, str) or not name.lower().endswith(".pdf")
                        or len(name.encode()) > 220 or any(c in name for c in "/\\:")
                        or not name.isprintable() or name.startswith(".")):
                    raise ValueError
                data = base64.b64decode(item["content"], validate=True)
                total += len(data)
                if total > 25 * 1024**2 or not data.startswith(b"%PDF-"):
                    raise ValueError
                selected.append((name, data))
        except (ValueError, TypeError, KeyError, RecursionError):
            self._send_json(400, {"error": "Select up to 50 PDF statements (25 MB total)."})
            return

        root = self.history_path.parent
        try:
            with self.update_lock, ledger_lock(self.history_path):
                portfolio = _previous_net_worth(self.output_path)
                if self.output_path.exists() and portfolio is None:
                    self._send_json(409, {"error": "Cannot verify the saved portfolio. Rebuild the dashboard before importing."})
                    return
                if portfolio and portfolio.get("available"):
                    portfolio["cachedBeforeImport"] = True
                inbox = root / "inbox"
                if inbox.is_symlink():
                    raise ValueError
                inbox.mkdir(mode=0o700, exist_ok=True)
                batch = Path(tempfile.mkdtemp(prefix="local-", dir=inbox))
                paths = []
                for i, (name, data) in enumerate(selected):
                    folder = batch / str(i)
                    folder.mkdir()
                    path = folder / name
                    path.write_bytes(data)
                    paths.append(path)
                # Keep the cached portfolio. Never refresh online prices or publish from the editor.
                self.undo.clear()
                run_import(argparse.Namespace(
                    statement_dir=root, statement_file=paths, bulk=True, archive=False,
                    copy_statements=None, history_file=self.history_path, categories_file=self.categories_path,
                    reconciliation_file=self.reconciliation_path, import_log_file=root / "statement_import_log.json",
                    output_html=self.output_path, investment_dir=None,
                ), previous_portfolio=portfolio)
                report = json.loads((root / "import_report.json").read_text(encoding="utf-8"))
                result = {"ok": True, "added": report["transactions_added"], "counts": report["counts"]}
        except (OSError, ValueError, RuntimeError, KeyError, TypeError):
            self._send_json(500, {"error": "Import interrupted. Check the local inbox and report before retrying."})
            return
        self._send_json(200, result)

    def _positions(self, confirm):
        if (self.headers.get("Origin") != "http://" + self.headers["Host"]
                or not self._is_same_origin_request() or self.headers.get("X-Ledger-Import") != "positions"
                or self.headers.get_content_type() != "text/csv"):
            self._send_json(403, {"error": "Open the local editor to import."})
            return
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= 1_000_000:
                raise PositionError("Select a positions CSV up to 1 MB.")
            data = self.rfile.read(size)
            if len(data) != size:
                raise PositionError("Incomplete upload.")
            token = hmac.digest(self.preview_key, data, "sha256").hex()
            supplied = self.headers.get("X-Preview", "")
            if confirm and (not supplied.isascii() or not hmac.compare_digest(token, supplied)):
                raise PositionError("Preview this CSV again before confirming.")
            statement = parse_positions(data)
            root = self.history_path.parent
            path = root / "statement_import_log.json"
            # Preview reads an atomic snapshot without even creating a lock file.
            with self.update_lock, ledger_lock(self.history_path) if confirm else nullcontext():
                if any((root / name).exists() for name in (".pending-statement-import", ".statement-import-category")):
                    raise PositionError("Finish the pending import or edit first.")
                log = load_import_log(path)
                files = log["files"]
                digest = hashlib.sha256(data).hexdigest()
                if digest in files:
                    raise PositionError("This CSV is already imported.")
                snapshots = investment_snapshots(files)
                cached = _previous_net_worth(self.output_path)
                if self.output_path.exists() and cached is None:
                    raise PositionError("Cannot verify saved portfolio. Rebuild the dashboard first.")
                for row in (cached or {}).get("investmentStatements", []):
                    key = (row.get("coverage_id"), row.get("statement_start"), row.get("statement_end"))
                    saved = snapshots.get(key)
                    if not saved or any(saved[k] != row.get(k) for k in
                                        ("account_label", "currency", "closing_value")):
                        raise PositionError("Saved broker coverage differs from the import log. Check the ledger first.")
                try:
                    check_investment_snapshot(statement, snapshots)
                except ValueError as exc:
                    raise PositionError(str(exc)) from exc
                if confirm:
                    files[digest] = dict(source_file="positions.csv", status="validated_investment_statement",
                                         imported_at=datetime.now().astimezone().isoformat(timespec="seconds"),
                                         transaction_count=0, investment_statement=statement)
                    save_import_log(path, log)
        except PositionError as exc:
            self._send_json(400, {"error": str(exc)})
            return
        except (ValueError, OSError, KeyError, TypeError, AttributeError):
            self._send_json(409, {"error": "Cannot verify the local ledger. Check it before retrying."})
            return
        self._send_json(200, {"ok": True} if confirm else {"token": token, "statement": statement})

    def _manual_lots(self):
        if (self.headers.get("Origin") != "http://" + self.headers["Host"]
                or not self._is_same_origin_request() or self.headers.get("X-Ledger-Import") != "manual"
                or self.headers.get_content_type() != "application/json"):
            self._send_json(403, {"error": "Use the local editor."})
            return
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= 16384:
                raise LotError("Check holding details.")
            data = json.loads(self.rfile.read(size))
            result = operate(self.history_path, self.preview_key, data)
        except LotError as exc:
            self._send_json(400, {"error": str(exc)})
            return
        except (OSError, ValueError, TypeError, KeyError, AttributeError, RecursionError, ArithmeticError):
            self._send_json(409, {"error": "Cannot verify holdings. Reload and check the local ledger."})
            return
        self._send_json(200, result)

    def do_POST(self) -> None:
        if not self._host_is_allowed():
            return
        endpoint = urlsplit(self.path).path
        if endpoint == "/api/dismiss-welcome":
            if (not self._is_same_origin_request() or not self.headers.get("Origin")
                    or self.headers.get("X-Ledger-Guide") != "dismiss"):
                self._send_json(403, {"ok": False})
                return
            try:
                (self.history_path.parent / ".welcome-dismissed").touch(mode=0o600, exist_ok=False)
            except FileExistsError:
                pass
            except OSError:
                self._send_json(500, {"ok": False})
                return
            self._send_json(200, {"ok": True})
            return
        if endpoint == "/api/manual-lots":
            self._manual_lots()
            return
        if endpoint in {"/api/positions/preview", "/api/positions/confirm"}:
            self._positions(endpoint.endswith("/confirm"))
            return
        if endpoint == "/api/import-statements":
            self._import_pdfs()
            return
        if endpoint not in {"/api/update-category", "/api/undo-category"}:
            self.send_error(404)
            return
        if not self._is_same_origin_request():
            self._send_json(403, {"ok": False, "error": "Cross-origin requests are not allowed"})
            return
        content_type = self.headers.get("Content-Type", "").split(";", 1)[0].strip().lower()
        if content_type != "application/json":
            self._send_json(415, {"ok": False, "error": "Content-Type must be application/json"})
            return

        try:
            content_length = int(self.headers.get("Content-Length", "0"))
            if content_length <= 0 or content_length > 1_048_576:
                raise ValueError("Invalid request size")
            payload = json.loads(self.rfile.read(content_length).decode("utf-8"))
            if not isinstance(payload, dict):
                raise ValueError("Request must be a JSON object")
            transaction_id = str(payload.get("transaction_id", "")).strip()
            category = str(payload.get("category", "")).strip()
            apply_to_future = payload.get("apply_to_future", False)
            apply_to_merchant = payload.get("apply_to_merchant", False)
            token = payload.get("undo_token") if endpoint == "/api/undo-category" else None
            if endpoint == "/api/undo-category" and (not isinstance(token, str) or not token):
                raise ValueError("Undo token required")
            if not token and payload.get("groups") is None and (not transaction_id or not category):
                raise ValueError("transaction_id and category are required")
            if not isinstance(apply_to_future, bool):
                raise ValueError("apply_to_future must be a boolean")
            if not isinstance(apply_to_merchant, bool):
                raise ValueError("apply_to_merchant must be a boolean")

            with self.update_lock:
                result = update_transaction_category(
                    self.history_path,
                    self.categories_path,
                    self.reconciliation_path,
                    self.output_path,
                    transaction_id,
                    category,
                    apply_to_future=apply_to_future,
                    apply_to_merchant=apply_to_merchant,
                    selected_expenses=payload.get("selected_expenses"),
                    group_ids=payload.get("group_ids"),
                    grouping=payload.get("grouping", "merchant"),
                    groups=payload.get("groups"),
                    undo=self.undo,
                    undo_token=token,
                )
        except (UnicodeDecodeError, json.JSONDecodeError, TypeError, ValueError) as exc:
            self._send_json(400, {"ok": False, "error": str(exc)})
            return
        except Exception as exc:  # pragma: no cover - defensive server boundary
            self.log_message("Category update failed: %s", exc)
            self._send_json(500, {"ok": False, "error": "The category could not be saved; see the Terminal window"})
            return

        self._send_json(200, {"ok": True, **result})


def make_server(root: Path, port: int) -> ThreadingHTTPServer:
    handler_class = type(
        "ConfiguredDashboardRequestHandler",
        (DashboardRequestHandler,),
        {
            "undo": {},
            "preview_key": secrets.token_bytes(32),
            "history_path": root / "bank_transactions.csv",
            "categories_path": root / "merchant_categories.json",
            "reconciliation_path": root / "statement_reconciliation.json",
            "output_path": root / "index.html",
        },
    )
    if (root / ".statement-import-category").exists():
        with ledger_lock(handler_class.history_path):
            recover_category_edit([handler_class.history_path, handler_class.categories_path, handler_class.output_path])
    handler = partial(handler_class, directory=str(root))
    return ThreadingHTTPServer(("127.0.0.1", port), handler)


def main() -> None:
    parser = argparse.ArgumentParser(description="Serve and edit the local bank statement dashboard")
    parser.add_argument("--directory", default=".", help="Dashboard folder")
    parser.add_argument("--port", type=int, default=8765, help="Local HTTP port")
    args = parser.parse_args()

    server = make_server(Path(args.directory).resolve(), args.port)
    print(f"Dashboard available at http://127.0.0.1:{server.server_port}/index.html")
    print("Category edits are saved to bank_transactions.csv and merchant_categories.json.")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nStopping dashboard server.")
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
