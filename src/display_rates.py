"""Offline display quotes. Refresh explicitly with python src/display_rates.py."""
import json
from datetime import datetime, timezone
from decimal import Decimal
from pathlib import Path
from urllib.request import urlopen

CODES = "AUD USD INR CNY HKD JPY EUR GBP CHF CAD SGD NZD KRW SEK NOK MXN".split()
TABLE = Path(__file__).with_suffix(".json")


def validate(raw):
    table = json.loads(raw, parse_float=Decimal)
    day = datetime.strptime(table["date"], "%Y-%m-%d").date()
    if (table["base"] != "EUR" or table["amount"] != 1 or day.isoformat() != table["date"]
            or day > datetime.now(timezone.utc).date()):
        raise ValueError("Invalid quote date or base")
    rates = {}
    for code in CODES:
        value = 1 if code == "EUR" else table["rates"][code]
        if type(value) not in (Decimal, int) or not 0 < value < 100000:
            raise ValueError("Invalid quote")
        units = value * 100_000_000
        if int(units) != units:
            raise ValueError("Unsupported precision")
        rates[code] = int(units)
    return {"date": table["date"], "rates": rates}


def read_rates():
    try:
        return validate(TABLE.read_bytes())
    except (OSError, KeyError, ValueError, TypeError, ArithmeticError):
        return {"rates": {"AUD": 1}}


if __name__ == "__main__":
    with urlopen("https://api.frankfurter.dev/v1/latest", timeout=10) as response:
        data = response.read(65536)
    validate(data)
    temporary = TABLE.with_suffix(".tmp")
    temporary.write_bytes(data + b"\n")
    temporary.replace(TABLE)
