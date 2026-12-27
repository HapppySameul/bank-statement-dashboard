"""The web picker must accept only complete, dated, single-base tables."""
import json

import pytest

import display_rates


def test_complete_snapshot():
    result = display_rates.validate(display_rates.TABLE.read_bytes())
    assert list(result["rates"]) == display_rates.CODES
    assert len(result["rates"]) == 16
    assert result["rates"]["EUR"] == 100_000_000


@pytest.mark.parametrize("field, value", [
    ("base", "USD"), ("amount", 10), ("date", "2999-01-01"), ("date", "2026-02-29"),
    ("JPY", 0), ("KRW", 0.000000001), ("AUD", -1), ("CNY", "7.2"), ("USD", None),
])
def test_invalid_snapshot_fails_closed(tmp_path, monkeypatch, field, value):
    data = json.loads(display_rates.TABLE.read_bytes())
    target = data if field in data else data["rates"]
    if value is None:
        target.pop(field)
    else:
        target[field] = value
    table = tmp_path / "quotes.json"
    table.write_text(json.dumps(data))
    monkeypatch.setattr(display_rates, "TABLE", table)
    assert display_rates.read_rates() == {"rates": {"AUD": 1}}
