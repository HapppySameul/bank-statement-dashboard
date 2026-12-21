"""Validate brokerage statements separately from bank-account transactions.

Broker NAV includes securities, cash and market movements. These amounts are
source evidence for the investment portfolio, not bank deposits or spending.
"""
import hashlib
import re
from datetime import datetime
from decimal import Decimal, InvalidOperation

import fitz

from retail_statement import page_rows, read_period, row_text


AMOUNT = re.compile(r"\(?[-+]?\$?\s*\d[\d,]*\.\d{2}\)?")
NUMBER = re.compile(r"[-+]?\d[\d,]*(?:\.\d+)?")


def detect_investment_statement(text: str) -> str | None:
    if re.search(r"\bBetashares Direct\s+(?:Annual|Periodic|Quarterly|Monthly)\s+Statement\b", text, re.I):
        return "Betashares Direct"
    if re.search(r"\bInteractive Brokers\b", text, re.I) and re.search(r"\b(?:MTM Summary|Activity Statement)\b", text, re.I):
        return "Interactive Brokers"
    return None


def decimal_amount(value: str) -> Decimal:
    value = value.strip()
    if value == "-":
        return Decimal(0)
    if value.startswith("(") and value.endswith(")"):
        return -Decimal(value[1:-1].replace("$", "").replace(",", "").strip())
    return Decimal(value.replace("$", "").replace(",", "").strip())


def close_to(left: Decimal, right: Decimal, cents: int = 0) -> bool:
    return abs(left - right) <= Decimal(cents) / 100


def account_identity(provider: str, account: str) -> dict:
    return {
        "account_id": hashlib.sha256(f"{provider}|{account}".encode()).hexdigest()[:24],
        "account_label": f"{provider} • {account[-4:]}",
    }


def _monetary_words(row, min_x=0) -> list[Decimal]:
    return [decimal_amount(word.text) for word in row if word.left >= min_x and AMOUNT.fullmatch(word.text)]


def _read_betashares(document) -> dict:
    cover = page_rows(document[0])
    period = read_period("\n".join(map(row_text, cover)))
    account = None
    components = {}
    active = False
    for row in cover:
        text = row_text(row)
        match = re.fullmatch(r"Account number\s+([0-9]{6,})", text, re.I)
        if match:
            account = match.group(1)
        if re.match(r"Opening Balance as at", text, re.I):
            active = True
        if not active:
            continue
        values = _monetary_words(row, 450)
        if values:
            if len(values) != 1:
                raise ValueError("Ambiguous Betashares account-summary value")
            label = row_text([word for word in row if word.left < 450])
            if label.lower().startswith("opening balance"):
                label = "Opening balance"
            elif label.lower().startswith("closing balance"):
                label = "Closing balance"
            if label in components:
                raise ValueError("Duplicate Betashares balance-summary field")
            components[label] = values[0]
        if re.match(r"Closing Balance as at", text, re.I):
            break
    if not account or not {"Opening balance", "Closing balance", "Deposits into the cash account",
                           "Withdrawals from the cash account"}.issubset(components):
        raise ValueError("Betashares statement account or balance summary is incomplete")
    opening = components["Opening balance"]
    closing = components["Closing balance"]
    if not close_to(sum(value for key, value in components.items() if key != "Closing balance"), closing):
        raise ValueError("Betashares account-summary movements do not match closing value")

    holdings = []
    cash_gross = cash_net = None
    total_gross = total_net = None
    transactions = []
    transaction_totals = None
    in_holdings = in_transactions = False
    for page in document:
        for row in page_rows(page):
            text = row_text(row)
            if re.match(r"Account value as at", text, re.I):
                in_holdings = True
            if text == "Transaction list":
                in_holdings = False
                in_transactions = True
                continue
            if in_holdings:
                amounts = _monetary_words(row, 350)
                if text.startswith("Cash account ") and len(amounts) == 3:
                    cash_gross, _, cash_net = amounts
                elif text.startswith("Total account value") and len(amounts) == 2:
                    total_gross, total_net = amounts
                    in_holdings = False
                elif len(amounts) == 3:
                    symbol = re.search(r"\(([A-Z0-9.]+)\)", row_text([word for word in row if word.left < 250]))
                    quantity = next((word.text for word in row if 250 <= word.left < 310 and NUMBER.fullmatch(word.text)), None)
                    if symbol and quantity is not None:
                        gross, costs, net = amounts
                        if not close_to(gross - abs(costs), net, 1):
                            raise ValueError("Betashares holding gross and net values disagree")
                        holdings.append({"symbol": symbol.group(1), "quantity": float(decimal_amount(quantity)),
                                         "currency": "AUD", "market_value": float(gross)})
            if in_transactions:
                if re.match(r"\d{2}/\d{2}/\d{4}\b", text):
                    amounts = _monetary_words(row, 350)
                    if len(amounts) != 3:
                        raise ValueError("A Betashares transaction is missing its three monetary columns")
                    gross, cost, net = amounts
                    if not close_to(gross - abs(cost), net, 1):
                        raise ValueError("Betashares transaction gross, fees and net value disagree")
                    activity = row_text([word for word in row if 95 <= word.left < 160])
                    description = row_text([word for word in row if 160 <= word.left < 350])
                    transaction_date = datetime.strptime(text.split()[0], "%d/%m/%Y").date()
                    if not period[0] <= transaction_date <= period[1]:
                        raise ValueError("Betashares transaction falls outside the statement period")
                    transactions.append({"date": transaction_date.isoformat(),
                                         "activity": activity, "description": description,
                                         "gross": float(gross), "cost": float(cost), "net": float(net)})
                elif text.startswith("Total") and len(_monetary_words(row, 350)) == 3:
                    transaction_totals = _monetary_words(row, 350)
                    in_transactions = False
    if None in (cash_gross, cash_net, total_gross, total_net):
        raise ValueError("Betashares closing holdings and cash totals are missing")
    if not close_to(total_gross, closing, 1) and not close_to(total_net, closing, 1):
        raise ValueError("Betashares account value and closing holdings disagree")
    gross_holdings = sum(Decimal(str(item["market_value"])) for item in holdings)
    if not close_to(cash_gross + gross_holdings, total_gross, 1):
        raise ValueError("Betashares positions and cash do not match the printed total")
    if transaction_totals is None:
        raise ValueError("Betashares transaction totals are missing")
    for key, expected in zip(("gross", "cost", "net"), transaction_totals):
        if not close_to(sum(Decimal(str(item[key])) for item in transactions), expected):
            raise ValueError("Betashares transaction-list totals disagree")
    for activity, component in (("deposit", "Deposits into the cash account"), ("withdrawal", "Withdrawals from the cash account")):
        total = sum(Decimal(str(item["gross"])) for item in transactions if item["activity"].lower() == activity)
        if not close_to(total, components[component]):
            raise ValueError(f"Betashares {activity} transactions disagree with account summary")
    return {
        "provider": "Betashares Direct", **account_identity("Betashares Direct", account),
        "statement_start": period[0].isoformat(), "statement_end": period[1].isoformat(),
        "currency": "AUD", "opening_value": float(opening), "closing_value": float(closing),
        "cash_value": float(cash_gross), "holdings": holdings, "transactions": transactions,
        "components": {key: float(value) for key, value in components.items()},
        "checks": ["Account value movement", "Closing holdings plus cash", "Transaction totals and transfers"],
        "reconciled": True,
    }


def _rotated_rows(page) -> list[list[tuple[float, float, str]]]:
    words = []
    for word in page.get_text("words"):
        box = fitz.Rect(*word[:4]) * page.rotation_matrix
        words.append((box.y0, box.x0, word[4]))
    rows = []
    for top, left, text in sorted(words):
        if not rows or abs(rows[-1][0] - top) > 2:
            rows.append((top, []))
        rows[-1][1].append((left, top, text))
    return [sorted(row) for _, row in rows]


def _read_ibkr(document) -> dict:
    lines = [line.strip() for line in document[0].get_text().splitlines()]
    try:
        period_text = lines[lines.index("MTM Summary") + 1] if "MTM Summary" in lines else lines[lines.index("Activity Statement") + 1]
        start, end = (datetime.strptime(value.strip(), "%B %d, %Y").date() for value in period_text.split(" - "))
        account_line = lines[lines.index("Account") + 1]
        account = re.search(r"\bU\d+\b", account_line).group()
        currency = lines[lines.index("Base Currency") + 1]
        nav_start = lines.index("Net Asset Value")
        nav_end = lines.index("Time Weighted Rate of Return", nav_start)
        change_start = lines.index("Starting Value", nav_end)
        change_end = lines.index("Ending Value", change_start)
    except (ValueError, IndexError, AttributeError) as exc:
        raise ValueError("Interactive Brokers NAV summary layout is incomplete") from exc
    if start > end:
        raise ValueError("Interactive Brokers statement period is reversed")
    if currency != "USD":
        raise ValueError("Interactive Brokers position reconciliation currently supports USD base statements")
    nav_section = lines[nav_start:nav_end]
    nav = {}
    cursor = nav_section.index("Change") + 1
    while cursor < len(nav_section):
        label = nav_section[cursor]
        values = nav_section[cursor + 1:cursor + 6]
        if len(values) != 5 or not all(NUMBER.fullmatch(value) for value in values):
            raise ValueError("Interactive Brokers NAV table is incomplete")
        prior, long, short, current, change = map(decimal_amount, values)
        if not close_to(long + short, current, 1) or not close_to(current - prior, change, 1):
            raise ValueError("Interactive Brokers NAV component does not reconcile")
        nav[label] = (prior, current)
        cursor += 6
    if not {"Cash", "Stock", "Total"}.issubset(nav):
        raise ValueError("Interactive Brokers cash, stock or NAV totals are missing")
    prior, current = nav["Total"]
    for index, expected in enumerate((prior, current)):
        if not close_to(sum(values[index] for label, values in nav.items() if label != "Total"), expected, 1):
            raise ValueError("Interactive Brokers asset values do not add up to NAV")
    changes = {}
    for i in range(change_start, change_end + 1, 2):
        if i + 1 >= len(lines) or not NUMBER.fullmatch(lines[i + 1]):
            raise ValueError("Unrecognised Interactive Brokers NAV movement")
        changes[lines[i]] = decimal_amount(lines[i + 1])
    if not close_to(changes["Starting Value"], prior, 1) or not close_to(changes["Ending Value"], current, 1):
        raise ValueError("Interactive Brokers NAV table and movements disagree")
    if not close_to(sum(value for label, value in changes.items() if label != "Ending Value"), current, 1):
        raise ValueError("Interactive Brokers NAV movements do not reconcile")

    holdings = []
    position_section = False
    printed_stocks = None
    stock_currency = None
    for page in document:
        for row in _rotated_rows(page):
            text = " ".join(word for _, _, word in row)
            if text.startswith("Positions and Mark-to-Market Profit and Loss") and printed_stocks is None:
                position_section = True
            if not position_section:
                continue
            if text in ("USD", "AUD", "CNY", "EUR", "GBP", "HKD"):
                stock_currency = text
            if text.startswith("Total Stocks"):
                values = [decimal_amount(word) for left, _, word in row if left >= 400 and NUMBER.fullmatch(word)]
                if len(values) != 7:
                    raise ValueError("Interactive Brokers stock position total is unreadable")
                printed_stocks = values[1]
                position_section = False
                break
            # Consolidated symbols are aligned at the left edge; indented
            # per-account subrows are already included in those totals.
            if row and row[0][0] <= 40 and re.fullmatch(r"[A-Z0-9.\-]{1,15}", row[0][2]):
                numeric = [word for left, _, word in row if left >= 210 and (NUMBER.fullmatch(word) or word == "-")]
                if len(numeric) == 11:
                    if stock_currency != currency:
                        raise ValueError("Interactive Brokers mixed-currency positions need separate verification")
                    qty = decimal_amount(numeric[1])
                    value = decimal_amount(numeric[5])
                    holdings.append({"symbol": row[0][2], "quantity": float(qty), "currency": currency,
                                     "market_value": float(value)})
    if printed_stocks is None or not holdings:
        raise ValueError("Interactive Brokers consolidated stock positions are missing")
    stock_sum = sum(Decimal(str(item["market_value"])) for item in holdings)
    if not close_to(stock_sum, printed_stocks, 1) or not close_to(printed_stocks, nav["Stock"][1], 1):
        raise ValueError("Interactive Brokers positions do not reconcile to printed stock value")
    return {
        "provider": "Interactive Brokers", **account_identity("Interactive Brokers", account),
        "statement_start": start.isoformat(), "statement_end": end.isoformat(),
        "currency": currency, "opening_value": float(prior), "closing_value": float(current),
        "cash_value": float(nav["Cash"][1]), "holdings": holdings, "transactions": [],
        "components": {key: float(value) for key, value in changes.items()},
        "checks": ["NAV asset totals", "NAV movement reconciliation", "Consolidated stock positions"],
        "reconciled": True,
    }


def parse_investment_statement(document, provider: str) -> dict:
    try:
        if provider == "Betashares Direct":
            return _read_betashares(document)
        if provider == "Interactive Brokers":
            return _read_ibkr(document)
    except (InvalidOperation, IndexError, KeyError) as exc:
        raise ValueError(f"{provider} statement contains an incomplete financial table") from exc
    raise ValueError("Unsupported investment statement format")
