"""Single-account positions CSV, matching StatementCore/BrokerageCSV.swift."""
import re
from datetime import date
from decimal import Decimal, ROUND_HALF_UP, localcontext

from investment_statements import account_identity

HEADER = "Broker,Account,AsOf,Currency,Exchange,Symbol,Units,Price,Value,Cash,Total"
ALIASES = {"XASX": "ASX", "ARCX": "NYSE ARCA", "ARCA": "NYSE ARCA",
           "NYSEARCA": "NYSE ARCA", "XNAS": "NASDAQ", "XETR": "XETRA"}


class PositionError(ValueError):
    pass


def money(text):
    if not re.fullmatch(r"-?[0-9]{1,11}(?:\.[0-9]{1,2})?", text):
        raise PositionError("Use amounts with at most two decimal places.")
    return Decimal(text)


def parse_positions(data):
    if len(data) > 1_000_000:
        raise PositionError("Select a CSV of at most 1 MB.")
    try:
        lines = data.decode("utf-8-sig").replace("\r\n", "\n").rstrip("\n").split("\n")
    except UnicodeDecodeError:
        raise PositionError("Use a UTF-8 positions CSV.") from None
    if not 2 <= len(lines) <= 2001 or lines[0] != HEADER:
        raise PositionError("Expected 1–2,000 positions with header " + HEADER)
    rows = []
    for i, line in enumerate(lines[1:], 2):
        if len(line.encode()) >= 512 or line.count(",") != 10:
            raise PositionError(f"Expected 11 unquoted columns on line {i}.")
        rows.append(line.split(","))
    first = rows[0]
    broker, account, day, currency = first[:4]
    if (broker, currency) == ("IBKR", "USD") and re.fullmatch("U[0-9]{5,16}", account):
        provider = "Interactive Brokers"
    elif (broker, currency) == ("Betashares", "AUD") and re.fullmatch("[0-9]{6,20}", account):
        provider = "Betashares Direct"
    else:
        raise PositionError("Use IBKR with a U account and USD or Betashares with a numeric account and AUD.")
    try:
        valid_day = date.fromisoformat(day)
    except ValueError:
        valid_day = None
    if not valid_day or valid_day.isoformat() != day or valid_day > date.today():
        raise PositionError("Use YYYY-MM-DD on or before today.")
    cash, total = map(money, first[-2:])
    calculated = cash
    seen = set()
    holdings = []
    for i, row in enumerate(rows, 2):
        exchange, symbol, units, price, value = row[4:9]
        if (row[:4] != first[:4] or row[-2:] != first[-2:]
                or not re.fullmatch("[A-Z][A-Z0-9]{1,11}(?: [A-Z0-9]{1,8})?", exchange)
                or not re.fullmatch(r"[A-Z0-9][A-Z0-9.\-]{0,14}", symbol)
                or not all(re.fullmatch(r"[0-9]{1,11}(?:\.[0-9]{1,10})?", x) for x in (units, price))):
            raise PositionError(f"Check account, date, currency, totals and position on line {i}.")
        exchange = ALIASES.get(exchange, exchange)
        if exchange == "ASX":
            symbol = symbol.removesuffix(".AX")
        if (exchange, symbol) in seen:
            raise PositionError(f"Duplicate listing on line {i}.")
        seen.add((exchange, symbol))
        amount = money(value)
        with localcontext() as ctx:
            ctx.prec = 44
            product = (Decimal(units) * Decimal(price)).quantize(Decimal(".01"), rounding=ROUND_HALF_UP)
        if amount <= 0 or product != amount:
            raise PositionError(f"Units × price must match a positive value on line {i}.")
        calculated += amount
        holdings.append(dict(exchange=exchange, symbol=symbol, quantity=units, price=price,
                             market_value=float(amount), currency=currency))
    if calculated != total:
        raise PositionError("Positions plus cash must equal the statement total.")
    return dict(provider=provider, **account_identity(provider, account), statement_start=day, statement_end=day,
                currency=currency, closing_value=float(total), cash_value=float(cash), holdings=holdings,
                transactions=[], checks=["CSV point-in-time valuation", "Units × price", "Positions + cash"],
                reconciled=True, source_format="csv")
