import argparse
import hashlib
import html
import json
import os
import re
import shutil
import tempfile
import unicodedata
from collections import Counter, defaultdict
from contextlib import contextmanager
from functools import lru_cache
from datetime import date, datetime, timedelta
from pathlib import Path
from typing import Dict, Iterable, List, Optional, Tuple

from display_rates import read_rates

import fitz
import pandas as pd
from plotly.offline import get_plotlyjs

from net_worth import net_worth_for_dashboard
from retail_statement import detect_retail_bank, read_statement as read_retail_statement
from bank_profiles import BANK_PROFILES
from investment_statements import detect_investment_statement, parse_investment_statement


MONTHS = {
    "jan": 1,
    "feb": 2,
    "mar": 3,
    "apr": 4,
    "may": 5,
    "jun": 6,
    "jul": 7,
    "aug": 8,
    "sep": 9,
    "oct": 10,
    "nov": 11,
    "dec": 12,
}

EXPECTED_COLUMNS = [
    "transaction_id",
    "source_file",
    "source_page",
    "statement_page",
    "statement_start",
    "statement_end",
    "date",
    "raw_description",
    "merchant",
    "debit",
    "credit",
    "signed_amount",
    "amount",
    "kind",
    "category",
    "subcategory",
    "category_source",
    "rule_id",
    "confidence",
    "review_status",
    "quality_flag",
    "account_id",
]

CATEGORY_RULES = [
    ("groceries_supermarket", "Groceries", "Supermarket", [r"\bsupermarket\b", r"\bgrocer(?:y|ies)?\b", r"\baldi\b", r"\bcoles\b", r"\bwoolworths\b"]),
    ("groceries_fresh_food", "Groceries", "Fresh food", [r"\bbutcher\b", r"\bfish market\b", r"\bseafoods?\b", r"\bfruit\b", r"\bvegies?\b", r"\bvegetables?\b", r"\bpoultry\b"]),
    ("groceries_specialty", "Groceries", "Specialty grocery", [r"\basian super\b", r"\basian g\b", r"\bfood store\b", r"\bsmallgoods\b"]),
    ("dining_delivery", "Dining & Takeaway", "Food delivery", [r"\beasi(?: au)?\b", r"\bdoordash\b"]),
    ("dining_fast_food", "Dining & Takeaway", "Fast food", [r"\bmcdonalds?\b", r"\bkfc\b", r"\bhungry jacks?\b", r"\bhjs\b", r"\bkebabs?\b", r"\bpizza\b", r"\bfried chick(?:en)?\b"]),
    ("dining_restaurant", "Dining & Takeaway", "Restaurant", [r"\brestaurant\b", r"\bbbq\b", r"\bsushi\b", r"\bnoodle\b", r"\bkitchen\b", r"\bbuffe(?:t)?\b", r"\bpizzeria\b", r"\bgrill\b", r"\bfood republic\b", r"\bhaidi(?:lao)?\b", r"\bjapanese\b", r"\bsichuan\b", r"\byunnan\b", r"\bramen\b", r"\bdumpling\b", r"\bpho\b", r"\bpepperlunch\b", r"\bhot pot\b", r"\broast ch(?:icken)?\b", r"\bpancakes?\b"]),
    ("dining_named_eatery", "Dining & Takeaway", "Restaurant and takeaway", [r"\broast(?:ed)? chicken\b", r"\bcrepes\b", r"\bsatay\b", r"\bsoul origin\b", r"\bdominos\b"]),
    ("cafes_drinks", "Cafes & Drinks", "Cafe and drinks", [r"\bcafe\b", r"\bcoffee\b", r"\btea\b", r"\bbakery\b", r"\bbreadtop\b", r"\bdessert\b", r"\byo chi\b", r"\bmocha\b", r"\bcroissanterie\b", r"\broasters?\b"]),
    ("cafes_sweets", "Cafes & Drinks", "Dessert and drinks", [r"\bhokkaido baked chees\b", r"\bkoko black\b", r"\bmessina\b", r"\bcoca cola\b", r"\bcocacola\b"]),
    ("transport_public", "Transport", "Public transport", [r"\bmyki\b", r"\bdepartment of transport\b", r"\bpublic transport\b", r"\btram\b", r"\btrain\b"]),
    ("transport_parking", "Transport", "Parking", [r"\bparking\b"]),
    ("transport_vehicle", "Transport", "Vehicle and licensing", [r"\bvic roads\b", r"\bvicroads\b", r"\btaxi\b", r"\buber\b", r"\bdidi(?:mobility)?\b"]),
    ("transport_coach", "Transport", "Airport coach", [r"\bskybus\b"]),
    ("transport_fuel", "Transport", "Fuel", [r"\bshell\b", r"\bservice station\b", r"\bpetrol\b"]),
    ("health_pharmacy", "Health", "Pharmacy", [r"\bchemist\b", r"\bpharmacy\b", r"\bcwh\b", r"\bamcal\b"]),
    ("health_medical", "Health", "Medical", [r"\bmedical\b", r"\bdental\b", r"\bdoctor\b", r"\bgp\b"]),
    ("retail_clothing", "General Retail", "Clothing", [r"\blululemon\b", r"\buniqlo\b", r"\bshein\b"]),
    ("retail_beauty", "General Retail", "Beauty", [r"\bkiehls\b", r"\bmecca\b"]),
    ("retail_department", "General Retail", "Department store", [r"\bkmart\b", r"\btarget\b", r"\bmyer\b", r"\bdavid jones\b", r"\bbig w\b"]),
    ("retail_home", "General Retail", "Home and hardware", [r"\bbunnings\b"]),
    ("retail_general", "General Retail", "General retail", [r"\bretail\b", r"\bpop mart\b", r"\bminiso\b", r"\bafterpay\b"]),
    ("retail_gift_cards", "General Retail", "Gift cards", [r"\bgift cards?\b", r"\bshopback gift\b"]),
    ("services_repairs", "Services", "Repairs and maintenance", []),
    ("pets", "Pets", "Pet supplies", [r"\bpetbarn\b", r"\bpet\b"]),
    ("entertainment", "Entertainment", "Cinema and recreation", [r"\bhoyts\b", r"\bcinema\b", r"\bmovie\b", r"\bnetflix\b", r"\bspotify\b", r"\bgaming\b", r"\bboard game\b", r"\bkaraoke\b", r"\bmuseums? board\b"]),
    ("housing_rent", "Housing & Rent", "Rent", [r"\brent\b", r"\breal es(?:tate)?\b"]),
    ("utilities", "Utilities", "Household utilities", [r"\belectricity\b", r"\bgas\b", r"\bwater\b", r"\binternet\b", r"\btelstra\b", r"\boptus\b"]),
    ("government_fees", "Government & Fees", "Government and council", [r"\bcouncil\b", r"\baustralia post\b", r"\bpost melb\b", r"\baust(?:ralian)? federal police\b"]),
    ("cash_atm", "Cash & ATM", "Cash withdrawal", [r"\batm\b", r"\bcash withdrawal\b", r"\babm (?:cash )?withdrawal\b"]),
]

STATEMENT_PASSWORD_FILE = "statement_password.txt"

# The dashboard embeds the whole ledger, so every place that serves it (the local
# editing server and the Cloudflare `_headers` file) sends these headers: never
# cache or index the page, never send it as a referrer, never frame it, and only
# let it talk back to its own origin.
DASHBOARD_CONTENT_SECURITY_POLICY = "; ".join(
    [
        "default-src 'none'",
        "script-src 'unsafe-inline' 'unsafe-eval'",
        "style-src 'unsafe-inline'",
        "img-src 'self' data: blob:",
        "font-src data:",
        "connect-src 'self'",
        "worker-src blob:",
        "base-uri 'none'",
        "form-action 'none'",
        "frame-ancestors 'none'",
    ]
)
DASHBOARD_SECURITY_HEADERS = {
    "Cache-Control": "no-store, private",
    "Content-Security-Policy": DASHBOARD_CONTENT_SECURITY_POLICY,
    "Referrer-Policy": "no-referrer",
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "X-Robots-Tag": "noindex, nofollow, noarchive",
    "Permissions-Policy": "camera=(), microphone=(), geolocation=(), payment=()",
}


def normalize_merchant(text: str) -> str:
    normalized = re.sub(r"[^a-z0-9]+", " ", str(text).lower()).strip()
    return re.sub(r"\s+", " ", normalized)


def load_known_categories(path: Path) -> Dict[str, object]:
    if not path.exists():
        return {"version": 2, "manual_overrides": {}, "aliases": []}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        raise ValueError(f"Invalid category configuration: {path}") from exc

    if not isinstance(data, dict):
        raise ValueError(f"Category configuration must be a JSON object: {path}")

    if data.get("version") == 2:
        data.setdefault("manual_overrides", {})
        data.setdefault("aliases", [])
        data.setdefault("rule_patterns", {})
        return data

    # Legacy flat maps remain readable, but are treated as reviewable overrides.
    return {
        "version": 2,
        "manual_overrides": {
            normalize_merchant(key): {"category": str(value), "subcategory": "Legacy override"}
            for key, value in data.items()
        },
        "aliases": [],
    }


def _parse_money(value: str) -> Optional[float]:
    cleaned = str(value).replace(",", "").strip()
    if not re.fullmatch(r"\d+(?:\.\d{1,2})?", cleaned):
        return None
    return float(cleaned)


def _group_word_rows(words: Iterable[Tuple]) -> List[Tuple[float, List[Tuple[float, str]]]]:
    positioned = sorted((float(word[1]), float(word[0]), str(word[4])) for word in words)
    rows: List[Tuple[float, List[Tuple[float, str]]]] = []
    for y, x, text_value in positioned:
        if rows and abs(rows[-1][0] - y) <= 1.2:
            rows[-1][1].append((x, text_value))
        else:
            rows.append((y, [(x, text_value)]))
    for _, items in rows:
        items.sort(key=lambda item: item[0])
    return rows


def _row_text(items: List[Tuple[float, str]], start_x: float = 0, end_x: float = 10_000) -> str:
    return " ".join(text_value for x, text_value in items if start_x <= x < end_x).strip()


def _column_money(items: List[Tuple[float, str]], start_x: float, end_x: float) -> Optional[float]:
    candidates = [_parse_money(text_value) for x, text_value in items if start_x <= x < end_x]
    values = [value for value in candidates if value is not None]
    return values[-1] if values else None


def _is_hsbc_transaction_row(date_cell: str, date_match: Optional[re.Match[str]]) -> bool:
    """Reject account-summary rows that place an account number in the debit column.

    HSBC's zero-activity statements repeat account headers inside the transaction
    area. Those headers have a non-date value in the date column and an account
    number where the parser normally expects a debit. Real transaction rows either
    carry a date or leave the date column blank while continuing the current date.
    """
    return not date_cell.strip() or date_match is not None


def _extract_statement_period(text: str) -> Optional[Tuple[date, date]]:
    match = re.search(
        r"STATEMENT\s+PERIOD(?:\s+FROM)?\s+(\d{1,2}\s+[A-Za-z]{3}\s+\d{4})\s+TO\s+(\d{1,2}\s+[A-Za-z]{3}\s+\d{4})",
        text,
        re.I,
    )
    if not match:
        return None
    return (
        datetime.strptime(match.group(1).title(), "%d %b %Y").date(),
        datetime.strptime(match.group(2).title(), "%d %b %Y").date(),
    )


def _extract_ing_statement_period(text: str) -> Optional[Tuple[date, date]]:
    """Read the start/end fields used by ING interim statements."""
    match = re.search(
        r"Statement\s+Start\s+Date\s+(\d{1,2}\s+[A-Za-z]{3}\s+\d{4}).*?"
        r"Statement\s+End\s+Date\s+(\d{1,2}\s+[A-Za-z]{3}\s+\d{4})",
        text,
        re.I | re.S,
    )
    if not match:
        return None
    return (
        datetime.strptime(match.group(1).title(), "%d %b %Y").date(),
        datetime.strptime(match.group(2).title(), "%d %b %Y").date(),
    )


def _parse_ing_money(value: str) -> Optional[float]:
    """Parse ING's currency cells, which include `$` and may include a minus sign."""
    cleaned = str(value).replace(",", "").replace("$", "").strip()
    if not re.fullmatch(r"-?\d+(?:\.\d{1,2})?", cleaned):
        return None
    return float(cleaned)


def _ing_column_money(items: List[Tuple[float, str]], start_x: float, end_x: float) -> Optional[float]:
    values = [_parse_ing_money(text_value) for x, text_value in items if start_x <= x < end_x]
    parsed = [value for value in values if value is not None]
    return parsed[-1] if parsed else None


def _date_within_statement(day: int, month_name: str, period_start: date, period_end: date) -> date:
    month = MONTHS[month_name.lower()]
    candidates = [date(year, month, day) for year in sorted({period_start.year, period_end.year})]
    valid = [candidate for candidate in candidates if period_start <= candidate <= period_end]
    if len(valid) != 1:
        raise ValueError(
            f"Could not resolve {day} {month_name} inside statement period {period_start} to {period_end}"
        )
    return valid[0]


CARD_SUFFIX = re.compile(
    r"\s*[\\]?\s+(?:(?:eftpos|visa|mastercard|debit|card)\s+)?"
    r"purchase\s*[-–]?\s*card\s+[*xX\d]+\s*$", re.I,
)
PROCESSOR_PREFIX = re.compile(r"^(?:SQ|SQUARE|KPAY|PAYPAL|SP|ZLR)\s*\*\s*", re.I)
ABN_PATTERN = re.compile(r"\bABN\s*[:#-]?\s*(\d{2}\s?\d{3}\s?\d{3}\s?\d{3})(?!\d)", re.I)


def _merchant_display(text: str) -> str:
    """Remove bank metadata and explicit processor prefixes from a merchant name."""
    body = CARD_SUFFIX.sub("", str(text).strip()).strip(" \\-")
    if re.match(r"^PAYPAL\s*\*", body, re.I):
        body = re.sub(r"\s+CWA[A-Z0-9]{4}$", "", body, flags=re.I)
    body = PROCESSOR_PREFIX.sub("", body)
    body = ABN_PATTERN.sub("", body).strip(" -")
    return body or "Unknown merchant"


def _merchant_identity(text: str) -> str:
    key = normalize_merchant(_merchant_display(text))
    return key if key not in {"unknown merchant", "unknown", "nan", "none", "bank transfer", "paypal", "square", "eftpos", "card purchase"} else ""


def _explicit_abn(text: str) -> str:
    numbers = {re.sub(r"\s", "", number) for number in ABN_PATTERN.findall(text)}
    if len(numbers) != 1:
        return ""
    number = numbers.pop()
    digits = [int(digit) for digit in number]
    digits[0] -= 1
    weights = (10, 1, 3, 5, 7, 9, 11, 13, 15, 17, 19)
    return number if sum(digit * weight for digit, weight in zip(digits, weights)) % 89 == 0 else ""


def _clean_merchant(raw_description: str) -> str:
    raw = re.sub(r"\s+", " ", raw_description).strip()
    lower = raw.lower()

    if "cashback" in lower:
        match = re.search(r"\d{1,2}:\d{2}:\d{2}\s+(.+?)\s+2%\s+Cashback", raw, re.I)
        return match.group(1).strip(" -") if match else "Cashback"

    if re.search(r"\brent\b", raw, re.I) and raw.upper().startswith("RTP"):
        return "Rent payment"

    if raw.upper().startswith("RTP"):
        return "Bank transfer"

    if raw.upper().startswith(("TRANSFER TO", "TRANSFER FROM")):
        return "Bank transfer"

    raw = ABN_PATTERN.sub("", raw).strip()
    if re.match(r"^EFTPOS\s+VISA\s+AUD\s+", raw, re.I):
        body = re.sub(r"^EFTPOS\s+VISA\s+AUD\s+", "", raw, flags=re.I)
        tokens = body.split()
        merchant_tokens: List[str] = []
        for token in tokens:
            if re.search(r"\d{5,}", token):
                break
            merchant_tokens.append(token)
        merchant = " ".join(merchant_tokens).strip(" -")
        return merchant or "Unknown merchant"

    body = re.sub(r"^(?:TEN|TAN)\d+\s+", "", raw, flags=re.I)
    body = re.sub(r"\s+\d{6,}(?:\s.*)?$", "", body)
    body = re.sub(r"^\d{1,2}[A-Z]{3}\d{2}\s+", "", body, flags=re.I)
    return body.strip(" -") or "Unknown merchant"


def _looks_like_named_transfer(raw_description: str) -> bool:
    if re.match(r"^(?:EFTPOS|ATM|ABM|CASH WITHDRAWAL)\b", raw_description, re.I) or ABN_PATTERN.search(raw_description):
        return False
    return bool(
        re.fullmatch(r"[A-Za-z][A-Za-z .'-]+\s+\d{6,}(?:\s+.*)?", raw_description.strip())
    )


def _rule_patterns(known_map: Optional[Dict[str, object]], rule_id: str, patterns: List[str]) -> List[str]:
    """Built-in patterns for a category rule plus any added in the local category file.

    Merchant names that only make sense for one person (a local cafe, a landlord's
    agency) belong in the git-ignored `merchant_categories.json` under
    `rule_patterns`, keyed by rule id, rather than in this file.
    """
    extra = known_map.get("rule_patterns", {}) if isinstance(known_map, dict) else {}
    local = extra.get(rule_id, []) if isinstance(extra, dict) else []
    if not isinstance(local, list):
        return list(patterns)
    return list(patterns) + [str(pattern) for pattern in local if pattern]


def _infer_kind(raw_description: str, debit: float, credit: float, known_map: Optional[Dict[str, object]] = None) -> str:
    lower = raw_description.lower()
    is_transfer = raw_description.upper().startswith(("RTP", "TAN", "TEN", "TRANSFER TO", "TRANSFER FROM")) or _looks_like_named_transfer(raw_description)
    housing_patterns = next(patterns for rule_id, _, _, patterns in CATEGORY_RULES if rule_id == "housing_rent")
    is_housing = any(re.search(pattern, lower) for pattern in _rule_patterns(known_map, "housing_rent", housing_patterns))

    if credit > 0:
        if "cashback" in lower:
            return "cashback"
        if re.match(r"^(?:EFTPOS|ATM|ABM|CASH WITHDRAWAL)\b", raw_description, re.I) or ABN_PATTERN.search(raw_description):
            return "refund"
        if is_transfer:
            return "incoming_transfer"
        return "income"
    if debit > 0:
        if is_housing:
            return "expense"
        if is_transfer:
            return "outgoing_transfer"
        return "expense"
    return "unknown"


def _infer_ing_kind(raw_description: str, debit: float, credit: float) -> str:
    """Infer ING transaction direction without treating merchant references as transfers."""
    upper = raw_description.upper()
    if credit > 0:
        if upper.startswith("TRANSFER FROM"):
            return "incoming_transfer"
        return "income"
    if debit > 0:
        if upper.startswith("TRANSFER TO"):
            return "outgoing_transfer"
        return "expense"
    return "unknown"


# Public, widely used brands and their common statement abbreviations.
BUILTIN_MERCHANTS = [
    ("Opal", "Transport", "Public transport", ("tfnsw opal fare", "opal fare")),
    ("Chemist Warehouse", "Health", "Pharmacy", ("chemist warehouse", "chemistwareho use", "chemistwh")),
    ("Bunnings", "General Retail", "Home and hardware", ("bunningsgro", "bunnings warehouse")),
    ("JB Hi-Fi", "General Retail", "Electronics", ("jb hi fi", "jbhifi")),
    ("Amazon", "General Retail", "Online shopping", ("amazon reta", "amazon au", "amazon marketplace")),
    ("Bupa", "Health", "Health insurance", ("bupa hi", "bupa health insurance")),
    ("T2", "Groceries", "Specialty grocery", ("t2 tea",)),
    ("Uber Eats", "Dining & Takeaway", "Food delivery", ("uber eats", "ubereats")),
    ("Snap Fitness", "Health", "Fitness", ("snap fitness",)),
    ("Aunt Betty", "Travel", "Travel booking", ("auntbetty", "aunt betty")),
]


def _category_result(merchant, category, subcategory, source, rule_id, confidence, status):
    return dict(merchant=merchant, category=category, subcategory=subcategory,
                category_source=source, rule_id=rule_id, confidence=confidence, review_status=status)


class CategoryMatcher(dict):
    """Index one configuration for an entire import, including repeated descriptors."""

    def __init__(self, known_map):
        super().__init__(known_map)
        self.manual = {}
        self.manual_identities = {}
        self.alias_identities = {}
        self.abns = {}
        manual = self.get("manual_overrides", {})
        if isinstance(manual, dict):
            for name, value in manual.items():
                if isinstance(value, str):
                    value = {"category": value}
                if not isinstance(value, dict):
                    continue
                self.manual[normalize_merchant(name)] = value
                for identity in {_merchant_identity(name), _merchant_identity(str(value.get("canonical_merchant") or name))} - {""}:
                    self._add_identity(identity, value)
        abns = self.get("abn_overrides", {})
        if isinstance(abns, dict):
            for number, value in abns.items():
                valid = _explicit_abn(f"ABN {number}")
                if valid and isinstance(value, dict):
                    self.abns[valid] = value

        self.aliases = defaultdict(list)
        aliases = self.get("aliases", [])
        if isinstance(aliases, list):
            for position, alias in enumerate(aliases):
                if not isinstance(alias, dict) or not alias.get("match"):
                    continue
                phrase = normalize_merchant(alias["match"])
                if phrase:
                    alias = dict(alias, id=alias.get("id") or f"alias_{phrase.replace(' ', '_')}")
                    required = alias.get("requires", [])
                    qualifiers = tuple(normalize_merchant(value) for value in required) if isinstance(required, list) else ()
                    self.aliases[phrase.split()[0]].append((position, phrase, alias, qualifiers))
                    canonical = alias.get("canonical_merchant")
                    if canonical and not qualifiers:
                        self._add_identity(_merchant_identity(str(canonical)), alias, "merchant_alias")

        self.brands = defaultdict(list)
        for name, category, subcategory, phrases in BUILTIN_MERCHANTS:
            for phrase in phrases:
                self.brands[phrase.split()[0]].append((phrase, name, category, subcategory))

        self.rules = []
        for rule_id, category, subcategory, patterns in CATEGORY_RULES:
            compiled = []
            if patterns:
                compiled.append(re.compile("|".join(f"(?:{pattern})" for pattern in patterns), re.I))
            compiled.extend(re.compile(pattern, re.I) for pattern in _rule_patterns(self, rule_id, []))
            self.rules.append((rule_id, category, subcategory, compiled))
        self.match = lru_cache(maxsize=16384)(self._match)

    def _add_identity(self, key, value, source="manual_override"):
        if not key:
            return
        identities = self.manual_identities if source == "manual_override" else self.alias_identities
        if key not in identities:
            identities[key] = value
        else:
            existing = identities[key]
            if existing is None or existing.get("category") != value.get("category"):
                identities[key] = None

    def _override(self, merchant, override, source):
        canonical = str(override.get("canonical_merchant") or merchant)
        if source != "manual_override":
            manual = self.manual.get(normalize_merchant(canonical))
            if manual is not None and _merchant_identity(canonical):
                return self._override(canonical, manual, "manual_override")
        default_subcategory = "Manual override" if source != "merchant_alias" else "Other"
        rule = source if source != "merchant_alias" else str(override.get("id") or "merchant_alias")
        return _category_result(canonical,
                                str(override.get("category") or "Uncategorised"),
                                str(override.get("subcategory") or default_subcategory),
                                source, rule, float(override.get("confidence", 0.98)) if source == "merchant_alias" else 1.0,
                                str(override.get("review_status") or "auto") if source == "merchant_alias" else "reviewed")

    def _match(self, merchant, raw_text):
        display = _merchant_display(merchant)
        identity = _merchant_identity(display)
        override = self.manual.get(normalize_merchant(merchant))
        if override is not None and identity:
            return self._override(display, override, "manual_override")

        exact = self.manual_identities.get(identity)
        if exact is not None:
            return self._override(display, exact, "manual_override")

        if self.abns:
            abn = _explicit_abn(raw_text)
            if abn in self.abns:
                return self._override(display, self.abns[abn], "abn_override")

        if re.match(r"^(?:ATM|ABM)\s+(?:CASH\s+)?WITHDRAWAL\b|^CASH WITHDRAWAL\b", raw_text, re.I):
            return _category_result(display, "Cash & ATM", "Cash withdrawal", "category_rule", "cash_atm", 0.98, "auto")

        normalized = normalize_merchant(f"{merchant} {raw_text}")
        padded = f" {normalized} "
        words = set(normalized.split())
        # Keep configured alias precedence while only testing phrases whose
        # first word actually occurs in this description.
        candidates = (entry for word in words for entry in self.aliases.get(word, ()))
        matched = min(
            (entry for entry in candidates if f" {entry[1]} " in padded
             and all(f" {qualifier} " in padded for qualifier in entry[3])),
            key=lambda entry: entry[0], default=None,
        )
        if matched:
            return self._override(display, matched[2], "merchant_alias")
        exact = self.alias_identities.get(identity)
        if exact is not None:
            return self._override(display, exact, "merchant_alias")

        brand_text = identity or normalized
        for word in brand_text.split():
            for phrase, name, category, subcategory in self.brands.get(word, ()):
                if f" {phrase} " in f" {brand_text} ":
                    manual = self.manual.get(normalize_merchant(name))
                    if manual is not None:
                        return self._override(name, manual, "manual_override")
                    return _category_result(name, category, subcategory, "builtin_merchant",
                                            "brand_" + normalize_merchant(name).replace(" ", "_"), 0.98, "auto")

        for rule_id, category, subcategory, patterns in self.rules:
            if any(pattern.search(normalized) for pattern in patterns):
                return _category_result(display, category, subcategory, "category_rule", rule_id, 0.9, "auto")

        return _category_result(display, "Uncategorised", "Needs review", "unmatched", "unmatched", 0.0, "review")


def infer_category(
    merchant: str,
    amount: float,
    raw_text: str,
    known_map: Dict[str, object],
    kind: str = "expense",
) -> Dict[str, object]:
    if kind in {"incoming_transfer", "outgoing_transfer"}:
        direction = "Incoming transfer" if kind == "incoming_transfer" else "Outgoing transfer"
        return {
            "merchant": merchant,
            "category": "Transfers",
            "subcategory": direction,
            "category_source": "system",
            "rule_id": "transaction_direction",
            "confidence": 1.0,
            "review_status": "auto",
        }
    if kind == "cashback":
        return {
            "merchant": merchant,
            "category": "Income",
            "subcategory": "Cashback",
            "category_source": "system",
            "rule_id": "credit_cashback",
            "confidence": 1.0,
            "review_status": "auto",
        }
    if kind == "income":
        return {
            "merchant": merchant,
            "category": "Income",
            "subcategory": "Other income",
            "category_source": "system",
            "rule_id": "credit_income",
            "confidence": 0.8,
            "review_status": "review",
        }

    matcher = known_map if isinstance(known_map, CategoryMatcher) else CategoryMatcher(known_map or {})
    # The result is copied so parser-specific overrides cannot mutate the cache.
    return matcher.match(merchant, raw_text).copy()


def _new_transaction_id(record: Dict[str, object], occurrence: int) -> str:
    identity = "|".join(
        str(record.get(field, ""))
        for field in (
            "statement_start",
            "statement_end",
            "date",
            "raw_description",
            "debit",
            "credit",
        )
    )
    account_id = record.get("account_id")
    if account_id:
        identity = f"{account_id}|{identity}"
    return hashlib.sha256(f"{identity}|{occurrence}".encode("utf-8")).hexdigest()[:20]


def account_details(bank: str, number: str = "", name: str = "", currency: str = "AUD") -> Dict[str, str]:
    """Use statement account identifiers, never the downloaded filename."""
    number = re.sub(r"\D", "", number)
    identity = f"{bank}|{number}|{currency}" if number else f"{bank}|{normalize_merchant(name)}|{currency}"
    label = " ".join(part for part in (bank, name) if part)
    if number:
        label += f" • {number[-4:]}"
    if currency != "AUD":
        label += f" ({currency})"
    return {
        "account_id": bank if not number and not name else hashlib.sha256(identity.encode()).hexdigest()[:24],
        "account_label": label,
        **({"account_currency": currency} if currency != "AUD" else {}),
    }


def assign_transaction_ids(records: List[Dict[str, object]]) -> None:
    occurrence_counts: Dict[Tuple, int] = defaultdict(int)
    for record in records:
        identity = tuple(record.get(field) for field in (
            "account_id", "statement_start", "statement_end", "date", "raw_description", "debit", "credit"
        ))
        occurrence_counts[identity] += 1
        record["transaction_id"] = _new_transaction_id(record, occurrence_counts[identity])


def _open_statement_pdf(path: Path, password_root: Optional[Path] = None) -> fitz.Document:
    """Open a statement, authenticating encrypted PDFs without rewriting them."""
    document = fitz.open(path)
    if not document.needs_pass:
        return document

    folders = [path.parent, path.parent.parent]
    if password_root is not None:
        folders.append(password_root)
    password_path = next(
        (folder / STATEMENT_PASSWORD_FILE for folder in folders
         if (folder / STATEMENT_PASSWORD_FILE).is_file()),
        path.parent / STATEMENT_PASSWORD_FILE,
    )
    if not password_path.is_file():
        document.close()
        raise ValueError(
            f"{path.name} is password-protected, but {STATEMENT_PASSWORD_FILE} "
            f"was not found beside it"
        )

    password = password_path.read_text(encoding="utf-8").rstrip("\r\n")
    if not password:
        document.close()
        raise ValueError(f"{STATEMENT_PASSWORD_FILE} is empty")
    if document.authenticate(password) <= 0:
        document.close()
        raise ValueError(
            f"Could not unlock {path.name} with the password in {STATEMENT_PASSWORD_FILE}"
        )
    return document


def parse_statement_pdf_with_summary(
    path: Path,
    known_map: Dict[str, object],
) -> Tuple[List[Dict[str, object]], List[Dict[str, object]]]:
    document = _open_statement_pdf(path)
    try:
        return _parse_open_statement_document(path, known_map, document)
    finally:
        document.close()


def _parse_ing_open_statement_document(
    path: Path,
    known_map: Dict[str, object],
    document: fitz.Document,
) -> Tuple[List[Dict[str, object]], List[Dict[str, object]]]:
    """Parse ING interim statements with Deposit/Withdrawal/Balance columns."""
    full_text = "\n".join(page.get_text() for page in document)
    period = _extract_ing_statement_period(full_text)
    if period is None:
        raise ValueError(f"Could not read the ING statement dates from {path.name}")

    period_start, period_end = period
    summary: Dict[str, object] = {
        "statement_start": period_start.isoformat(),
        "statement_end": period_end.isoformat(),
        "opening_balance": None,
        "closing_balance": None,
        "printed_debits": None,
        "printed_credits": None,
        "computed_debits": 0.0,
        "computed_credits": 0.0,
        "debit_difference": None,
        "credit_difference": None,
        "balance_difference": None,
        "reconciliation_method": "opening_plus_deposits_minus_withdrawals_equals_closing",
        "reconciled": False,
        "bank": "ING",
        **account_details("ING"), "account_currency": "AUD",
    }
    transactions: List[Dict[str, object]] = []

    for page_index, page in enumerate(document):
        rows = _group_word_rows(page.get_text("words"))
        for _, items in rows:
            full_row = _row_text(items)
            lower = full_row.lower()

            if "brought forward" in lower:
                opening = _ing_column_money(items, 490, 580)
                if opening is not None:
                    summary["opening_balance"] = abs(opening)
                continue
            if "closing balance" in lower:
                closing = _ing_column_money(items, 490, 580)
                if closing is not None:
                    summary["closing_balance"] = abs(closing)
                continue

            date_cell = _row_text(items, 30, 130)
            date_match = re.fullmatch(r"(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})", date_cell)
            if not date_match:
                continue

            transaction_date = datetime.strptime(date_cell.title(), "%d %b %Y").date()
            if not (period_start <= transaction_date <= period_end):
                raise ValueError(
                    f"Transaction date {transaction_date} is outside the ING statement period "
                    f"{period_start} to {period_end} on PDF page {page_index + 1}"
                )

            description = _row_text(items, 130, 345)
            deposit = _ing_column_money(items, 330, 405)
            withdrawal = _ing_column_money(items, 400, 505)
            if not description or (deposit is None and withdrawal is None):
                continue

            credit = round(abs(deposit or 0.0), 2)
            debit = round(abs(withdrawal or 0.0), 2)
            raw_description = re.sub(r"\s+", " ", description).strip()
            merchant = _clean_merchant(raw_description)
            kind = _infer_ing_kind(raw_description, debit, credit)
            category = infer_category(
                merchant,
                max(debit, credit),
                raw_description,
                known_map,
                kind,
            )
            transactions.append(
                {
                    "source_file": path.name,
                    "source_page": page_index + 1,
                    "statement_page": page_index + 1,
                    "statement_start": period_start.isoformat(),
                    "statement_end": period_end.isoformat(),
                    "date": transaction_date.isoformat(),
                    "raw_description": raw_description,
                    "merchant": category["merchant"],
                    "debit": debit,
                    "credit": credit,
                    "signed_amount": round(credit - debit, 2),
                    "amount": round(max(debit, credit), 2),
                    "kind": kind,
                    "category": category["category"],
                    "subcategory": category["subcategory"],
                    "category_source": category["category_source"],
                    "rule_id": category["rule_id"],
                    "confidence": category["confidence"],
                    "review_status": category["review_status"],
                }
            )

    for record in transactions:
        record["account_id"] = summary["account_id"]
    assign_transaction_ids(transactions)

    summary["computed_debits"] = round(sum(float(row["debit"]) for row in transactions), 2)
    summary["computed_credits"] = round(sum(float(row["credit"]) for row in transactions), 2)
    if summary["opening_balance"] is not None and summary["closing_balance"] is not None:
        calculated_closing = round(
            float(summary["opening_balance"])
            + float(summary["computed_credits"])
            - float(summary["computed_debits"]),
            2,
        )
        summary["balance_difference"] = round(
            calculated_closing - float(summary["closing_balance"]),
            2,
        )
    summary["reconciled"] = (
        summary["balance_difference"] is not None
        and abs(float(summary["balance_difference"])) <= 0.01
    )
    summary["transaction_count"] = len(transactions)

    for record in transactions:
        flags: List[str] = []
        if not summary["reconciled"]:
            flags.append("statement_unreconciled")
        if record["review_status"] == "review":
            flags.append("needs_category_review")
        record["quality_flag"] = ";".join(flags)

    return transactions, [summary]


BOQ_RECONCILIATION_METHOD = "every_row_balance_and_printed_totals"


def _extract_boq_statement_period(text: str) -> Optional[Tuple[date, date]]:
    """Read BOQ's "26 Aug 2025 - 26 Feb 2026" statement period."""
    match = re.search(
        r"(\d{1,2}\s+[A-Za-z]{3}\s+\d{4})\s+-\s+(\d{1,2}\s+[A-Za-z]{3}\s+\d{4})",
        text,
    )
    if not match:
        return None
    return (
        datetime.strptime(match.group(1).title(), "%d %b %Y").date(),
        datetime.strptime(match.group(2).title(), "%d %b %Y").date(),
    )


def _boq_merchant(raw_description: str) -> str:
    """Name a BOQ transfer by its counterparty: "To: Everyday Account 123456789" -> "Everyday Account"."""
    body = re.sub(r"^(?:To|From):\s*", "", raw_description, flags=re.I)
    body = re.sub(r"\s+(?:NA|\d{3}-\d{3}\s+\d+|\d{6,})(?:\s.*)?$", "", body)
    return body.strip() or raw_description


def _pending_boq_transfer(merchant):
    return _category_result(merchant, "Uncategorised", "Check transfer", "system",
                            "possible_transfer", 0.4, "review")


def _resolve_boq_transfers(records, statements):
    """Re-evaluate both new and legacy automatic labels against the complete ledger."""
    accounts = {s["account_id"] for s in statements if s.get("bank") == "BOQ"
                and s.get("account_id") and s.get("account_currency", "AUD") == "AUD"}
    groups = defaultdict(list)
    automatic = {}
    for index, row in enumerate(records):
        account = row["account_id"]
        raw = row["raw_description"].lower()
        if account not in accounts or not raw.startswith(("to:", "from:")):
            continue
        if row["category_source"] == "dashboard_manual" and row["rule_id"] == "manual_review":
            row["kind"] = "unknown"
        if (row["category_source"] == "system" and row["review_status"] in ("auto", "review")
                and row["rule_id"] in ("possible_transfer", "transaction_direction", "boq_pair", "credit_income")):
            automatic[index] = "unknown"

        # Full account identities only. Extra text, references and partial numbers
        # cannot establish a reciprocal BOQ movement.
        match = re.fullmatch(r"(to|from): +(?:everyday account|future saver) +([0-9]{9})", raw)
        cents = round(float(row["signed_amount"]) * 100)
        if not match or not cents or not row["date"] or (match[1] == "from") != (cents > 0):
            continue
        other = account_details("BOQ", match[2])["account_id"]
        if account == other:
            continue
        sender, recipient = (other, account) if cents > 0 else (account, other)
        groups[row["date"], abs(cents), sender, recipient].append(index)

    # Count competitors before excluding saved choices or salary rules.
    for legs in groups.values():
        if len(legs) != 2 or not all(i in automatic for i in legs):
            continue
        if records[legs[0]]["account_id"] == records[legs[1]]["account_id"]:
            continue
        for i in legs:
            automatic[i] = "incoming_transfer" if float(records[i]["signed_amount"]) > 0 else "outgoing_transfer"

    for i, kind in automatic.items():
        row = records[i]
        pending = kind == "unknown"
        if pending:
            label = _pending_boq_transfer(row["merchant"])
        else:
            label = _category_result(row["merchant"], "Transfers", "Own account", "system", "boq_pair", 1.0, "auto")
        row.update(label, kind=kind, quality_flag=_review_flags(row["quality_flag"], pending))


BOQ_LABEL_FIELDS = ("kind", "category", "subcategory", "category_source", "rule_id", "confidence",
                    "review_status", "quality_flag")


def _refresh_boq_history(history, statements):
    records = history.to_dict(orient="records")
    _resolve_boq_transfers(records, statements)
    for field in BOQ_LABEL_FIELDS:
        history[field] = [row[field] for row in records]
    return records


def _parse_boq_open_statement_document(
    path: Path,
    known_map: Dict[str, object],
    document: fitz.Document,
) -> Tuple[List[Dict[str, object]], List[Dict[str, object]]]:
    """Parse BOQ savings statements with Debits/Credits/Balance columns.

    Every transaction row prints the running balance, so each row is checked
    against it, and the totals against the account summary on page 1.
    """
    first_page = document[0].get_text()
    period = _extract_boq_statement_period(first_page)
    if period is None:
        raise ValueError(f"Could not read the BOQ statement dates from {path.name}")
    period_start, period_end = period
    money = re.compile(r"\$\s*(-?[\d,]+\.\d{2})")
    totals = re.search(r"Closing balance\s+((?:\$\s*-?[\d,]+\.\d{2}\s+){4})", first_page)
    if not totals:
        raise ValueError(f"Could not read the BOQ account summary from {path.name}")
    opening, printed_credits, printed_debits, closing = (
        float(value.replace(",", "")) for value in money.findall(totals.group(1))
    )
    account_name = re.search(r"\n([^\n]+)\nAccount name", first_page)
    name = account_name.group(1).strip() if account_name else ""
    account_number = re.search(r"Account number\s+\d{3}-?\d{3}\s+(\d{6,})", first_page, re.I)
    if not account_number:
        account_number = re.search(r"Account number\s*:?\s*(\d{6,})", first_page, re.I)
    summary: Dict[str, object] = {
        "statement_start": period_start.isoformat(),
        "statement_end": period_end.isoformat(),
        "opening_balance": opening,
        "closing_balance": closing,
        "printed_debits": abs(printed_debits),
        "printed_credits": printed_credits,
        "computed_debits": 0.0,
        "computed_credits": 0.0,
        "debit_difference": None,
        "credit_difference": None,
        "balance_difference": None,
        "reconciliation_method": BOQ_RECONCILIATION_METHOD,
        "reconciled": False,
        "bank": "BOQ",
        "account_name": name,
        "account_currency": "AUD",
        **account_details("BOQ", account_number.group(1) if account_number else "", name),
    }
    transactions: List[Dict[str, object]] = []
    descriptions: List[List[str]] = []
    row_balances: List[Optional[float]] = []
    last_row: Optional[Tuple[int, float]] = None  # (page, y) of the last description line

    for page_index, page in enumerate(document):
        for y, items in _group_word_rows(page.get_text("words")):
            date_cell = _row_text(items, 40, 95)
            date_match = re.fullmatch(r"(\d{1,2})-([A-Za-z]{3})", date_cell)
            balance = _ing_column_money(items, 470, 580)
            debit_cell = _ing_column_money(items, 280, 360)
            credit_cell = _ing_column_money(items, 360, 470)
            if date_match and any(value is not None for value in (balance, debit_cell, credit_cell)):
                transaction_date = _date_within_statement(
                    int(date_match.group(1)), date_match.group(2), period_start, period_end
                )
                # BOQ's Everyday Account prints credits left-aligned around
                # x=368; Future Saver credits may sit further to the right.
                debit = abs(debit_cell or 0.0)
                credit = abs(credit_cell or 0.0)
                transactions.append(
                    {
                        "source_file": path.name,
                        "source_page": page_index + 1,
                        "statement_page": page_index + 1,
                        "statement_start": period_start.isoformat(),
                        "statement_end": period_end.isoformat(),
                        "date": transaction_date.isoformat(),
                        "debit": round(debit, 2),
                        "credit": round(credit, 2),
                    }
                )
                descriptions.append([_row_text(items, 170, 280)])
                row_balances.append(balance)
                last_row = (page_index, y)
                continue
            # Continuation lines sit directly under the transaction (about 11pt
            # apart); anything further down is page furniture or notes.
            if (
                last_row
                and last_row[0] == page_index
                and 0 < y - last_row[1] <= 16
                and items
                and all(170 <= x < 280 for x, _ in items)
            ):
                descriptions[-1].append(_row_text(items, 170, 280))
                last_row = (page_index, y)

    running = opening
    mismatched_rows = 0
    blank_zero_balances = 0
    for record, lines, printed_balance in zip(transactions, descriptions, row_balances):
        running = round(running + record["credit"] - record["debit"], 2)
        # Some BOQ Everyday Account statements leave the running balance
        # blank when a transaction brings the account to exactly zero.
        if printed_balance is None and running == 0:
            blank_zero_balances += 1
        elif printed_balance is None or abs(running - printed_balance) > 0.01:
            mismatched_rows += 1
        raw_description = re.sub(r"\s+", " ", " ".join(lines)).strip()
        debit, credit = record["debit"], record["credit"]
        upper = raw_description.upper()
        # BOQ shows every incoming payment as "From: ...", so an employer is
        # named in the local rule_patterns["income_salary"] (never in this file).
        is_salary = credit > 0 and any(
            re.search(pattern, raw_description, re.I) for pattern in _rule_patterns(known_map, "income_salary", [])
        )
        merchant = _boq_merchant(raw_description)
        if not is_salary and upper.startswith(("FROM:", "TO:")):
            kind = "unknown"
            category = _pending_boq_transfer(merchant)
        else:
            kind = "income" if credit > 0 else "expense"
            category = infer_category(merchant, max(debit, credit), raw_description, known_map, kind)
        if is_salary:
            category.update(category="Income", subcategory="Salary", category_source="local_rule", rule_id="income_salary", confidence=1.0, review_status="auto")
        elif "INTEREST" in upper and kind == "income":
            category.update(category="Income", subcategory="Interest", category_source="system", rule_id="boq_interest", confidence=1.0, review_status="auto")
        record.update(
            raw_description=raw_description,
            merchant=category["merchant"],
            signed_amount=round(credit - debit, 2),
            amount=round(max(debit, credit), 2),
            kind=kind,
            category=category["category"],
            subcategory=category["subcategory"],
            category_source=category["category_source"],
            rule_id=category["rule_id"],
            confidence=category["confidence"],
            review_status=category["review_status"],
        )

    for record in transactions:
        record["account_id"] = summary["account_id"]
    assign_transaction_ids(transactions)

    summary["computed_debits"] = round(sum(float(row["debit"]) for row in transactions), 2)
    summary["computed_credits"] = round(sum(float(row["credit"]) for row in transactions), 2)
    summary["debit_difference"] = round(summary["computed_debits"] - summary["printed_debits"], 2)
    summary["credit_difference"] = round(summary["computed_credits"] - summary["printed_credits"], 2)
    summary["balance_difference"] = round(running - closing, 2)
    summary["mismatched_rows"] = mismatched_rows
    summary["blank_zero_balances"] = blank_zero_balances
    summary["reconciled"] = (
        mismatched_rows == 0
        and all(abs(summary[field]) <= 0.01 for field in ("debit_difference", "credit_difference", "balance_difference"))
    )
    summary["transaction_count"] = len(transactions)

    for record in transactions:
        flags: List[str] = []
        if not summary["reconciled"]:
            flags.append("statement_unreconciled")
        if record["review_status"] == "review":
            flags.append("needs_category_review")
        record["quality_flag"] = ";".join(flags)

    return transactions, [summary]


def _detect_open_document_bank(document: fitz.Document) -> Optional[str]:
    """Identify a supported bank from the statement contents."""
    first_page_text = document[0].get_text() if len(document) else ""
    if re.search(r"\bHSBC Bank Australia\b", first_page_text, re.I):
        return "hsbc"
    if "ING is a business name" in first_page_text and re.search(
        r"\bDeposit\(\$\).*\bWithdrawal\(\$\).*\bBalance\(\$\)",
        first_page_text,
        re.I | re.S,
    ):
        return "ing"
    retail_bank = detect_retail_bank(first_page_text)
    if retail_bank:
        return retail_bank.lower()
    if "Bank of Queensland" in first_page_text and "Account summary" in first_page_text:
        return "boq"
    for page in document:
        page_text = page.get_text()
        if _extract_statement_period(page_text) is not None and re.search(r"debits/withdrawals", page_text, re.I):
            return "hsbc"
        # Still claim HSBC-looking PDFs whose dates cannot be read, so a layout
        # change fails loudly instead of being skipped as an unrelated file.
        lower = page_text.lower()
        if "hsbc" in lower and "debits/withdrawals" in lower:
            return "hsbc"
    return None


def detect_statement_bank(path: Path) -> Optional[str]:
    """Identify a statement PDF's bank without parsing its transactions."""
    document = _open_statement_pdf(path)
    try:
        return _detect_open_document_bank(document)
    finally:
        document.close()


def _parse_retail_open_statement_document(
    path: Path, known_map: Dict[str, object], document: fitz.Document, bank: str,
) -> Tuple[List[Dict[str, object]], List[Dict[str, object]]]:
    try:
        account_number, period, transactions, summary = read_retail_statement(document, bank)
    except ValueError as exc:
        raise ValueError(f"{path.name} ({bank}): {exc}") from exc
    account = account_details(bank, account_number)
    summary.update(account, account_currency="AUD", statement_start=period[0].isoformat(), statement_end=period[1].isoformat())
    for row in transactions:
        raw = row["raw_description"]
        debit, credit = row["debit"], row["credit"]
        # Keep card purchases, bank transfers and direct credits distinct.
        # Some transfer descriptions are explicitly recognised as salary or
        # rent through the user's existing local merchant rules.
        salary = credit > 0 and any(re.search(pattern, raw, re.I)
                                    for pattern in _rule_patterns(known_map, "income_salary", [r"\bsalary\b", r"\bwages\b", r"\bpayroll\b"]))
        transfer = bool(re.match(
            r"(?:transfer\b|payment from\b|(?:ANZ\s+)?(?:internet|mobile|m-)\s*banking\s+(?:funds\s+tfer|transfer|payment)\b)",
            raw, re.I,
        ))
        housing = any(re.search(pattern, raw, re.I) for pattern in _rule_patterns(
            known_map, "housing_rent", next(patterns for rule_id, _, _, patterns in CATEGORY_RULES if rule_id == "housing_rent")
        ))
        if salary:
            kind = "income"
        elif credit > 0 and ("refund" in raw.lower() or re.match(r"(?:VISA\s+DEBIT|EFTPOS)", raw, re.I)):
            kind = "refund"
        elif credit > 0 and "cashback" in raw.lower():
            kind = "cashback"
        elif transfer and not (debit > 0 and housing):
            kind = "incoming_transfer" if credit > 0 else "outgoing_transfer"
        else:
            kind = "income" if credit > 0 else "expense"
        merchant = re.sub(r"\s+EFFECTIVE DATE\s+.*$", "", raw, flags=re.I)
        merchant = re.sub(r"^(?:VISA DEBIT PURCHASE CARD\s+\d+|EFTPOS)\s+", "", merchant, flags=re.I)
        category = infer_category(_clean_merchant(merchant), max(debit, credit), raw, known_map, kind)
        if salary:
            category.update(category="Income", subcategory="Salary", category_source="local_rule", rule_id="income_salary", confidence=1.0, review_status="auto")
        elif credit > 0 and re.search(r"\b(?:credit interest|interest paid|bonus interest)\b", raw, re.I):
            category.update(category="Income", subcategory="Interest", category_source="system", rule_id="credit_interest", confidence=1.0, review_status="auto")
        flags = []
        if not summary["reconciled"]:
            flags.append("statement_unreconciled")
        if category["review_status"] == "review":
            flags.append("needs_category_review")
        row.update(
            category, source_file=path.name, account_id=account["account_id"],
            statement_start=summary["statement_start"], statement_end=summary["statement_end"],
            signed_amount=round(credit - debit, 2), amount=max(debit, credit),
            kind=kind, quality_flag=";".join(flags),
        )
    assign_transaction_ids(transactions)
    return transactions, [summary]


def _add_to_summary(summary: Dict[str, object], key: str, value: Optional[float]) -> None:
    """Add one account's printed figure to the statement period's running total."""
    if value is None:
        return
    current = summary.get(key)
    summary[key] = round(float(value) + (float(current) if current is not None else 0.0), 2)


def _parse_open_statement_document(
    path: Path,
    known_map: Dict[str, object],
    document: fitz.Document,
) -> Tuple[List[Dict[str, object]], List[Dict[str, object]]]:
    if not isinstance(known_map, CategoryMatcher):
        known_map = CategoryMatcher(known_map)
    bank = _detect_open_document_bank(document)
    if bank and bank.upper() in BANK_PROFILES:
        return _parse_retail_open_statement_document(path, known_map, document, bank.upper())
    if bank == "ing":
        return _parse_ing_open_statement_document(path, known_map, document)
    if bank == "boq":
        return _parse_boq_open_statement_document(path, known_map, document)

    transactions: List[Dict[str, object]] = []
    summaries: Dict[Tuple[date, date, str], Dict[str, object]] = {}
    current_dates: Dict[Tuple[date, date, str], date] = {}
    current_accounts: Dict[Tuple[date, date], Dict[str, str]] = {}

    for page_index, page in enumerate(document):
        page_text = page.get_text()
        period = _extract_statement_period(page_text)
        if period is None:
            continue
        period_start, period_end = period
        period = (period_start, period_end)

        def account_summary(details: Dict[str, str]) -> Tuple[Tuple[date, date, str], Dict[str, object]]:
            key = (*period, details["account_id"])
            return key, summaries.setdefault(key, {
                "statement_start": period_start.isoformat(),
                "statement_end": period_end.isoformat(),
                "opening_balance": None,
                "closing_balance": None,
                "printed_debits": None,
                "printed_credits": None,
                "computed_debits": 0.0,
                "computed_credits": 0.0,
                "debit_difference": None,
                "credit_difference": None,
                "balance_difference": None,
                "reconciled": False,
                "bank": "HSBC",
                **details,
            })

        page_match = re.search(r"Page\s+(\d+)\s+of\s+(\d+)", page_text, re.I)
        statement_page = int(page_match.group(1)) if page_match else None
        rows = _group_word_rows(page.get_text("words"))
        header_index = next(
            (
                index
                for index, (_, items) in enumerate(rows)
                if "date" in _row_text(items).lower()
                and "transaction" in _row_text(items).lower()
                and "debits/withdrawals" in _row_text(items).lower()
            ),
            None,
        )
        if header_index is None:
            continue

        def hsbc_account(items: List[Tuple[float, str]]) -> Optional[Dict[str, str]]:
            match = re.search(r"\bAccount\s+(\d{6,})\s+Currency\s+([A-Z]{3})\b", _row_text(items), re.I)
            if match:
                currency = match.group(2).upper()
                return dict(account_details("HSBC", match.group(1), currency=currency), account_currency=currency)
            return None

        details = current_accounts.get(period, account_details("HSBC"))
        for _, items in rows[:header_index]:
            details = hsbc_account(items) or details
        current_accounts[period] = details
        period_key, summary = account_summary(details)

        pending: Optional[Dict[str, object]] = None

        def finalize_pending() -> None:
            nonlocal pending
            if pending is None:
                return
            raw_description = re.sub(r"\s+", " ", " ".join(pending.pop("description_parts"))).strip()
            if not raw_description:
                pending = None
                return
            debit = float(pending["debit"])
            credit = float(pending["credit"])
            merchant = _clean_merchant(raw_description)
            kind = _infer_kind(raw_description, debit, credit, known_map)
            category = infer_category(merchant, max(debit, credit), raw_description, known_map, kind)
            pending.update(
                {
                    "raw_description": raw_description,
                    "merchant": category["merchant"],
                    "signed_amount": round(credit - debit, 2),
                    "amount": round(max(debit, credit), 2),
                    "kind": kind,
                    "category": category["category"],
                    "subcategory": category["subcategory"],
                    "category_source": category["category_source"],
                    "rule_id": category["rule_id"],
                    "confidence": category["confidence"],
                    "review_status": category["review_status"],
                }
            )
            transactions.append(pending)
            pending = None

        for _, items in rows[header_index + 1 :]:
            full_text = _row_text(items)
            lower = full_text.lower()
            next_account = hsbc_account(items)
            if next_account:
                finalize_pending()
                current_accounts[period] = next_account
                period_key, summary = account_summary(next_account)
                continue
            if "statement period" in lower or lower.startswith("important information"):
                finalize_pending()
                break

            date_cell = _row_text(items, 0, 90)
            date_match = re.fullmatch(r"(\d{1,2})\s+([A-Za-z]{3})", date_cell)
            if date_match:
                current_dates[period_key] = _date_within_statement(
                    int(date_match.group(1)), date_match.group(2), period_start, period_end
                )

            description = _row_text(items, 90, 306)
            debit = _column_money(items, 306, 412)
            credit = _column_money(items, 412, 515)
            balance = _column_money(items, 515, 555)

            # A statement can hold several accounts, each with its own opening
            # balance, closing balance and printed totals, so they add up per period.
            if "balance brought forward" in lower:
                _add_to_summary(summary, "opening_balance", balance)
                continue
            if "closing balance" in lower:
                finalize_pending()
                _add_to_summary(summary, "closing_balance", balance)
                continue
            if lower.startswith("transaction total") or "transaction total" in lower:
                finalize_pending()
                _add_to_summary(summary, "printed_debits", debit)
                _add_to_summary(summary, "printed_credits", credit)
                continue
            if lower.startswith("transaction number") or "end of statement" in lower:
                finalize_pending()
                continue

            if debit is not None or credit is not None:
                if not _is_hsbc_transaction_row(date_cell, date_match):
                    continue
                finalize_pending()
                transaction_date = current_dates.get(period_key)
                if transaction_date is None:
                    raise ValueError(
                        f"Transaction without a date on PDF page {page_index + 1}: {description}"
                    )
                pending = {
                    "source_file": path.name,
                    "source_page": page_index + 1,
                    "statement_page": statement_page,
                    "statement_start": period_start.isoformat(),
                    "statement_end": period_end.isoformat(),
                    "account_id": summary["account_id"],
                    "date": transaction_date.isoformat(),
                    "description_parts": [description] if description else [],
                    "debit": round(float(debit or 0.0), 2),
                    "credit": round(float(credit or 0.0), 2),
                }
            elif pending is not None and description:
                pending["description_parts"].append(description)

        finalize_pending()

    assign_transaction_ids(transactions)

    for summary in summaries.values():
        statement_rows = [
            row
            for row in transactions
            if row["statement_start"] == summary["statement_start"]
            and row["statement_end"] == summary["statement_end"]
            and row["account_id"] == summary["account_id"]
        ]
        computed_debits = round(sum(float(row["debit"]) for row in statement_rows), 2)
        computed_credits = round(sum(float(row["credit"]) for row in statement_rows), 2)
        summary["computed_debits"] = computed_debits
        summary["computed_credits"] = computed_credits

        if summary["printed_debits"] is not None:
            summary["debit_difference"] = round(computed_debits - float(summary["printed_debits"]), 2)
        if summary["printed_credits"] is not None:
            summary["credit_difference"] = round(computed_credits - float(summary["printed_credits"]), 2)
        if summary["opening_balance"] is not None and summary["closing_balance"] is not None:
            calculated_closing = round(
                float(summary["opening_balance"]) + computed_credits - computed_debits,
                2,
            )
            summary["balance_difference"] = round(calculated_closing - float(summary["closing_balance"]), 2)

        checks = [
            summary["debit_difference"],
            summary["credit_difference"],
            summary["balance_difference"],
        ]
        summary["reconciled"] = all(value is not None and abs(float(value)) <= 0.01 for value in checks)
        summary["transaction_count"] = len(statement_rows)

    reconciliation_by_period = {
        (summary["statement_start"], summary["statement_end"], summary["account_id"]): bool(summary["reconciled"])
        for summary in summaries.values()
    }
    for record in transactions:
        flags: List[str] = []
        period_key = (str(record["statement_start"]), str(record["statement_end"]), record["account_id"])
        if not reconciliation_by_period.get(period_key, False):
            flags.append("statement_unreconciled")
        if record["review_status"] == "review":
            flags.append("needs_category_review")
        transaction_date = datetime.strptime(str(record["date"]), "%Y-%m-%d").date()
        statement_end = datetime.strptime(str(record["statement_end"]), "%Y-%m-%d").date()
        if transaction_date > statement_end:
            flags.append("date_outside_statement")
        record["quality_flag"] = ";".join(flags)

    return transactions, sorted(summaries.values(), key=lambda item: item["statement_start"])


def parse_statement_pdf(path: Path, known_map: Dict[str, object]) -> List[Dict[str, object]]:
    records, _ = parse_statement_pdf_with_summary(path, known_map)
    return records


def load_history(path: Path) -> pd.DataFrame:
    if not path.exists():
        return pd.DataFrame(columns=EXPECTED_COLUMNS)
    df = pd.read_csv(path, dtype={"transaction_id": str, "account_id": str}, keep_default_na=False)
    if df.empty:
        return pd.DataFrame(columns=EXPECTED_COLUMNS)
    return df.reindex(columns=EXPECTED_COLUMNS)


def recategorise_unmatched(history: pd.DataFrame, known_map: Dict[str, object]) -> int:
    """Retry only unresolved purchase categories, preserving transaction identity."""
    matcher = CategoryMatcher(known_map)
    unresolved = history.index[
        history["category"].eq("Uncategorised")
        & history["category_source"].eq("unmatched")
        & history["review_status"].eq("review")
        & history["kind"].isin(["expense", "refund"])
    ]
    updated = 0
    for index in unresolved:
        row = history.loc[index]
        result = infer_category(str(row["merchant"]), float(row["amount"]),
                                str(row["raw_description"]), matcher, str(row["kind"]))
        if result["category"] == "Uncategorised":
            continue
        for field, value in result.items():
            history.at[index, field] = value
        if result["review_status"] != "review":
            flags = [] if pd.isna(row["quality_flag"]) else str(row["quality_flag"]).split(";")
            history.at[index, "quality_flag"] = ";".join(
                flag for flag in flags if flag and flag != "needs_category_review"
            )
        updated += 1
    return updated


def append_history(path: Path, df: pd.DataFrame) -> None:
    if df.empty:
        return
    ordered = df.reindex(columns=EXPECTED_COLUMNS)
    write_header = not path.exists() or path.stat().st_size == 0
    if not write_header and list(pd.read_csv(path, nrows=0).columns) != EXPECTED_COLUMNS:
        _save_history_atomically(path, pd.concat([load_history(path), ordered], ignore_index=True))
        return
    ordered.to_csv(path, mode="a", header=write_header, index=False)


def dashboard_category_options(df: pd.DataFrame) -> List[str]:
    options = {
        str(value).strip()
        for value in df.get("category", pd.Series(dtype=str)).tolist()
        if str(value).strip() and str(value).lower() != "nan"
    }
    options.update(category for _, category, _, _ in CATEGORY_RULES)
    options.update(category for _, category, _, _ in BUILTIN_MERCHANTS)
    options.update({"Education", "Insurance", "Shopping", "Investments", "Subscriptions", "Travel", "Gifts", "Income", "Transfers", "Uncategorised"})
    return sorted(options)


def _write_text_atomically(path: Path, content: str) -> None:
    temporary_path = path.with_suffix(path.suffix + ".tmp")
    temporary_path.write_text(content, encoding="utf-8")
    temporary_path.replace(path)


def _save_history_atomically(path: Path, history: pd.DataFrame) -> None:
    ordered = history.reindex(columns=EXPECTED_COLUMNS)
    temporary_path = path.with_suffix(path.suffix + ".tmp")
    ordered.to_csv(temporary_path, index=False)
    temporary_path.replace(path)


@contextmanager
def ledger_lock(history_path: Path):
    """Serialize imports and dashboard category edits across processes."""
    lock_path = history_path.with_suffix(".lock")
    with lock_path.open("a+b") as handle:
        if os.name == "nt":
            import msvcrt
            if lock_path.stat().st_size == 0:
                handle.write(b"\0")
                handle.flush()
            handle.seek(0)
            try:
                msvcrt.locking(handle.fileno(), msvcrt.LK_NBLCK, 1)
            except OSError as exc:
                raise ValueError("Another dashboard import or category edit is running. Try again when it finishes.") from exc
        else:
            import fcntl
            try:
                fcntl.flock(handle.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError as exc:
                raise ValueError("Another dashboard import or category edit is running. Try again when it finishes.") from exc
        try:
            yield
        finally:
            if os.name == "nt":
                handle.seek(0)
                msvcrt.locking(handle.fileno(), msvcrt.LK_UNLCK, 1)
            else:
                fcntl.flock(handle.fileno(), fcntl.LOCK_UN)


def recover_import(history_path: Path, reconciliation_path: Path, import_log_path: Path) -> None:
    """Complete a staged import after an interrupted multi-file replacement."""
    pending = history_path.parent / ".pending-statement-import"
    if not pending.exists():
        return
    targets = {"ledger.csv": history_path, "reconciliation.json": reconciliation_path, "import-log.json": import_log_path}
    manifest = json.loads((pending / "manifest.json").read_text(encoding="utf-8"))
    for name, destination in manifest.items():
        target = targets[name]
        if str(target.resolve()) != destination:
            raise ValueError("An interrupted import uses different data paths. Run it again with the original paths.")
        temporary = target.with_suffix(target.suffix + ".tmp")
        shutil.copyfile(pending / name, temporary)
        temporary.replace(target)
    # Remove the marker first, so a failure during cleanup cannot trigger replay.
    completed = pending.with_name(".completed-statement-import")
    if completed.exists():
        shutil.rmtree(completed)
    pending.rename(completed)
    shutil.rmtree(completed)


def save_import_bundle(
    history_path: Path, reconciliation_path: Path, import_log_path: Path,
    history: Optional[pd.DataFrame], summaries: Optional[List[Dict[str, object]]],
    import_log: Optional[Dict[str, object]],
) -> None:
    if history is None and summaries is None and import_log is None:
        return
    with tempfile.TemporaryDirectory(prefix=".statement-import-", dir=history_path.parent) as folder:
        staging = Path(folder)
        manifest = {}
        if history is not None:
            history.reindex(columns=EXPECTED_COLUMNS).to_csv(staging / "ledger.csv", index=False)
            manifest["ledger.csv"] = str(history_path.resolve())
        if summaries is not None:
            (staging / "reconciliation.json").write_text(json.dumps(summaries, indent=2), encoding="utf-8")
            manifest["reconciliation.json"] = str(reconciliation_path.resolve())
        if import_log is not None:
            (staging / "import-log.json").write_text(json.dumps(import_log, indent=2), encoding="utf-8")
            manifest["import-log.json"] = str(import_log_path.resolve())
        (staging / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
        staging.rename(history_path.parent / ".pending-statement-import")
    recover_import(history_path, reconciliation_path, import_log_path)


def _previous_net_worth(output_path: Path):
    if output_path.is_file():
        previous = output_path.read_text(encoding="utf-8")
        declaration = re.search(r"^[ \t]*const netWorth = ", previous, re.M)
        if declaration:
            try:
                portfolio, _ = json.JSONDecoder().raw_decode(previous, declaration.end())
                if isinstance(portfolio, dict):
                    return portfolio
            except json.JSONDecodeError:
                pass
    return None


def _review_metadata(row):
    merchant = _merchant_identity(str(row.get("merchant") or ""))
    abn = _explicit_abn(str(row.get("raw_description") or ""))
    # The parser's tentative category remains in the ledger. Surface weaker
    # automatic matches for confirmation without revising the source labels.
    status = row.get("review_status")
    if status == "auto" and row.get("kind") == "expense" and float(row.get("confidence") or 0) < 0.95:
        status = "review"
    return {
        "review_status": status,
        "merchant_key": merchant,
        "abn": abn,
        "remember_eligible": bool(merchant and row.get("account_id")),
        "review_eligible": (row.get("kind") == "expense" and float(row.get("signed_amount") or 0) < 0
                            and status == "review"),
    }


def _group_key(row, grouping):
    if grouping == "abn" and row["abn"]:
        return ("abn", row["abn"])
    if not row["merchant_key"]:
        return ("row", row["transaction_id"])
    return ("merchant", row["merchant_key"], row["abn"])


def _rule_key(row, grouping):
    identity = _group_key(row, grouping)
    if not row["account_id"] or identity[0] == "row":
        raise ValueError("Future categories require an account and merchant or ABN")
    return json.dumps([row["account_id"], *identity], separators=(",", ":"))


def _apply_future_rules(records, config):
    rules = config.get("expense_rules", {})
    if not rules:
        return
    for record in records:
        if record["kind"] != "expense" or not record.get("account_id") or float(record["signed_amount"]) >= 0:
            continue
        row = {**record, **_review_metadata(record)}
        for grouping in ("merchant", "abn"):
            if _group_key(row, grouping)[0] == "row":
                continue
            category = rules.get(_rule_key(row, grouping))
            if category and category not in ("Income", "Transfers", "Uncategorised"):
                record.update(category=category, subcategory="Remembered expense", category_source="merchant_rule",
                              rule_id="expense_rule", confidence=1.0, review_status="reviewed")
                record["quality_flag"] = _review_flags(record.get("quality_flag", ""), False)
                break


def _review_flags(flags, pending):
    kept = [flag for flag in flags.split(";") if flag and flag != "needs_category_review"]
    return ";".join(kept + (["needs_category_review"] if pending else []))


def _snapshot(paths):
    return {path: path.read_bytes() if path.exists() else None for path in paths}


def _revision(snapshot):
    return [hashlib.sha256(blob).digest() if blob is not None else None for blob in snapshot.values()]


def _replace_file(path, blob):
    if blob is None:
        path.unlink(missing_ok=True)
        return
    with tempfile.NamedTemporaryFile(dir=path.parent, suffix=".tmp", delete=False) as handle:
        stage = Path(handle.name)
        try:
            handle.write(blob)
            handle.close()
            stage.replace(path)
        finally:
            stage.unlink(missing_ok=True)


def recover_category_edit(paths):
    """Under ledger_lock, roll back a crash between the ledger, rules and HTML replacements."""
    pending = paths[0].parent / ".statement-import-category"
    if not pending.exists():
        return
    manifest = json.loads((pending / "manifest.json").read_text(encoding="utf-8"))
    if manifest != [str(path.resolve()) for path in paths]:
        raise ValueError("An interrupted edit must be recovered using the original dashboard paths.")
    for index, path in enumerate(paths):
        backup = pending / str(index)
        _replace_file(path, backup.read_bytes() if backup.exists() else None)
    _finish_category_edit(pending)


def _finish_category_edit(pending):
    completed = pending.with_name(".statement-import-category-" + os.urandom(8).hex())
    pending.rename(completed)
    shutil.rmtree(completed, ignore_errors=True)


def _commit_category_edit(before, after):
    paths = list(before)
    pending = paths[0].parent / ".statement-import-category"
    with tempfile.TemporaryDirectory(dir=pending.parent, prefix=".statement-import-") as folder:
        stage = Path(folder)
        for index, blob in enumerate(before.values()):
            if blob is not None:
                (stage / str(index)).write_bytes(blob)
        (stage / "manifest.json").write_text(json.dumps([str(path.resolve()) for path in paths]), encoding="utf-8")
        stage.rename(pending)
    try:
        for path, blob in after.items():
            if blob != before[path]:
                _replace_file(path, blob)
        _finish_category_edit(pending)
    except Exception:
        recover_category_edit(paths)
        raise


def _edit_indices(rows, lookup, transaction_id, category, selected_expenses, group_ids, grouping,
                  apply_to_future, apply_to_merchant, pending_groups=None):
    if transaction_id not in lookup:
        raise ValueError("Transaction no longer exists")
    first = rows[lookup[transaction_id]]
    if selected_expenses is not None or group_ids is not None:
        def validate_ids(ids):
            if (not isinstance(ids, list) or not ids or any(not isinstance(i, str) for i in ids)
                    or len(set(ids)) != len(ids) or transaction_id not in ids
                    or any(i not in lookup or not rows[lookup[i]]["review_eligible"] for i in ids)):
                raise ValueError("Pending expenses changed. Reload the dashboard.")
            return set(ids)

        selected = validate_ids(selected_expenses)
        if apply_to_merchant or category in ("Uncategorised", "Income", "Transfers"):
            raise ValueError("Choose an eligible expense category")
        if group_ids is not None:
            key = _group_key(first, grouping)
            current = (pending_groups.get(key, set()) if pending_groups is not None else
                       {row["transaction_id"] for row in rows if row["review_eligible"]
                        and _group_key(row, grouping) == key})
            if validate_ids(group_ids) != current or (selected != current and (len(selected) != 1 or apply_to_future)):
                raise ValueError("Group changed or split cannot be remembered. Reload the dashboard.")
        elif apply_to_future:
            raise ValueError("Future rules require a complete group")
        affected = [lookup[i] for i in selected_expenses]
    elif apply_to_merchant:
        if not first["merchant_key"]:
            raise ValueError("Cannot group an unknown merchant")
        affected = [i for i, row in enumerate(rows) if _group_key(row, "merchant") == _group_key(first, "merchant")
                    and (row["kind"] == first["kind"] or {first["kind"], row["kind"]} <= {"expense", "refund"})
                    and (first["kind"] != "unknown" or (row["signed_amount"] > 0) == (first["signed_amount"] > 0))
                    and (row["review_status"] != "reviewed" or row == first)]
    else:
        affected = [lookup[transaction_id]]

    return affected


def _label_rows(history, affected, category):
    pending = category == "Uncategorised"
    history.loc[affected, "category"] = category
    history.loc[affected, "subcategory"] = "Needs review" if pending else "Manual selection"
    history.loc[affected, "category_source"] = "dashboard_manual"
    history.loc[affected, "rule_id"] = "manual_review" if pending else "dashboard_manual"
    history.loc[affected, "confidence"] = "0" if pending else "1"
    history.loc[affected, "review_status"] = "review" if pending else "reviewed"
    history.loc[affected, "quality_flag"] = history.loc[affected, "quality_flag"].map(
        lambda flags: _review_flags(flags, pending))


def update_transaction_category(
    history_path: Path, categories_path: Path, reconciliation_path: Path, output_path: Path,
    transaction_id: str, category: str, apply_to_future: bool = False, apply_to_merchant: bool = False,
    *, selected_expenses=None, group_ids=None, grouping="merchant", groups=None, undo=None, undo_token=None,
) -> Dict[str, object]:
    """Save one edit or undo the server's last write if its exact revision is still current."""
    paths = [history_path, categories_path, output_path]
    with ledger_lock(history_path):
        recover_category_edit(paths)
        if (history_path.parent / ".pending-statement-import").exists():
            raise ValueError("An import was interrupted. Run Update before editing categories.")
        before = _snapshot(paths)
        if undo_token is not None:
            if not undo_token or not undo or undo["token"] != undo_token or undo["revision"] != _revision(before):
                raise ValueError("That change can no longer be undone. Reload the dashboard.")
            _commit_category_edit(before, undo["before"])
            rows = undo["rows"]
            undo.clear()
            return {"rows": rows}

        # Keep original amounts and identifiers verbatim, including leading zeroes.
        history = pd.read_csv(history_path, dtype=str, keep_default_na=False)
        for column in EXPECTED_COLUMNS:
            if column not in history:
                history[column] = ""
        if history.empty or history.transaction_id.duplicated().any() or history.transaction_id.eq("").any():
            raise ValueError("Transaction IDs must be present and unique")
        if (groups is None and category not in dashboard_category_options(history)) or grouping not in ("merchant", "abn"):
            raise ValueError("Unknown category or grouping")
        statements = load_reconciliation(reconciliation_path)
        rows = _dashboard_records(history, statements)
        lookup = {row["transaction_id"]: index for index, row in enumerate(rows)}
        if groups is not None:
            if (not isinstance(groups, list) or not groups or len(groups) > len(rows)
                    or apply_to_merchant or apply_to_future):
                raise ValueError("Expected complete, distinct pending groups")
            allowed = dashboard_category_options(history)
            pending_groups = {}
            for row in rows:
                if row["review_eligible"]:
                    pending_groups.setdefault(_group_key(row, "merchant"), set()).add(row["transaction_id"])
            affected = []
            seen = set()
            by_category = {}
            for group in groups:
                if (not isinstance(group, dict) or group.get("category") not in allowed
                        or group.get("grouping") != "merchant" or not group.get("group_ids")
                        or group.get("selected_expenses") != group["group_ids"] or group.get("apply_to_future")):
                    raise ValueError("Invalid batch selection")
                indices = _edit_indices(rows, lookup, group.get("transaction_id"), group["category"],
                                        group["selected_expenses"], group["group_ids"], "merchant", False, False, pending_groups)
                if not seen.isdisjoint(indices):
                    raise ValueError("Duplicate group in batch")
                seen.update(indices)
                affected.extend(indices)
                by_category.setdefault(group["category"], []).extend(indices)
            for label, indices in by_category.items():
                _label_rows(history, indices, label)
        else:
            affected = _edit_indices(rows, lookup, transaction_id, category, selected_expenses,
                                     group_ids, grouping, apply_to_future, apply_to_merchant)
            _label_rows(history, affected, category)
        first = rows[lookup[transaction_id]] if groups is None else rows[affected[0]]
        after = dict(before)
        if apply_to_future:
            if first["kind"] != "expense" or category in ("Income", "Transfers", "Uncategorised"):
                raise ValueError("Only expense categories can be remembered")
            config = load_known_categories(categories_path)
            if group_ids is None and not first["account_id"] and first["merchant_key"] and not first["abn"]:
                # Compatibility with classic, account-less ledgers.
                config["manual_overrides"][normalize_merchant(first["merchant"])] = {
                    "canonical_merchant": first["merchant"], "category": category, "subcategory": "Manual selection"}
            else:
                for index in affected if group_ids is not None else [lookup[transaction_id]]:
                    config.setdefault("expense_rules", {})[_rule_key(rows[index], grouping)] = category
            after[categories_path] = (json.dumps(config, ensure_ascii=False, indent=2) + "\n").encode()
        refreshed = _refresh_boq_history(history, statements)
        # A manual edit can also invalidate the automatic label on its opposite leg.
        changed = [i for i, row in enumerate(refreshed) if row["kind"] != rows[i]["kind"]]
        after[history_path] = history.to_csv(index=False).encode()
        with tempfile.NamedTemporaryFile(dir=output_path.parent, suffix=".tmp", delete=False) as handle:
            stage = Path(handle.name)
        try:
            build_dashboard(_ordered_history(history), stage, statements, _editor_net_worth(output_path))
            after[output_path] = stage.read_bytes()
        finally:
            stage.unlink(missing_ok=True)
        result = dict(transaction_id=transaction_id, category=category, merchant=first["merchant"],
                      updated_count=len(affected), updated_transaction_ids=[rows[i]["transaction_id"] for i in affected],
                      apply_to_merchant=apply_to_merchant, apply_to_future=apply_to_future)
        if changed:
            result["transfer_updates"] = [
                {key: refreshed[i][key] for key in ("transaction_id", *BOQ_LABEL_FIELDS)} for i in changed]
        _commit_category_edit(before, after)
        if undo is not None:
            token = os.urandom(24).hex()
            undo.update(token=token, revision=_revision(after), before=before, rows=[rows[i] for i in dict.fromkeys(affected + changed)])
            result["undo_token"] = token
        return result


def load_reconciliation(path: Path) -> List[Dict[str, object]]:
    if not path.exists():
        return []
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        raise ValueError(f"Invalid reconciliation file: {path}") from exc
    if not isinstance(data, list):
        raise ValueError(f"Reconciliation file must contain a JSON array: {path}")
    return [item for item in data if isinstance(item, dict)]


def save_reconciliation(path: Path, summaries: List[Dict[str, object]]) -> None:
    temporary_path = path.with_suffix(path.suffix + ".tmp")
    temporary_path.write_text(json.dumps(summaries, indent=2), encoding="utf-8")
    temporary_path.replace(path)


def file_sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def load_import_log(path: Path) -> Dict[str, object]:
    if not path.exists():
        return {"version": 1, "files": {}}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        raise ValueError(f"Invalid statement import log: {path}") from exc
    if not isinstance(data, dict) or not isinstance(data.get("files"), dict):
        raise ValueError(f"Invalid statement import log structure: {path}")
    data["version"] = 1
    return data


def save_import_log(path: Path, import_log: Dict[str, object]) -> None:
    temporary_path = path.with_suffix(path.suffix + ".tmp")
    temporary_path.write_text(json.dumps(import_log, indent=2), encoding="utf-8")
    temporary_path.replace(path)


def discover_statement_files(root: Path) -> List[Path]:
    """Read only the intake folders, regardless of filename or extension case."""
    top_level = list(root.iterdir()) if root.is_dir() else []
    inbox = root / "inbox"
    incoming = list(inbox.rglob("*")) if inbox.is_dir() else []
    return sorted(
        (path for path in top_level + incoming
         if path.is_file() and path.suffix.lower() == ".pdf"),
        key=lambda path: (path.name.lower(), str(path)),
    )


def copy_statement_files(root: Path, paths: List[str]) -> None:
    """Copy selected downloads into the inbox without overwriting any PDF."""
    inbox = root / "inbox"
    inbox.mkdir(parents=True, exist_ok=True)
    for value in paths:
        source = Path(value).expanduser().resolve()
        if not source.is_file() or source.suffix.lower() != ".pdf":
            raise ValueError(f"Select a PDF statement: {source.name}")
        if source.parent == root or source.is_relative_to(inbox):
            continue
        target = available_statement_path(inbox, source, file_sha256(source))
        shutil.copy2(source, target)


def available_statement_path(folder: Path, source: Path, digest: str) -> Path:
    target = folder / source.name
    if not target.exists():
        return target
    target = folder / f"{source.stem} [{digest[:12]}]{source.suffix.lower()}"
    index = 2
    while target.exists():
        target = folder / f"{source.stem} [{digest[:12]}-{index}]{source.suffix.lower()}"
        index += 1
    return target


def archive_statement(root: Path, source: Path, digest: str) -> Optional[Path]:
    """Archive only files whose fingerprints are in the saved import log."""
    if not (source.parent == root or source.is_relative_to(root / "inbox")) or not source.exists():
        return None
    if file_sha256(source) != digest:
        print(f"Left {source.name} in the inbox because it changed during the import.")
        return None
    archive = root / "archive"
    archive.mkdir(exist_ok=True)
    destination = available_statement_path(archive, source, digest)
    source.rename(destination)
    return destination


def statement_key(summary: Dict[str, object]) -> Tuple[str, str, str]:
    return (
        str(summary.get("account_id") or statement_account(summary)),
        str(summary.get("statement_start", "")),
        str(summary.get("statement_end", "")),
    )


def row_signature(record: Dict[str, object]) -> Tuple:
    description = record.get("raw_description", "")
    normalized = "" if pd.isna(description) else " ".join(unicodedata.normalize("NFKC", str(description)).casefold().split())
    return (
        str(record.get("date", "")), normalized,
        round(float(record.get("debit") or 0), 2), round(float(record.get("credit") or 0), 2),
    )


def overlapping_statement_conflicts(
    summary: Dict[str, object], existing: Dict[str, object],
    new_rows: Counter, existing_rows: Counter,
) -> bool:
    """Allow a shared statement boundary when balances and activity agree."""
    account, start, end = statement_key(summary)
    old_account, old_start, old_end = statement_key(existing)
    if account != old_account or end < old_start or start > old_end:
        return False
    if old_end == start and old_start < start and end > old_end:
        prior, following, boundary = existing, summary, start
    elif end == old_start and start < end and old_end > end:
        prior, following, boundary = summary, existing, end
    else:
        return True
    prior_balance = prior.get("closing_balance")
    next_balance = following.get("opening_balance")
    if prior_balance is None or next_balance is None or prior_balance != next_balance:
        return True
    return any(signature[0] == boundary for signature in new_rows.keys() & existing_rows.keys())


def _amount_cents(value: float) -> int:
    return round(float(value) * 100)


def _balance_for_date(summary: Dict[str, object], rows: Counter, day: str, inclusive: bool) -> int:
    if summary.get("opening_balance") is None:
        raise ValueError("A historical opening balance is missing")
    balance = _amount_cents(summary["opening_balance"])
    for (row_date, _, debit, credit), count in rows.items():
        if row_date < day or (inclusive and row_date == day):
            balance += count * (_amount_cents(credit) - _amount_cents(debit))
    return balance


def _rows_in_range(rows: Counter, start: str, end: str) -> Counter:
    return Counter({signature: count for signature, count in rows.items() if start <= signature[0] <= end})


def _day_after(day: str) -> str:
    return (date.fromisoformat(day) + timedelta(days=1)).isoformat()


def _day_before(day: str) -> str:
    return (date.fromisoformat(day) - timedelta(days=1)).isoformat()


def plan_statement_additions(
    summary: Dict[str, object],
    parsed_rows: List[Dict[str, object]],
    existing_summaries: Dict[Tuple[str, str, str], Dict[str, object]],
    existing_rows: Dict[Tuple[str, str, str], Counter],
) -> Tuple[List[Dict[str, object]], List[Dict[str, object]]]:
    """Verify overlapping history and retain only genuinely uncovered periods.

    A shared boundary can contain transactions from either side of the bank's
    cutoff. For longer overlaps, require identical transaction multiplicities
    and independently matching opening and end-of-day balances.
    """
    account, start, end = statement_key(summary)
    incoming = Counter(map(row_signature, parsed_rows))
    exact = existing_summaries.get((account, start, end))
    if exact:
        captured = existing_rows.get((account, start, end), Counter())
        fields = ("opening_balance", "closing_balance", "computed_debits", "computed_credits", "transaction_count")
        if (exact.get("reconciled") and captured == incoming
                and all(exact.get(field) == summary.get(field) for field in fields)):
            # Historical ledgers may already contain overlapping account
            # periods. An exact verified match is still an unambiguous duplicate.
            return [], []
        raise ValueError(f"Same account and statement period contain different validated activity ({start} to {end})")
    overlaps = []
    for key, old in existing_summaries.items():
        if key[0] != account or key[1] > end or key[2] < start:
            continue
        historical = existing_rows.get(key, Counter())
        if not overlapping_statement_conflicts(summary, old, incoming, historical):
            continue
        if not old.get("reconciled") or old.get("closing_balance") is None:
            raise ValueError("Existing account coverage cannot be verified")
        if (sum(historical.values()) != old.get("transaction_count")
                or _balance_for_date(old, historical, key[2], True) != _amount_cents(old["closing_balance"])):
            raise ValueError("Existing ledger rows do not agree with their validated statement")
        overlaps.append((max(start, key[1]), min(end, key[2]), key, old, historical))
    if not overlaps:
        return [summary], parsed_rows

    overlaps.sort(key=lambda item: (item[0], item[1], item[2]))
    islands = []
    for item in overlaps:
        if islands and item[0] <= _day_after(islands[-1][1]):
            island = islands[-1]
            island[1] = max(island[1], item[1])
            island[2].append(item)
        else:
            islands.append([item[0], item[1], [item]])

    for lo, hi, entries in islands:
        captured = Counter()
        ordered = sorted(entries, key=lambda item: item[2])
        previous = None
        for _, _, key, old, historical in ordered:
            if previous:
                previous_key, previous_summary = previous
                if key[1] < previous_key[2] or (
                    key[1] <= _day_after(previous_key[2])
                    and previous_summary.get("closing_balance") != old.get("opening_balance")
                ):
                    raise ValueError("Historical statements have incompatible balance boundaries")
            previous = (key, old)
            captured.update(_rows_in_range(historical, lo, hi))
        if captured != _rows_in_range(incoming, lo, hi):
            raise ValueError(f"Transactions differ from validated history in the overlapping dates {lo} to {hi}")
        _, _, _, first, first_rows = ordered[0]
        _, _, _, last, last_rows = ordered[-1]
        if (_balance_for_date(first, first_rows, lo, False) != _balance_for_date(summary, incoming, lo, False)
                or _balance_for_date(last, last_rows, hi, True) != _balance_for_date(summary, incoming, hi, True)):
            raise ValueError(f"Account balances differ from existing history in the overlapping dates {lo} to {hi}")

    remaining = []
    cursor = start
    for lo, hi, _ in islands:
        if cursor < lo:
            remaining.append((cursor, _day_before(lo)))
        cursor = _day_after(hi)
    if cursor <= end:
        remaining.append((cursor, end))

    additions, transactions = [], []
    for lo, hi in remaining:
        segment = [dict(row, statement_start=lo, statement_end=hi)
                   for row in parsed_rows if lo <= str(row["date"]) <= hi]
        assign_transaction_ids(segment)
        debits = sum(_amount_cents(row["debit"]) for row in segment)
        credits = sum(_amount_cents(row["credit"]) for row in segment)
        opening = _balance_for_date(summary, incoming, lo, False)
        closing = _balance_for_date(summary, incoming, hi, True)
        if opening + credits - debits != closing:
            raise ValueError(f"Could not verify uncovered dates {lo} to {hi}")
        additions.append(dict(
            summary, statement_start=lo, statement_end=hi,
            source_statement_start=start, source_statement_end=end,
            opening_balance=opening / 100, closing_balance=closing / 100,
            computed_debits=debits / 100, computed_credits=credits / 100,
            printed_debits=None, printed_credits=None, debit_difference=None, credit_difference=None,
            balance_difference=0.0, transaction_count=len(segment),
            reconciliation_method="validated_source_statement_segment",
        ))
        transactions.extend(segment)
    return additions, transactions


def plan_pdf_additions(
    parsed: List[Dict[str, object]], parsed_summaries: List[Dict[str, object]],
    existing_summaries: Dict[Tuple[str, str, str], Dict[str, object]],
    existing_rows: Dict[Tuple[str, str, str], Counter],
    existing_ids: set[str],
) -> Tuple[List[Dict[str, object]], List[Dict[str, object]]]:
    """Plan one complete PDF before changing the in-memory validated ledger."""
    parsed_rows = defaultdict(list)
    for record in parsed:
        parsed_rows[statement_key(record)].append(record)
    planned_summaries = dict(existing_summaries)
    planned_rows = dict(existing_rows)
    fresh_summaries, fresh_records = [], []
    for summary in sorted(parsed_summaries, key=statement_key):
        if summary.get("account_currency", "AUD") != "AUD" and any(
            summary.get(field) for field in ("opening_balance", "closing_balance", "computed_debits", "computed_credits")
        ):
            raise ValueError(f"{statement_account(summary)} contains non-AUD balances")
        key = statement_key(summary)
        if key not in planned_summaries and any(item.get("legacy_account_unverified")
               and item.get("bank") == summary.get("bank")
               and item.get("account_name", "") == summary.get("account_name", "")
               and statement_key(item)[0] != key[0]
               and statement_key(item)[1] <= key[2] and statement_key(item)[2] >= key[1]
               for item in planned_summaries.values()):
            raise ValueError("The overlapping historical account could not be identified. Restore its original PDF to verify it.")
        additions, transactions = plan_statement_additions(summary, parsed_rows[key], planned_summaries, planned_rows)
        fresh_summaries.extend(additions)
        fresh_records.extend(transactions)
        for item in additions:
            added_key = statement_key(item)
            planned_summaries[added_key] = item
            planned_rows[added_key] = Counter(
                row_signature(row) for row in transactions if statement_key(row) == added_key
            )
    parsed_ids = {str(item["transaction_id"]) for item in fresh_records}
    if len(parsed_ids) != len(fresh_records) or parsed_ids & existing_ids:
        raise ValueError("Transaction IDs overlap existing validated history")
    return fresh_summaries, fresh_records


def import_report(root: Path, outcomes: List[Dict[str, object]], before: int, after: int) -> Path:
    """Keep a private, durable summary of the most recent non-empty bulk import."""
    counts = Counter(str(item["status"]) for item in outcomes)
    captured = sum(int(item.get("captured") or 0) for item in outcomes)
    report = {
        "completed_at": datetime.now().astimezone().isoformat(timespec="seconds"),
        "files": outcomes,
        "counts": dict(counts),
        "transactions_before": before,
        "transactions_after": after,
        "transactions_added": after - before,
        "transactions_already_captured": captured,
    }
    _write_text_atomically(root / "import_report.json", json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    escape = lambda value: html.escape(str(value if value is not None else "—"))
    labels = {"added": "Added", "mixed": "Partly added", "captured": "Already captured",
              "review": "Needs attention", "unrecognised": "Unrecognised PDF", "investment": "Investment captured"}
    cards = [
        ("PDFs checked", len(outcomes)), ("PDFs with additions", counts["added"] + counts["mixed"]),
        ("New transactions", after - before), ("Investment PDFs captured", counts["investment"]),
        ("Already captured PDFs", counts["captured"]), ("Needs attention", counts["review"] + counts["unrecognised"]),
    ]
    cards_html = "".join(f'<div class="card"><strong>{value}</strong><span>{label}</span></div>' for label, value in cards)
    rows = []
    for item in outcomes:
        status = str(item["status"])
        details = []
        for statement in item.get("statements", []):
            message = (
                f"{statement['account']} ({statement['period']}): "
                f"{statement['added']} added, {statement['captured']} already captured"
            )
            if statement.get("additional_periods"):
                message += " — added coverage " + ", ".join(statement["additional_periods"])
            details.append(f"<li>{escape(message)}</li>")
        breakdown = f'<details><summary>Statement details</summary><ul>{"".join(details)}</ul></details>' if details else ""
        rows.append(
            f'<tr><td>{escape(item["file"])}</td><td><span class="badge {status}">{labels[status]}</span></td>'
            f'<td>{escape(item.get("accounts"))}<br><small>{escape(item.get("periods"))}</small></td>'
            f'<td class="num">{escape(item.get("added", 0))}</td><td class="num">{escape(item.get("captured"))}</td>'
            f'<td>{escape(item.get("detail"))}<br><small>{escape(item.get("archive"))}</small>{breakdown}</td></tr>'
        )
    document = f"""<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Statement import report</title>
<style>
:root{{color-scheme:light dark;font-family:system-ui,sans-serif}}
body{{max-width:1100px;margin:32px auto;padding:0 18px;background:Canvas;color:CanvasText}}
h1{{font-size:1.8rem;margin-bottom:6px}} p{{line-height:1.5}}
.cards{{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:12px;margin:24px 0}}
.card{{border:1px solid #8886;border-radius:12px;padding:14px;display:flex;flex-direction:column;gap:5px}}
.card strong{{font-size:1.7rem}} .card span,small{{opacity:.75}}
.table{{overflow-x:auto}} table{{border-collapse:collapse;width:100%;font-size:.9rem}}
th,td{{text-align:left;padding:12px 10px;border-bottom:1px solid #8885;vertical-align:top}}
th{{font-size:.8rem}} .num{{text-align:right;font-variant-numeric:tabular-nums}}
.badge{{font-weight:600;white-space:nowrap}} .added,.mixed,.investment{{color:#16834a}} .captured{{color:#5793d0}} .review,.unrecognised{{color:#c98219}}
</style>
<body><h1>Statement import report</h1><small>{escape(report["completed_at"])}</small>
<p>Ledger: {before:,} → {after:,} transactions. {captured:,} matching transactions identified in the supplied PDFs.</p>
<section class="cards">{cards_html}</section>
<div class="table"><table><thead><tr><th>PDF</th><th>Outcome</th><th>Account / period</th>
<th class="num">Added</th><th class="num">Captured</th><th>Details / archive</th></tr></thead>
<tbody>{"".join(rows)}</tbody></table></div>
<p>Bank transaction counts cover the bank ledger. Verified investment statements are recorded separately. PDFs needing attention stay in the intake folder.</p>
</body></html>"""
    path = root / "import_report.html"
    _write_text_atomically(path, document)
    return path


def migrate_account_identity(
    root: Path, history: pd.DataFrame, summaries: List[Dict[str, object]],
    import_log: Dict[str, object], statement_paths: Optional[List[Path]] = None,
) -> bool:
    """Attach account metadata to legacy rows using already-validated statements."""
    intake = list(dict.fromkeys(discover_statement_files(root) + (statement_paths or [])))
    # Older versions assigned missing historical PDFs to the only known bank
    # account. If those inferred periods overlap, recheck their identity
    # against original statement evidence before the next bulk import.
    overlapping = set()
    identified = sorted((item for item in summaries if item.get("account_id")), key=statement_key)
    for index, item in enumerate(identified):
        key = statement_key(item)
        for other in identified[index + 1:]:
            other_key = statement_key(other)
            if other_key[0] != key[0] or other_key[1] >= key[2]:
                break
            if min(key[2], other_key[2]) > max(key[1], other_key[1]):
                overlapping.update((id(item), id(other)))
    audit = {id(item) for item in summaries if id(item) in overlapping
             and not item.get("account_identity_verified") and not item.get("legacy_account_unverified")}
    restored_history = bool(intake)
    legacy = [summary for summary in summaries if not summary.get("account_id")
              or (restored_history and summary.get("legacy_account_unverified")) or id(summary) in audit]
    if not legacy:
        return False
    previous_identities = {id(summary): summary.get("account_id") for summary in legacy}
    changed = any(not identity for identity in previous_identities.values())
    known = defaultdict(list)
    archives = list((root / "archive").glob("*")) if (root / "archive").is_dir() else []
    legacy_banks = {str(item.get("bank") or statement_account(item)) for item in legacy}
    print("Checking older account identities against available original statements.", flush=True)
    for path in intake + archives:
        if not path.is_file() or path.suffix.lower() != ".pdf":
            continue
        try:
            logged = file_sha256(path) in import_log["files"]
            if not logged and path not in intake:
                continue
            with _open_statement_pdf(path, root) as document:
                detected = _detect_open_document_bank(document)
                if not detected or detected.upper() not in legacy_banks:
                    continue
                records, parsed = _parse_open_statement_document(path, {}, document)
        except Exception:
            # Old PDFs are optional evidence. Keep their validated rows intact.
            continue
        groups = defaultdict(list)
        for summary in parsed:
            groups[(summary["bank"], summary["statement_start"], summary["statement_end"])].append(summary)
        for key, group in groups.items():
            if all(item["reconciled"] for item in group):
                group_rows = [row for row in records if (row["statement_start"], row["statement_end"]) == key[1:]]
                known[key].append((group, group_rows, logged))

    history["account_id"] = history["account_id"].astype(object)
    fields = ("opening_balance", "closing_balance", "computed_debits", "computed_credits", "transaction_count")
    replacements = {}
    split_periods = set()
    for summary in legacy:
        bank = str(summary.get("bank") or statement_account(summary))
        period = (summary["statement_start"], summary["statement_end"])
        candidates = known.get((bank, *period), [])
        mask = history["statement_start"].eq(period[0]) & history["statement_end"].eq(period[1])
        previous_id = previous_identities[id(summary)]
        if previous_id:
            mask &= history["account_id"].eq(previous_id)
        else:
            mask &= history["account_id"].isna() | history["account_id"].eq("")
        historical_rows = Counter(map(row_signature, history.loc[mask].to_dict("records")))
        matches = {}
        for group, rows, logged in candidates:
            if not all(summary.get(field) is not None and
                       abs(sum(item[field] for item in group) - summary[field]) < 0.005 for field in fields):
                continue
            if Counter(map(row_signature, rows)) != historical_rows:
                continue
            # A newly downloaded zero-activity, zero-balance account cannot
            # identify which historical account was meant without its fingerprint.
            if not logged and not rows and not summary.get("opening_balance") and not summary.get("closing_balance"):
                continue
            identity = tuple(sorted(item["account_id"] for item in group))
            matches[identity] = (group, rows)
        if len(matches) != 1:
            if id(summary) in audit:
                summary["legacy_account_unverified"] = True
                changed = True
            continue
        group, rows = next(iter(matches.values()))
        if len(group) == 1:
            match = group[0]
            summary.update(account_id=match["account_id"], account_label=match["account_label"], bank=bank)
            summary.pop("legacy_account_unverified", None)
            summary["account_identity_verified"] = True
            changed = True
            continue

        # Older HSBC combined summaries merged accounts. Recreate their old
        # transaction IDs and split the summary only when every existing row
        # can be matched without altering a single validated transaction.
        legacy_rows = [{**row, "account_id": ""} for row in rows]
        assign_transaction_ids(legacy_rows)
        account_by_id = {old["transaction_id"]: new["account_id"] for old, new in zip(legacy_rows, rows)}
        mask = history["statement_start"].eq(period[0]) & history["statement_end"].eq(period[1])
        previous_id = previous_identities[id(summary)]
        if previous_id:
            mask &= history["account_id"].eq(previous_id)
        current_ids = history.loc[mask, "transaction_id"].astype(str)
        if len(current_ids) == len(account_by_id) and set(current_ids) == set(account_by_id):
            history.loc[mask, "account_id"] = current_ids.map(account_by_id)
            replacements[id(summary)] = group
            split_periods.add(period)
            changed = True

    # A missing historical PDF can use the sole identified account for that
    # bank/name, preserving the bank grouping used in the former dashboard.
    for summary in legacy:
        if summary.get("account_id") or id(summary) in replacements:
            continue
        bank = str(summary.get("bank") or statement_account(summary))
        name = summary.get("account_name", "")
        matches = {item["account_id"]: item for item in summaries
                   if item.get("account_id") and item.get("bank") == bank
                   and item.get("account_name", "") == name}
        if len(matches) == 1:
            match = next(iter(matches.values()))
            summary.update(account_id=match["account_id"], account_label=match["account_label"], bank=bank,
                           legacy_account_unverified=True)
        else:
            summary.update(account_details(bank, name=name), bank=bank, legacy_account_unverified=True)

    # Before account-aware imports, a statement period was globally unique.
    if not history.empty:
        for item in legacy:
            period = (item["statement_start"], item["statement_end"])
            if period in split_periods:
                continue
            mask = history["statement_start"].eq(period[0]) & history["statement_end"].eq(period[1])
            previous_id = previous_identities[id(item)]
            if previous_id:
                mask &= history["account_id"].eq(previous_id)
            else:
                mask &= history["account_id"].isna() | history["account_id"].eq("")
            history.loc[mask, "account_id"] = item["account_id"]
    summaries[:] = [item for summary in summaries for item in replacements.get(id(summary), [summary])]
    return changed


def statement_periods_from_history(
    history: pd.DataFrame,
    reconciliation: List[Dict[str, object]],
) -> List[Tuple[str, str]]:
    periods = {
        (str(item.get("statement_start", "")), str(item.get("statement_end", "")))
        for item in reconciliation
        if item.get("statement_start") and item.get("statement_end")
    }
    if not history.empty and {"statement_start", "statement_end"}.issubset(history.columns):
        periods.update(
            (str(start), str(end))
            for start, end in zip(history["statement_start"], history["statement_end"])
            if pd.notna(start) and pd.notna(end)
        )
    return sorted(periods)


def trust_existing_combined_pdf(
    root: Path,
    history: pd.DataFrame,
    reconciliation: List[Dict[str, object]],
    import_log: Dict[str, object],
) -> bool:
    """Register the existing combined history without parsing it during migration."""
    files = import_log.setdefault("files", {})
    combined = root / "combined.pdf"
    periods = statement_periods_from_history(history, reconciliation)
    if files or history.empty or not combined.exists() or not periods:
        return False
    digest = file_sha256(combined)
    files[digest] = {
        "source_file": combined.name,
        "status": "trusted_existing_history",
        "imported_at": datetime.now().astimezone().isoformat(timespec="seconds"),
        "statement_periods": [
            {"statement_start": start, "statement_end": end} for start, end in periods
        ],
        "transaction_count": int(len(history)),
    }
    return True


def deduplicate_statement_summaries(
    summaries: List[Dict[str, object]],
) -> List[Dict[str, object]]:
    """Collapse identical statement periods and reject conflicting duplicates."""
    by_period: Dict[Tuple[str, str, str], Dict[str, object]] = {}
    comparison_fields = (
        "opening_balance",
        "closing_balance",
        "printed_debits",
        "printed_credits",
        "computed_debits",
        "computed_credits",
        "transaction_count",
        "reconciled",
    )

    for summary in summaries:
        key = statement_key(summary)
        existing = by_period.get(key)
        if existing is None:
            by_period[key] = summary
            continue
        if any(existing.get(field) != summary.get(field) for field in comparison_fields):
            raise ValueError(
                "Conflicting PDFs contain different data for statement period "
                f"{key[1]} to {key[2]} for {statement_account(summary)}"
            )

    result = [by_period[key] for key in sorted(by_period)]
    latest = {}
    for item in result:
        if item.get("account_id"):
            latest[item["account_id"]] = statement_account(item)
    label_counts = Counter(latest.values())
    for item in result:
        identity = item.get("account_id")
        if identity:
            label = latest[identity]
            if label_counts[label] > 1:
                label = f"{label} ({identity[:6]})"
            item["account_label"] = label
    return result


def _safe_json(value: object) -> str:
    return json.dumps(value, ensure_ascii=False, separators=(",", ":")).replace("</", "<\\/")


DASHBOARD_TEMPLATE_PATH = Path(__file__).with_name("dashboard_template.html")
ING_RECONCILIATION_METHOD = "opening_plus_deposits_minus_withdrawals_equals_closing"


def statement_account(summary: Dict[str, object]) -> str:
    """Name the account a reconciliation summary belongs to.

    Newer summaries record their bank; older ones are recognised by how they
    were reconciled (only ING statements are reconciled from balances alone).
    """
    label = str(summary.get("account_label") or "").strip()
    if label:
        return label
    bank = str(summary.get("bank") or "").strip()
    if bank:
        return bank
    return "ING" if summary.get("reconciliation_method") == ING_RECONCILIATION_METHOD else "HSBC"


def transaction_accounts(data: pd.DataFrame, statements: List[Dict[str, object]]) -> List[str]:
    labels = {str(item.get("account_id") or statement_account(item)): statement_account(item)
              for item in statements}
    periods = defaultdict(set)
    for item in statements:
        periods[(str(item["statement_start"]), str(item["statement_end"]))].add(statement_account(item))
    result = []
    for row in data.to_dict("records"):
        account = labels.get(str(row.get("account_id") or ""))
        candidates = periods[(str(row.get("statement_start")), str(row.get("statement_end")))]
        result.append(account or (next(iter(candidates)) if len(candidates) == 1 else ""))
    return result


def _dashboard_records(df, reconciliation):
    data = df.reindex(columns=EXPECTED_COLUMNS).copy()
    for column in ("debit", "credit", "signed_amount", "amount", "confidence"):
        data[column] = pd.to_numeric(data[column], errors="coerce").fillna(0.0)
    for column in EXPECTED_COLUMNS:
        if column not in {"debit", "credit", "signed_amount", "amount", "confidence"}:
            data[column] = data[column].astype(object).where(data[column].notna(), "").astype(str)

    reconciliation = reconciliation or []
    statements = [dict(summary, account=statement_account(summary)) for summary in reconciliation]
    data["account"] = transaction_accounts(data, statements)

    records = data.to_dict(orient="records")
    _resolve_boq_transfers(records, statements)
    prior = defaultdict(set)
    for row in records:
        row.update(_review_metadata(row))
        if (row["kind"] == "expense" and row["remember_eligible"] and row["review_status"] == "reviewed"
                and row["category_source"] == "dashboard_manual"
                and row["category"] not in ("", "Uncategorised", "Income", "Transfers")):
            prior[_rule_key(row, "merchant")].add(row["category"])
    for row in records:
        if not row["review_eligible"]:
            continue
        if row["category"] not in ("", "Uncategorised", "Income", "Transfers"):
            row["suggested_category"] = row["category"]
        elif row["remember_eligible"] and row["category_source"] == "unmatched":
            choices = prior.get(_rule_key(row, "merchant"), set())
            if len(choices) == 1:
                row["suggested_category"] = next(iter(choices))
    return records


def _with_broker_coverage(net_worth, snapshots):
    if snapshots:
        net_worth = dict(net_worth or {"available": False, "problems": []})
        net_worth["investmentStatements"] = [
            {**{key: item[key] for key in (
                "provider", "account_label", "statement_start", "statement_end", "currency", "closing_value", "checks"
            )}, "holding_count": len(item["holdings"]),
             "coverage_id": item.get("account_id") or item["account_label"],
             "reconciled": item.get("reconciled") is True}
            for item in sorted(snapshots.values(), key=lambda item: item["statement_end"], reverse=True)
        ]
    return net_worth


def _editor_net_worth(output_path):
    existing = _previous_net_worth(output_path)
    log = output_path.parent / "statement_import_log.json"
    if not log.exists():
        return existing
    return _with_broker_coverage(existing, investment_snapshots(load_import_log(log)["files"]))


def _ordered_history(history):
    return history.sort_values(
        ["date", "source_page", "transaction_id"], kind="stable",
        key=lambda col: pd.to_numeric(col, errors="coerce") if col.name == "source_page" else col,
    )


def render_editor(history_path, reconciliation_path, output_path):
    """Serve the current source and local data without publishing, rebuilding prices or writing to disk."""
    root = history_path.parent
    watched = [history_path, reconciliation_path, output_path, root / "statement_import_log.json"]

    def revision():
        if any((root / name).exists() for name in (".statement-import-category", ".pending-statement-import")):
            raise ValueError("Import or edit in progress")
        return [p.stat().st_mtime_ns if p.exists() else None for p in watched]

    before = revision()
    history = _ordered_history(load_history(history_path))
    statements = load_reconciliation(reconciliation_path)
    net_worth = _editor_net_worth(output_path)
    if before != revision():
        raise ValueError("Dashboard changed during rendering")
    return _render_dashboard(history, output_path, statements, net_worth)


def build_dashboard(
    df: pd.DataFrame,
    output_path: Path,
    reconciliation: Optional[List[Dict[str, object]]] = None,
    net_worth: Optional[Dict[str, object]] = None,
) -> None:
    _write_text_atomically(output_path, _render_dashboard(df, output_path, reconciliation, net_worth))


def _render_dashboard(df, output_path, reconciliation, net_worth):
    reconciliation = reconciliation or []
    statements = [dict(summary, account=statement_account(summary)) for summary in reconciliation]
    records = _dashboard_records(df, reconciliation)
    category_options = dashboard_category_options(df)
    brokers = (net_worth or {}).get("investmentStatements") or []
    periods = [*reconciliation, *brokers]
    all_reconciled = bool(periods) and all(row.get("reconciled") is True for row in periods)
    statement_start = min((str(row["statement_start"]) for row in periods if row.get("statement_start")), default="")
    statement_end = max((str(row["statement_end"]) for row in periods if row.get("statement_end")), default="")
    generated_at = datetime.now().astimezone().strftime("%Y-%m-%d %H:%M %Z")
    account_names = sorted({item["account"] for item in statements}
                           | {item["account_label"] for item in brokers if item.get("account_label")})

    subtitle_parts = []
    if account_names:
        subtitle_parts.append(" and ".join(account_names) if len(account_names) <= 2 else ", ".join(account_names))
    if statement_start and statement_end:
        subtitle_parts.append(f"Statements {statement_start} to {statement_end}")
    subtitle_parts.append(f"Updated {generated_at}")

    page_title = "Bank Statement Dashboard"
    status_label = "All statements reconciled" if all_reconciled else "Reconciliation needs attention"
    values = {
        "PAGE_TITLE": html.escape(page_title),
        "SUBTITLE": html.escape(" · ".join(subtitle_parts)),
        "STATUS_CLASS": "ok" if all_reconciled else "warn",
        "STATUS_LABEL": html.escape(status_label),
        "GENERATED_AT": html.escape(generated_at),
        "TRANSACTIONS_JSON": _safe_json(records),
        "STATEMENTS_JSON": _safe_json(statements),
        "CATEGORY_OPTIONS_JSON": _safe_json(category_options),
        "NET_WORTH_JSON": _safe_json(net_worth or {"available": False, "problems": []}),
        "PLOTLY_JS": get_plotlyjs(),
        "BALANCE_SVG": DASHBOARD_TEMPLATE_PATH.with_name("03-Balance.svg").read_text(encoding="utf-8"),
        "WEB_TOOLS": DASHBOARD_TEMPLATE_PATH.with_name("web_tools.js").read_text(encoding="utf-8"),
        "DISPLAY_RATES": _safe_json(read_rates()),
    }
    template = DASHBOARD_TEMPLATE_PATH.read_text(encoding="utf-8")
    # One pass, so placeholders inside inserted data are never expanded.
    document = re.sub(r"__([A-Z_]+)__", lambda match: values.get(match.group(1), match.group(0)), template)
    document = "\n".join(line.rstrip() for line in document.splitlines()) + "\n"
    return document


def load_net_worth_settings(path: Optional[str]) -> Dict[str, object]:
    """Read the git-ignored Net worth settings; a missing file means no settings."""
    if not path or not Path(path).is_file():
        return {}
    return json.loads(Path(path).read_text(encoding="utf-8"))


def investment_key(statement: dict) -> tuple:
    return (statement["account_id"], statement["statement_start"], statement["statement_end"])


def investment_snapshots(logged_files: dict) -> dict:
    snapshots = {}
    for entry in logged_files.values():
        statement = entry.get("investment_statement")
        if statement:
            snapshots[investment_key(statement)] = statement
    return snapshots


def check_investment_snapshot(statement: dict, snapshots: dict) -> bool:
    for other in snapshots.values():
        if "csv" not in (statement.get("source_format"), other.get("source_format")):
            continue
        same_id = statement["account_id"] == other["account_id"]
        if same_id != (statement["account_label"] == other["account_label"]):
            raise ValueError("Ambiguous broker account identity")
        if (same_id and statement["statement_start"] <= other["statement_end"]
                and other["statement_start"] <= statement["statement_end"]):
            raise ValueError("Broker statement overlaps an existing valuation")
    previous = snapshots.get(investment_key(statement))
    if previous is not None and previous != statement:
        raise ValueError("Investment statement differs from the verified snapshot for the same account and period")
    return previous is not None


def describe_investment(statement: dict) -> dict:
    return {
        "accounts": statement["account_label"],
        "periods": f"{statement['statement_start']} to {statement['statement_end']}",
        "investment": {key: statement[key] for key in ("provider", "currency", "closing_value", "checks")},
        "captured": 0,
        "detail": (
            f"Verified {len(statement['holdings'])} holdings and {len(statement['transactions'])} itemised activities. "
            f"Closing value {statement['currency']} {statement['closing_value']:,.2f}. "
            + "; ".join(statement["checks"])
        ),
    }


def check_statements(args: argparse.Namespace) -> bool:
    """Preview the same ledger comparison as an import, without writing data."""
    root = Path(args.statement_dir).resolve()
    paths = [Path(path).expanduser().resolve() for path in args.statement_file] if args.statement_file else discover_statement_files(root)
    if not paths:
        print("No statement PDFs selected.")
        return True
    known_map = CategoryMatcher(load_known_categories(Path(args.categories_file).resolve()))
    history = load_history(Path(args.history_file).resolve())
    reconciliation = load_reconciliation(Path(args.reconciliation_file).resolve())
    log = load_import_log(Path(args.import_log_file).resolve())
    migrate_account_identity(root, history, reconciliation, log, paths)
    existing_summaries = {statement_key(item): item for item in reconciliation}
    existing_rows = defaultdict(Counter)
    for row in history.to_dict("records"):
        existing_rows[statement_key(row)][row_signature(row)] += 1
    existing_ids = set(history["transaction_id"].dropna().astype(str)) if not history.empty else set()
    seen = set(log["files"])
    snapshots = investment_snapshots(log["files"])
    ready = 0
    for path in paths:
        try:
            digest = file_sha256(path)
            if digest in seen:
                print(f"Already captured: {path.name} — identical PDF")
                ready += 1
                continue
            document = _open_statement_pdf(path, root)
            try:
                provider = detect_investment_statement(document[0].get_text()) if len(document) else None
                if provider:
                    snapshot = parse_investment_statement(document, provider)
                    duplicate = check_investment_snapshot(snapshot, snapshots)
                    snapshots[investment_key(snapshot)] = snapshot
                    seen.add(digest)
                    ready += 1
                    print(f"{'Already captured' if duplicate else 'Ready'}: {path.name} — verified {provider} investment statement")
                    continue
                bank = _detect_open_document_bank(document)
                if bank is None:
                    if not any(page.get_text().strip() for page in document):
                        raise ValueError("The PDF has no searchable text. Download the original digital statement.")
                    raise ValueError("Bank or statement layout could not be identified")
                records, summaries = _parse_open_statement_document(path, known_map, document)
            finally:
                document.close()
            if not summaries or not all(summary.get("reconciled") for summary in summaries):
                raise ValueError("The printed balances or transaction totals did not reconcile")
            accounts = ", ".join(sorted({statement_account(summary) for summary in summaries}))
            additions, fresh = plan_pdf_additions(records, summaries, existing_summaries, existing_rows, existing_ids)
            if additions:
                print(f"Ready: {path.name} — {accounts}, {len(fresh)} new transactions, {len(records) - len(fresh)} already captured")
            else:
                print(f"Already captured: {path.name} — {accounts}, {len(records)} matching transactions")
            for item in additions:
                key = statement_key(item)
                existing_summaries[key] = item
                existing_rows[key] = Counter(row_signature(row) for row in fresh if statement_key(row) == key)
            existing_ids.update(str(row["transaction_id"]) for row in fresh)
            seen.add(digest)
            ready += 1
        except (ValueError, OSError, RuntimeError) as exc:
            print(f"Needs attention: {path.name} — {exc}")
    print(f"{ready} of {len(paths)} PDF(s) ready for import. The check is read-only.")
    return ready == len(paths)


def main() -> None:
    parser = argparse.ArgumentParser(description="Append new validated bank statements and update the dashboard")
    parser.add_argument("--statement-file", nargs="+", default=None, help="One or more PDF statements to process")
    parser.add_argument("--copy-statements", nargs="+", help="Copy selected PDFs into the inbox before importing")
    parser.add_argument("--archive", action="store_true", help="Archive validated PDFs from the data folder and inbox")
    parser.add_argument("--bulk", action="store_true", help="Import every valid PDF and report files that need attention individually")
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--check", action="store_true", help="Identify and reconcile PDFs without changing any data")
    modes.add_argument("--recategorise-unmatched", action="store_true", help="Retry unresolved ledger categories and rebuild the local dashboard")
    parser.add_argument("--statement-dir", default=".", help="Folder scanned for PDFs when statement files are omitted")
    parser.add_argument("--history-file", default="bank_transactions.csv", help="CSV transaction history")
    parser.add_argument("--categories-file", default="merchant_categories.json", help="Reviewed merchant aliases and overrides")
    parser.add_argument("--reconciliation-file", default="statement_reconciliation.json", help="Statement-level reconciliation output")
    parser.add_argument("--import-log-file", default="statement_import_log.json", help="Registry of previously imported statement PDFs")
    parser.add_argument("--output-html", default="index.html", help="Dashboard HTML output")
    parser.add_argument("--investment-dir", default=None, help="Investment project folder with portfolio/current_portfolio.json, for the Net worth section")
    parser.add_argument("--price-cache-file", default=None, help="Where the last good Yahoo prices are kept for offline builds")
    parser.add_argument("--net-worth-settings", default=None, help="Local JSON settings for the Net worth section, e.g. {\"saver_account\": \"<bank>\"}")
    args = parser.parse_args()
    if args.recategorise_unmatched and (args.copy_statements or args.statement_file or args.archive):
        parser.error("--recategorise-unmatched operates on the existing ledger")
    if args.check:
        if args.copy_statements:
            parser.error("--check uses --statement-file to select PDFs")
        if not check_statements(args):
            raise SystemExit(1)
        return

    history_path = Path(args.history_file).resolve()
    history_path.parent.mkdir(parents=True, exist_ok=True)
    with ledger_lock(history_path):
        if args.recategorise_unmatched:
            recover_category_edit([history_path, Path(args.categories_file), Path(args.output_html)])
            if (history_path.parent / ".pending-statement-import").exists():
                raise ValueError("An import was interrupted. Run Update before recategorising.")
            history = load_history(history_path)
            count = recategorise_unmatched(history, load_known_categories(Path(args.categories_file)))
            if count:
                _save_history_atomically(history_path, history)
            output_path = Path(args.output_html)
            build_dashboard(history, output_path, load_reconciliation(Path(args.reconciliation_file)),
                            _previous_net_worth(output_path))
            print(f"Categorised {count} previously unmatched transactions.")
            return
        complete = run_import(args)
    if not complete:
        raise SystemExit(3)


def run_import(args: argparse.Namespace, *, previous_portfolio=None) -> bool:
    root = Path(args.statement_dir).resolve()
    if args.copy_statements:
        copy_statement_files(root, args.copy_statements)
    history_path = Path(args.history_file).resolve()
    categories_path = Path(args.categories_file).resolve()
    reconciliation_path = Path(args.reconciliation_file).resolve()
    import_log_path = Path(args.import_log_file).resolve()
    output_path = Path(args.output_html).resolve()

    recover_category_edit([history_path, categories_path, output_path])
    recover_import(history_path, reconciliation_path, import_log_path)
    category_config = CategoryMatcher(load_known_categories(categories_path))
    history = load_history(history_path)
    reconciliation = load_reconciliation(reconciliation_path)
    import_log = load_import_log(import_log_path)
    logged_transaction_count = sum(
        int(item.get("transaction_count", 0))
        for item in import_log.get("files", {}).values()
        if isinstance(item, dict)
        and item.get("status") in {"trusted_existing_history", "validated_and_appended"}
    )
    if history.empty and logged_transaction_count:
        raise ValueError(
            "The statement import log contains validated transactions but the CSV is empty. "
            "Restore bank_transactions.csv from backup before importing another statement."
        )
    import_log_changed = trust_existing_combined_pdf(
        root,
        history,
        reconciliation,
        import_log,
    )
    explicit_paths = [Path(value).resolve() for value in args.statement_file] if args.statement_file else []
    migrated = migrate_account_identity(root, history, reconciliation, import_log, explicit_paths)

    if args.statement_file:
        statement_files = [Path(value).resolve() for value in args.statement_file]
    else:
        statement_files = discover_statement_files(root)

    if not statement_files and history.empty and not reconciliation and not investment_snapshots(import_log["files"]):
        raise FileNotFoundError("No PDF statements or existing transaction history were found")

    logged_files = import_log.setdefault("files", {})
    records: List[Dict[str, object]] = []
    new_summaries: List[Dict[str, object]] = []
    existing_summaries = {statement_key(item): item for item in reconciliation}
    existing_rows = defaultdict(Counter)
    for record in history.to_dict("records"):
        existing_rows[statement_key(record)][row_signature(record)] += 1
    existing_ids = set(history["transaction_id"].dropna().astype(str)) if not history.empty else set()
    before_count = len(history)
    outcomes = []
    outcome_by_path = {}
    digest_by_path = {}
    imported_pdf_count = skipped_files = unrelated_files = investment_pdf_count = 0
    snapshots = investment_snapshots(logged_files)

    def describe_periods(summaries: List[Dict[str, object]]) -> Tuple[str, str]:
        accounts = ", ".join(sorted({statement_account(item) for item in summaries}))
        periods = sorted({(item["statement_start"], item["statement_end"]) for item in summaries})
        return accounts, ", ".join(f"{start} to {end}" for start, end in periods)

    print(f"Checking {len(statement_files)} PDF(s) against {before_count:,} existing transactions.", flush=True)
    for index, statement_file in enumerate(statement_files, start=1):
        relative = str(statement_file.relative_to(root)) if statement_file.is_relative_to(root) else statement_file.name
        outcome = {"file": relative, "status": "review", "added": 0, "captured": None}
        outcomes.append(outcome)
        outcome_by_path[statement_file] = outcome
        print(f"[{index}/{len(statement_files)}] Checking {relative}", flush=True)
        try:
            if not statement_file.exists():
                raise FileNotFoundError(statement_file)
            digest = file_sha256(statement_file)
            digest_by_path[statement_file] = digest
            if digest in logged_files:
                entry = logged_files[digest]
                if entry.get("investment_statement"):
                    outcome.update(describe_investment(entry["investment_statement"]))
                    outcome.update(status="captured", detail="Identical verified investment PDF already in the import log")
                    skipped_files += 1
                    continue
                known_periods = entry.get("statement_periods", [])
                matched = []
                for old in known_periods:
                    candidates = [item for item in existing_summaries.values()
                                  if item["statement_start"] == old["statement_start"] and item["statement_end"] == old["statement_end"]
                                  and (not old.get("account_id") or statement_key(item)[0] == old["account_id"])]
                    if len(candidates) == 1:
                        matched.extend(candidates)
                accounts, _ = describe_periods(matched)
                periods = ", ".join(f"{start} to {end}" for start, end in sorted({
                    (item["statement_start"], item["statement_end"]) for item in known_periods
                }))
                captured = entry.get("original_transaction_count")
                if captured is None and entry.get("status") != "duplicate_of_validated_history":
                    captured = entry.get("transaction_count")
                details = [
                    {"account": statement_account(item), "period": f"{item['statement_start']} to {item['statement_end']}",
                     "added": 0, "captured": item["transaction_count"], "additional_periods": []}
                    for item in entry.get("source_reconciliation", matched)
                ]
                outcome.update(status="captured", captured=captured, accounts=accounts, periods=periods,
                               detail="Identical PDF fingerprint already in the import log", statements=details)
                skipped_files += 1
                print("  Already captured — identical PDF", flush=True)
                continue

            # Open each previously unseen file once. Filename and download
            # suffix are irrelevant to account/period identification.
            with _open_statement_pdf(statement_file, root) as document:
                provider = detect_investment_statement(document[0].get_text()) if len(document) else None
                if provider:
                    snapshot = parse_investment_statement(document, provider)
                    if file_sha256(statement_file) != digest:
                        raise ValueError("The PDF changed while it was being read; try importing it again")
                    duplicate = check_investment_snapshot(snapshot, snapshots)
                    snapshots[investment_key(snapshot)] = snapshot
                    logged_files[digest] = {
                        "source_file": statement_file.name,
                        "status": "validated_investment_statement",
                        "imported_at": datetime.now().astimezone().isoformat(timespec="seconds"),
                        "transaction_count": 0,
                        "investment_statement": snapshot,
                    }
                    import_log_changed = True
                    outcome.update(describe_investment(snapshot))
                    if duplicate:
                        outcome.update(status="captured", detail="Matching verified investment snapshot already captured")
                        skipped_files += 1
                    else:
                        outcome.update(status="investment")
                        investment_pdf_count += 1
                    print(f"  {'Already captured' if duplicate else 'Verified'} — {provider} investment statement", flush=True)
                    continue
                bank = _detect_open_document_bank(document)
                if bank is None:
                    if sum(len(page.get_text().strip()) for page in document) < 25:
                        raise ValueError("PDF has no readable transaction text. Download the original digital statement.")
                    outcome.update(status="unrecognised", detail="No supported statement layout detected")
                    unrelated_files += 1
                    print(f"Skipped {statement_file.name}: not a recognised bank statement. Move it out of this folder if it is not a bank statement.", flush=True)
                    continue
                parsed, parsed_summaries = _parse_open_statement_document(statement_file, category_config, document)

            if not parsed_summaries:
                raise ValueError("No compatible bank statement periods were found")
            accounts, periods = describe_periods(parsed_summaries)
            outcome.update(accounts=accounts, periods=periods)
            if any(not item.get("reconciled") for item in parsed_summaries):
                raise ValueError("The printed transaction amounts and balances did not reconcile")
            fresh_summaries, fresh_records = plan_pdf_additions(
                parsed, parsed_summaries, existing_summaries, existing_rows, existing_ids,
            )
            if file_sha256(statement_file) != digest:
                raise ValueError("The PDF changed while it was being read; try importing it again")

            captured = len(parsed) - len(fresh_records)
            details = []
            for original_summary in parsed_summaries:
                account, start, end = statement_key(original_summary)
                portions = [item for item in fresh_summaries
                            if statement_key(item)[0] == account
                            and item.get("source_statement_start", item["statement_start"]) == start
                            and item.get("source_statement_end", item["statement_end"]) == end]
                added_count = sum(item["transaction_count"] for item in portions)
                details.append({
                    "account": statement_account(original_summary), "period": f"{start} to {end}",
                    "added": added_count, "captured": original_summary["transaction_count"] - added_count,
                    "additional_periods": [f"{item['statement_start']} to {item['statement_end']}" for item in portions],
                })
            outcome["statements"] = details
            records.extend(fresh_records)
            new_summaries.extend(fresh_summaries)
            for item in fresh_summaries:
                key = statement_key(item)
                existing_summaries[key] = item
                existing_rows[key] = Counter(
                    row_signature(row) for row in fresh_records if statement_key(row) == key
                )
            existing_ids.update(str(row["transaction_id"]) for row in fresh_records)
            logged_files[digest] = {
                "source_file": statement_file.name,
                "status": "validated_and_appended" if fresh_summaries else "duplicate_of_validated_history",
                "imported_at": datetime.now().astimezone().isoformat(timespec="seconds"),
                "statement_periods": [
                    {"account_id": account, "statement_start": start, "statement_end": end}
                    for account, start, end in sorted(map(statement_key, parsed_summaries))
                ],
                "source_reconciliation": parsed_summaries,
                "added_statement_periods": [
                    {"account_id": account, "statement_start": start, "statement_end": end}
                    for account, start, end in sorted(map(statement_key, fresh_summaries))
                ],
                "transaction_count": len(fresh_records),
                "original_transaction_count": len(parsed),
            }
            import_log_changed = True
            if fresh_summaries:
                imported_pdf_count += 1
                partial = captured > 0 or any(item.get("source_statement_start") for item in fresh_summaries)
                status = "mixed" if partial else "added"
                outcome.update(status=status, added=len(fresh_records), captured=captured,
                               detail=f"{len(fresh_summaries)} additional validated period(s)")
                print(f"  {len(fresh_records)} new transactions, {captured} already captured", flush=True)
            else:
                skipped_files += 1
                outcome.update(status="captured", captured=captured,
                               detail="All account dates, transactions and balances already exist in validated history")
                print(f"  Already captured — {captured} matching transactions", flush=True)
        except (ValueError, OSError, RuntimeError) as exc:
            if not args.bulk:
                raise
            outcome.update(status="review", detail=str(exc))
            print(f"  Needs attention — {exc}", flush=True)

    _apply_future_rules(records, category_config)
    new_frame = pd.DataFrame(records, columns=EXPECTED_COLUMNS)
    if not new_frame.empty:
        history = pd.concat([history, new_frame], ignore_index=True)

    summaries = deduplicate_statement_summaries(reconciliation + new_summaries)
    if not new_frame.empty:
        _refresh_boq_history(history, summaries)
    save_import_bundle(
        history_path, reconciliation_path, import_log_path,
        history if not new_frame.empty or migrated or (new_summaries and not history_path.exists()) else None,
        summaries if new_summaries or migrated else None,
        import_log if import_log_changed else None,
    )
    if outcomes:
        import_report(root, outcomes, before_count, len(history))

    dashboard_frame = history.copy()
    if not dashboard_frame.empty:
        dashboard_frame = dashboard_frame.sort_values(
            ["date", "source_page", "transaction_id"], kind="stable"
        )
    net_worth = previous_portfolio
    if args.investment_dir:
        dashboard_frame["account"] = transaction_accounts(dashboard_frame, summaries)
        saver_account = load_net_worth_settings(args.net_worth_settings).get("saver_account")
        matching = {statement_account(item) for item in summaries if item.get("bank") == saver_account}
        if len(matching) > 1:
            matching = {statement_account(item) for item in summaries
                        if item.get("bank") == saver_account and "saver" in str(item.get("account_name", "")).lower()}
        if len(matching) == 1:
            saver_account = next(iter(matching))
        net_worth = net_worth_for_dashboard(
            Path(args.investment_dir).expanduser(),
            dashboard_frame,
            [dict(summary, account=statement_account(summary)) for summary in summaries],
            Path(args.price_cache_file).resolve() if args.price_cache_file else None,
            saver_account=saver_account,
        )
        for problem in net_worth.get("problems", []):
            print(f"Net worth: {problem}")
    net_worth = _with_broker_coverage(net_worth, snapshots)
    build_dashboard(dashboard_frame, output_path, summaries, net_worth)
    if args.archive:
        archived = 0
        for path in discover_statement_files(root):
            outcome = outcome_by_path.get(path)
            if outcome and outcome["status"] in ("review", "unrecognised"):
                continue
            digest = digest_by_path.get(path) or file_sha256(path)
            if digest not in logged_files:
                continue
            try:
                destination = archive_statement(root, path, digest)
                if destination:
                    archived += 1
                    if outcome:
                        outcome["archive"] = str(destination.relative_to(root))
                elif outcome:
                    outcome["archive"] = "PDF remains in intake; retry archiving"
            except OSError as exc:
                if outcome:
                    outcome["archive"] = f"Saved ledger; archive move failed: {exc}"
                print(f"Could not archive {path.name}; the validated ledger is saved.", flush=True)
        print(f"Archived {archived} validated PDF(s) in {root / 'archive'}")
    if outcomes:
        report_path = import_report(root, outcomes, before_count, len(history))
        print(f"Import outcome report: {report_path}")

    if imported_pdf_count:
        print(f"Imported {imported_pdf_count} new PDF(s)")
        print(f"Appended {len(new_frame)} transactions")
        print(f"Validated and reconciled {len(new_summaries)} new statement(s)")
    else:
        print("No new statements found; transaction CSV left unchanged")
    if investment_pdf_count:
        print(f"Captured {investment_pdf_count} verified investment PDF(s)")
    print(f"Skipped {skipped_files} previously imported PDF(s)")
    if unrelated_files:
        print(f"Skipped {unrelated_files} PDF(s) that are not bank statements")
    print(f"Validated transaction history: {len(history)} rows")
    print(f"Transaction CSV: {history_path}")
    print(f"Reconciliation file: {reconciliation_path}")
    print(f"Import log: {import_log_path}")
    print(f"Saved dashboard to {output_path}")
    needs_review = sum(item["status"] == "review" or (args.bulk and item["status"] == "unrecognised") for item in outcomes)
    if needs_review:
        print(f"{needs_review} file(s) need attention. All other validated additions are saved.")
    return not needs_review


if __name__ == "__main__":
    main()
