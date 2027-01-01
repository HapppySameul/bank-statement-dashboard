"""Local-only purchase lots. Keep quantities and cost exact across editor reloads."""
import hmac
import json
import re
import secrets
import unicodedata
from datetime import date
from decimal import Decimal, localcontext
from http.client import HTTPException
from urllib.request import Request, urlopen

from broker_csv import ALIASES
from display_rates import CODES, read_rates
from bank_statement_dashboard import _previous_net_worth, _write_text_atomically, ledger_lock, load_import_log

CATALOG = [
    ("QLTY", "Betashares Global Quality Leaders ETF", "ASX", "AUD"),
    ("VOO", "Vanguard S&P 500 ETF", "NYSE ARCA", "USD"),
    ("A200", "Betashares Australia 200 ETF", "ASX", "AUD"),
    ("NDQ", "Betashares Nasdaq 100 ETF", "ASX", "AUD"),
    ("IVV", "iShares Core S&P 500", "ASX", "AUD"),
    ("IVV", "iShares Core S&P 500", "NYSE ARCA", "USD"),
    ("AAPL", "Apple", "NASDAQ", "USD"),
    ("MSFT", "Microsoft", "NASDAQ", "USD"),
    ("QQQ", "Invesco QQQ", "NASDAQ", "USD"),
]


class LotError(ValueError):
    pass


def broker_key(name):
    key = "".join(c for c in unicodedata.normalize("NFKC", name).lower() if c.isalnum())
    if "interactivebrokers" in key or "ibkr" in key:
        return "ibkr"
    return "betashares" if "betashares" in key else key


def positive(text):
    if not re.fullmatch(r"[0-9]{1,10}(?:\.[0-9]{1,8})?", text) or Decimal(text) <= 0:
        raise LotError("Use positive units and prices with up to eight decimal places.")
    return Decimal(text)


def day(text):
    try:
        value = date.fromisoformat(text)
        if value.isoformat() == text and value <= date.today():
            return text
    except ValueError:
        pass
    raise LotError("Enter a valid date on or before today.")


def nav(symbol):
    url = "https://www.betashares.com.au/wp-admin/admin-ajax.php?action=fund_nav_csv&ticker=" + symbol
    try:
        request = Request(url, headers={"User-Agent": "MonthlyLedger/1.0 (public fund NAV reader)"})
        with urlopen(request, timeout=8) as response:
            data = response.read(2_000_001)
            if response.status != 200 or len(data) > 2_000_000:
                return None
        header, *rows = data.decode().splitlines()
        if header != "Fund,Date,NAV,Distribution,Total Fund Return":
            return None
        last = ""
        for row in rows:
            ticker, when, price, _, _ = row.split(",")
            if ticker != symbol or day(when) <= last or not positive(price):
                return None
            last = when
        if last:
            return {"asOf": last, "price": price}
    except (OSError, HTTPException, ValueError):
        return None


def validate(raw, refresh=False):
    symbol = raw["symbol"].strip().upper()
    venue = " ".join(raw["exchange"].upper().split())
    venue = ALIASES.get(venue, venue)
    code = raw["currency"]
    broker = raw["broker"].strip()
    if not broker_key(broker) or len(broker) > 80 or not broker.isprintable():
        raise LotError("Enter a broker name up to 80 characters.")
    if (not re.fullmatch(r"[A-Z0-9][A-Z0-9.-]{0,15}", symbol) or symbol.endswith(".AX")
            or not venue.isprintable() or not 1 <= len(venue) <= 32 or code not in CODES):
        raise LotError("Use the local ticker without .AX, exchange and quote currency.")
    units, amount = positive(raw["units"]), positive(raw["amount"])
    if raw["basis"] not in ("unit", "total") or type(raw["issuer"]) is not bool:
        raise LotError("Choose a cost basis and quote source.")
    with localcontext() as ctx:
        ctx.prec = 40
        cost = amount if raw["basis"] == "total" else units * amount
        if cost >= 10**12:
            raise LotError("Purchase cost must be below one trillion.")
        lot = dict(symbol=symbol, exchange=venue, currency=code, broker=broker, date=day(raw["date"]),
                   units=raw["units"], amount=raw["amount"], basis=raw["basis"], issuer=raw["issuer"])
        eligible = venue == "ASX" and code == "AUD" and re.fullmatch("[A-Z0-9]{2,6}", symbol)
        if lot["issuer"] and not eligible:
            raise LotError("Issuer NAV is only available for Betashares ASX funds in AUD.")
        quote = nav(symbol) if refresh and lot["issuer"] else raw.get("quote")
        if quote:
            if (not lot["issuer"] or day(quote["asOf"]) < lot["date"]
                    or positive(quote["price"]) * units >= 10**12):
                if not refresh:
                    raise LotError("Invalid saved quote.")
            else:
                lot["quote"] = {"price": quote["price"], "asOf": quote["asOf"]}
    return lot, format(cost, "f")


def identity(lot):
    return (broker_key(lot["broker"]), lot["symbol"], lot["exchange"], lot["currency"],
            lot["date"], Decimal(lot["units"]))


def display(key, lot, covered, table):
    record, cost = validate(lot)
    if record != lot:
        raise LotError("Check the saved holding before editing.")
    row = dict(record, id=key, cost=cost, covered=broker_key(record["broker"]) in covered)
    code = record["currency"]
    rates = table["rates"]
    if code == "AUD":
        row["audRate"] = 1
    elif code in rates:
        row.update(audRate=rates["AUD"] / rates[code], fxDate=table["date"])
    if "quote" in record:
        row.update(record["quote"], source="Betashares daily NAV")
    return row


def read_state(path):
    if not path.exists():
        return {"revision": "", "lots": {}}
    state = json.loads(path.read_text(encoding="utf8"))
    for lots in [state["lots"], state.get("undo", {})]:
        keys = set()
        for key, item in lots.items():
            if not re.fullmatch("[a-f0-9]{32}", key) or validate(item)[0] != item or identity(item) in keys:
                raise LotError("Invalid or duplicate saved holding.")
            keys.add(identity(item))
    return state


def sign(secret, payload):
    data = json.dumps(payload, sort_keys=True).encode()
    return hmac.digest(secret, b"manual-lots:" + data, "sha256").hex()


def operate(history, secret, request):
    root = history.parent
    path = root / "manual_holdings.json"
    action = request["action"]
    lot = None
    if action == "preview":
        # Do not hold a ledger lock during a public ticker lookup.
        raw = request["lot"]
        raw.pop("quote", None)
        lot, _ = validate(raw, refresh=True)
    if action in ("save", "undo", "remove"):
        with ledger_lock(history):
            return process(root, path, secret, request)
    return process(root, path, secret, request, lot)


def process(root, path, secret, request, draft=None):
    if any((root / name).exists() for name in (".pending-statement-import", ".statement-import-category")):
        raise LotError("Finish the pending ledger change first.")
    state = read_state(path)
    revision, lots = state["revision"], state["lots"]
    index = root / "index.html"
    worth = _previous_net_worth(index)
    if worth is None and index.exists():
        raise LotError("Cannot verify the saved portfolio. Rebuild the dashboard first.")
    worth = worth or {}
    files = load_import_log(root / "statement_import_log.json")["files"]
    statements = list(worth.get("investmentStatements", []))
    statements.extend(entry["investment_statement"] for entry in files.values() if entry.get("investment_statement"))
    covered = {broker_key(r["provider"]) for r in statements}
    covered.update(broker_key(r["account"]) for r in worth.get("holdings", []))
    table = read_rates()
    action = request["action"]
    if action == "list":
        return dict(revision=revision, lots=[display(k, v, covered, table) for k, v in lots.items()],
                    catalog=CATALOG, currencies=CODES, undo="undo" in state)
    if request["revision"] != revision:
        raise LotError("Holdings changed. Reload before editing.")
    result = {"revision": secrets.token_hex(16)}
    if action == "undo":
        if any(lots.get(k) != v and broker_key(v["broker"]) in covered for k, v in state["undo"].items()):
            raise LotError("Cannot restore a holding now covered by an import.")
        result["lots"] = state["undo"]
    elif action in ("preview", "save", "remove"):
        key = request["id"]
        if not isinstance(key, str):
            raise LotError("Invalid lot identifier.")
        if key and key not in lots:
            raise LotError("Holding no longer exists.")
        next_lots = lots.copy()
        if action == "remove":
            del next_lots[key]
        else:
            if action == "save":
                draft = request["lot"]
            payload = {"id": key, "revision": revision, "lot": draft}
            if action == "save" and not hmac.compare_digest(sign(secret, payload), request["token"]):
                raise LotError("Preview the holding again.")
            row = display(key, draft, covered, table)
            if row["covered"]:
                raise LotError("Imported positions already cover this broker.")
            if any(identity(item) == identity(draft) for k, item in lots.items() if k != key):
                raise LotError("Same broker, listing, date and units already saved.")
            if action == "preview":
                return dict(payload, token=sign(secret, payload), preview=row)
            next_lots[key or secrets.token_hex(16)] = draft
        result.update(lots=next_lots, undo=lots)
    else:
        raise LotError("Unknown holding action.")
    _write_text_atomically(path, json.dumps(result))
    return {"ok": True}
