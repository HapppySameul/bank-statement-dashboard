"""Read standard ANZ and CommBank statement tables with independent reconciliation.

The PDF's headings locate the columns on each page. Balance changes verify
the direction and amount of every transaction before the ledger can import it.
"""
import calendar
import re
from dataclasses import dataclass
from datetime import date, datetime
from decimal import Decimal
from typing import Optional
from bank_profiles import detect_retail_bank


MONEY = r"[-+]?\s*(?:AUD\s*)?\$?\s*[-+]?\d[\d,]*\.\d{2}(?:\s*(?:CR|DR)|[-+])?"
TEXT_DATE = r"\d{1,2}(?:st|nd|rd|th)?\s*[A-Za-z]{3,9}(?:\s*\d{2,4})?"
NUMERIC_DATE = r"\d{1,2}[/.-]\d{1,2}(?:[/.-]\d{2,4})?"
DATE_PART = rf"(?:{TEXT_DATE}|{NUMERIC_DATE})"
DATE_RANGE = rf"({DATE_PART})\s*(?:TO|[-–—])\s*({DATE_PART})"
TOTAL_FIELDS = {
    "opening": r"(?:opening|beginning|starting) balance",
    "closing": r"(?:closing|ending|end) balance",
    "debits": r"(?:total (?:debits|withdrawals|money out|payments)|withdrawals (?:&|and) debits|money out)",
    "credits": r"(?:total (?:credits|deposits|money in)|deposits (?:&|and) credits|money in)",
}


def parse_money(text: str) -> Optional[int]:
    text = re.sub(r"^\.{3,}", "", text.strip()).upper()
    if not re.fullmatch(MONEY, text):
        return None
    debit_balance = text.endswith(("DR", "-"))
    cleaned = re.sub(r"\s|,|\$|AUD|CR|DR", "", text).rstrip("-+")
    if not re.fullmatch(r"[-+]?\d+\.\d{2}", cleaned):
        return None
    value = int(Decimal(cleaned) * 100)
    return -abs(value) if debit_balance else value


def money_values(text: str) -> list[int]:
    values = []
    for match in re.finditer(rf"(?<![\d.])(?:{MONEY})(?![\d.])|\bNil\b", text, re.I):
        value = 0 if match.group().strip().lower() == "nil" else parse_money(match.group())
        if value is not None:
            values.append(value)
    return values


def date_components(value: str) -> Optional[tuple[int, int, Optional[int]]]:
    numeric = re.fullmatch(r"(\d{1,2})[/.-](\d{1,2})(?:[/.-](\d{2,4}))?", value.strip())
    if numeric:
        day, month, year = numeric.groups()
        month = int(month)
    else:
        named = re.fullmatch(r"(\d{1,2})(?:st|nd|rd|th)?\s*([A-Za-z]{3,9})(?:\s*(\d{2,4}))?", value.strip(), re.I)
        if not named:
            return None
        day, month_name, year = named.groups()
        try:
            month = datetime.strptime(month_name[:3].title(), "%b").month
        except ValueError:
            return None
    return int(day), month, int(year) + 2000 if year and len(year) == 2 else int(year) if year else None


def read_period(text: str) -> tuple[date, date]:
    # Some statements have separate start/end labels, other banks print a
    # date range after 'Period', and others put it below the statement title.
    start_end = re.search(
        rf"(?:statement\s+(?:starts|begins|start date)|(?:^|\n)\s*starts|(?:^|\n)\s*from)\s*:?\s*({DATE_PART})"
        rf".*?(?:statement\s+(?:ends|end date)|\bends|(?:^|\n)\s*to)\s*:?\s*({DATE_PART})",
        text, re.I | re.S | re.M,
    )
    labelled = re.search(
        rf"(?:statement\s+period|statement\s+number\s+\d+|\bperiod)\s*:?\s*(?:from\s+)?{DATE_RANGE}",
        text, re.I,
    )
    matches = [start_end or labelled] if start_end or labelled else list(re.finditer(DATE_RANGE, text, re.I))
    periods = set()
    for match in matches:
        left, right = map(date_components, match.groups())
        if left is None or right is None or right[2] is None:
            continue
        try:
            end = date(right[2], right[1], right[0])
            start = date(left[2] or end.year, left[1], left[0])
            if left[2] is None and start > end:
                start = date(end.year - 1, left[1], left[0])
        except ValueError:
            continue
        if start <= end:
            periods.add((start, end))
    if len(periods) != 1:
        raise ValueError("Could not identify a unique statement period")
    return periods.pop()


def up_period(text: str) -> tuple[date, date]:
    """Up's monthly statements often identify the period by month instead of dates."""
    if re.search(r"\binterim statement\b", text, re.I):
        return read_period(text)
    match = re.search(r"\b([A-Za-z]{3,9})(?:\s*[-–]\s*([A-Za-z]{3,9}))?\s+(\d{4})\s+Statement\b", text, re.I)
    if not match:
        return read_period(text)
    first, last, year = match.groups()
    first_month = datetime.strptime(first[:3].title(), "%b").month
    last_month = datetime.strptime((last or first)[:3].title(), "%b").month
    start_year = int(year) - int(first_month > last_month)
    return date(start_year, first_month, 1), date(int(year), last_month, calendar.monthrange(int(year), last_month)[1])


def transaction_date(value: str, period: tuple[date, date]) -> Optional[date]:
    components = date_components(value)
    if components is None:
        return None
    day, month, year = components
    candidates = []
    for candidate_year in ([year] if year else range(period[0].year, period[1].year + 1)):
        try:
            candidate = date(candidate_year, month, day)
        except ValueError:
            continue
        if period[0] <= candidate <= period[1]:
            candidates.append(candidate)
    if len(candidates) != 1:
        raise ValueError("Transaction date cannot be resolved within the statement period")
    return candidates[0]


@dataclass(frozen=True)
class Word:
    left: float
    right: float
    top: float
    text: str


def page_rows(page) -> list[list[Word]]:
    words = sorted(
        (Word(float(x0), float(x1), float(y0), str(text))
         for x0, y0, x1, _, text, *_ in page.get_text("words")),
        key=lambda word: (word.top, word.left),
    )
    rows: list[list[Word]] = []
    for word in words:
        if rows and abs(rows[-1][0].top - word.top) <= 3.5:
            rows[-1].append(word)
        else:
            rows.append([word])
    return [sorted(row, key=lambda word: word.left) for row in rows]


def row_text(row: list[Word]) -> str:
    return " ".join(word.text for word in row)


@dataclass(frozen=True)
class Table:
    date: float
    description: float
    debit: float
    credit: Optional[float]
    balance: Optional[float]

    @property
    def amount_start(self) -> float:
        return min(self.debit, self.credit) if self.credit is not None else self.debit

    @classmethod
    def from_header(cls, row: list[Word]) -> Optional["Table"]:
        anchors = {}
        for index, word in enumerate(row):
            token = word.text.lower().strip(":")
            if token == "date":
                anchors.setdefault("date", word.left)
            elif token in ("transaction", "description", "details", "particulars", "narrative", "reference", "payee", "activity", "detail"):
                anchors.setdefault("description", word.left)
            elif token == "account" and index + 1 < len(row) and row[index + 1].text.lower() == "activity":
                anchors.setdefault("description", word.left)
            elif token in ("money",) and index + 1 < len(row):
                direction = row[index + 1].text.lower()
                if direction in ("in", "out"):
                    anchors["credit" if direction == "in" else "debit"] = word.left
            elif re.fullmatch(r"(?:debits?|withdrawals?|out|dr)(?:\(\$\))?", token):
                anchors["debit"] = word.left
            elif re.fullmatch(r"(?:credits?|deposits?|in|cr)(?:\(\$\))?", token):
                anchors["credit"] = word.left
            elif token == "amount":
                anchors["debit"] = word.left
            elif re.fullmatch(r"balance(?:\(\$\))?", token):
                anchors["balance"] = word.left
        if not {"date", "description", "debit"}.issubset(anchors):
            return None
        amounts = [anchors["debit"]]
        if "credit" in anchors:
            amounts.append(anchors["credit"])
        ordered = [anchors["date"], anchors["description"], *sorted(amounts)]
        if "balance" in anchors:
            ordered.append(anchors["balance"])
        if ordered != sorted(set(ordered)):
            return None
        return cls(anchors["date"], anchors["description"], anchors["debit"], anchors.get("credit"), anchors.get("balance"))

    def monetary_cells(self, row: list[Word]) -> list[tuple[float, int]]:
        amounts = []
        for index, word in enumerate(row):
            if word.right < self.amount_start - 8:
                continue
            value = parse_money(word.text)
            if value is None:
                continue
            if index + 1 < len(row):
                following = row[index + 1]
                if following.left - word.right <= 12 and following.text.upper() == "DR":
                    value = -abs(value)
            amounts.append((word.right, value))
        return amounts

    def description_text(self, row: list[Word]) -> str:
        # A right-aligned large debit can extend left of the debit heading.
        # Keep the description only up to the first numeric cell.
        monetary_words = [word.left for word in row
                          if word.right >= self.amount_start - 8 and parse_money(word.text) is not None]
        end = min([self.amount_start, *monetary_words])
        return row_text([word for word in row if self.description - 4 <= word.left < end]).strip(" $")

    def date_text(self, row: list[Word]) -> str:
        return row_text([word for word in row if self.date - 6 <= word.left < self.description - 4])


def read_printed_totals(pages: list[list[list[Word]]]) -> dict[str, list[int]]:
    """Collect independent summary values, including horizontal summary tables."""
    totals: dict[str, list[int]] = {field: [] for field in TOTAL_FIELDS}
    for rows in pages:
        for index, row in enumerate(rows):
            text = row_text(row)
            lower = text.lower()
            summary_headings = [field for field, pattern in TOTAL_FIELDS.items() if re.search(pattern, lower)]
            if "transaction totals" in lower and "closing balance" in lower:
                values = money_values(text)
                if len(values) == 3:
                    for field, value in zip(("debits", "credits", "closing"), values):
                        totals[field].append(value)
            elif len(summary_headings) == 4 and index + 1 < len(rows):
                values = money_values(row_text(rows[index + 1]))
                if len(values) == 4:
                    # Horizontal CBA account-balance summary: opening, debits,
                    # credits, closing, in the order printed on the page.
                    fields = sorted(summary_headings, key=lambda field: re.search(TOTAL_FIELDS[field], lower).start())
                    for field, value in zip(fields, values):
                        totals[field].append(value)
            elif len(summary_headings) == 1:
                field = summary_headings[0]
                match = re.search(rf"{TOTAL_FIELDS[field]}(?:\s+on\s+{DATE_PART})?\s*:?\s*({MONEY}|\bNil\b)", text, re.I)
                if match:
                    values = money_values(match.group(1))
                    if values:
                        totals[field].append(values[0])
                # On some cover pages the amount starts on the following line.
                elif re.fullmatch(rf"{TOTAL_FIELDS[field]}\s*:?", lower) and index + 1 < len(rows):
                    following = row_text(rows[index + 1])
                    if re.fullmatch(rf"{MONEY}|\bNil\b", following, re.I):
                        totals[field].extend(money_values(following))
            if "totals at end of period" in lower:
                values = money_values(text)
                if len(values) != 3 and index + 2 < len(rows):
                    headings = row_text(rows[index + 1]).lower()
                    if "withdrawals" in headings and "deposits" in headings and "balance" in headings:
                        values = money_values(row_text(rows[index + 2]))
                if len(values) == 3:
                    for field, value in zip(("debits", "credits", "closing"), values):
                        totals[field].append(value)
    return totals


def read_account_number(text: str, pages: list[list[list[Word]]], bank: str) -> str:
    """Read a full account identifier and, for short accounts, its BSB."""
    label = r"\baccount\s*(?:number|no\.?|#)"
    numbers = {
        re.sub(r"\D", "", match.group(1))
        for match in re.finditer(rf"{label}\s*:?\s*([0-9][0-9 \t-]{{4,30}}[0-9])", text, re.I)
    }
    numbers.update(
        re.sub(r"\D", "", match.group(1))
        for match in re.finditer(r"^\s*account\s*:?\s*([0-9][0-9 \t-]{5,20}[0-9])\s*$", text, re.I | re.M)
    )
    if bank == "UP":
        numbers.update(re.sub(r"\D", "", item) for item in re.findall(
            r"\baccount\s+(\d{8,12})\b", text, re.I
        ))
    bsbs = {re.sub(r"\D", "", match.group(1))
            for match in re.finditer(r"\b(?:BSB(?:\s+number)?|branch number)\s*:?\s*(\d{3}[ -]?\d{3})\b", text, re.I)}
    # Macquarie and some other banks print BSB, account number and account
    # name as column headers with the values immediately below them.
    for rows in pages:
        for index, row in enumerate(rows[:-1]):
            headers = row_text(row).lower()
            if "bsb" not in headers or not re.search(label, headers):
                continue
            heading = next((word.left for word in row if word.text.lower() == "account"), None)
            if heading is None:
                continue
            following = rows[index + 1]
            if following[0].top - row[0].top > 25:
                continue
            bsb_words = row_text([word for word in following if word.right <= heading + 3])
            if re.fullmatch(r"\d{3}[ -]?\d{3}", bsb_words):
                bsbs.add(re.sub(r"\D", "", bsb_words))
            account_words = []
            for word in following:
                if word.left < heading - 5:
                    continue
                if not re.fullmatch(r"[\d-]+", word.text):
                    break
                account_words.append(word.text)
            candidate = re.sub(r"\D", "", " ".join(account_words))
            if len(candidate) >= 6:
                numbers.add(candidate)
    if len(numbers) != 1:
        raise ValueError("Could not identify a single full account number on the statement")
    number = numbers.pop()
    if len(number) < 8:
        if len(number) < 6 or len(bsbs) != 1:
            raise ValueError("A short account number requires a readable BSB")
        number = next(iter(bsbs)) + number
    return number


def read_grouped_up(pages: list[list[list[Word]]], period: tuple[date, date]) -> tuple[list[dict], dict]:
    """Up's grouped chronological statement lists timed transactions by day.

    Its printed Money In and Money Out figures are independent checks because
    the individual rows do not carry running balances.
    """
    totals = read_printed_totals(pages)
    saved = None
    for rows in pages:
        for index, row in enumerate(rows):
            lower = row_text(row).lower()
            for field in ("opening", "closing"):
                label = re.search(rf"{TOTAL_FIELDS[field]}\s*:?\s*({MONEY})", row_text(row), re.I)
                if label:
                    value = parse_money(label.group(1))
                    if value is not None:
                        totals[field].append(value)
            if "money in" not in lower or "money out" not in lower or "saved" not in lower:
                continue
            if index + 1 < len(rows):
                values = money_values(row_text(rows[index + 1]))
                if len(values) in (3, 4):
                    credits, debits, saved = values[-3:]
                    totals["credits"].append(abs(credits))
                    totals["debits"].append(abs(debits))
                    break
    if saved != 0:
        raise ValueError("Up statements with saver activity require separate account breakdowns")
    if any(not totals[field] or len(set(totals[field])) != 1 for field in ("opening", "closing", "credits", "debits")):
        raise ValueError("Up requires unambiguous opening, closing, money-in and money-out figures")
    opening, closing = totals["opening"][0], totals["closing"][0]
    printed_debits, printed_credits = abs(totals["debits"][0]), abs(totals["credits"][0])
    records = []
    current_date = None
    pending = None
    day_heading = re.compile(r"^(?:Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday),?\s+(.+)$", re.I)
    time_label = re.compile(r"\b\d{1,2}:\d{2}\s*(?:am|pm)\b", re.I)

    def finish() -> None:
        nonlocal pending
        if pending is None:
            return
        if pending["amount"] is None or not pending["description"]:
            raise ValueError("An Up transaction is missing its amount or description")
        signed = pending["amount"]
        records.append({
            "date": pending["date"].isoformat(), "source_page": pending["page"],
            "statement_page": pending["page"], "raw_description": " ".join(pending["description"]),
            "debit": max(-signed, 0) / 100, "credit": max(signed, 0) / 100,
        })
        pending = None

    for page_number, rows in enumerate(pages, 1):
        for row in rows:
            text = row_text(row)
            if re.search(r"\b(?:saver transactions|statement was generated|page \d+ of|up banking terms)\b", text, re.I):
                finish()
                current_date = None
                continue
            heading = day_heading.fullmatch(text)
            if heading:
                finish()
                current_date = transaction_date(heading.group(1), period)
                if current_date is None:
                    raise ValueError("Could not read an Up daily transaction heading")
                continue
            clock = time_label.search(text) if current_date is not None else None
            if clock:
                finish()
                pending = {"date": current_date, "page": page_number, "description": [], "amount": None}
                text = text[clock.end():].strip()
            if pending is None:
                continue
            # Up credits carry a plus sign; purchases/debits carry a dollar
            # amount without it. Read the final monetary cell on the line.
            match = re.search(rf"({MONEY})\s*$", text, re.I)
            if match and "$" in match.group(1) and pending["amount"] is None:
                raw_amount = match.group(1).strip()
                value = parse_money(raw_amount)
                if value is None:
                    raise ValueError("Unreadable Up transaction amount")
                pending["amount"] = abs(value) if raw_amount.startswith("+") or raw_amount.upper().endswith("CR") else -abs(value)
                text = text[:match.start()].strip()
            if text:
                pending["description"].append(text)
        finish()
    debits = sum(round(row["debit"] * 100) for row in records)
    credits = sum(round(row["credit"] * 100) for row in records)
    differences = (debits - printed_debits, credits - printed_credits, opening + credits - debits - closing)
    return records, {
        "bank": "UP", "opening_balance": opening / 100, "closing_balance": closing / 100,
        "printed_debits": printed_debits / 100, "printed_credits": printed_credits / 100,
        "computed_debits": debits / 100, "computed_credits": credits / 100,
        "debit_difference": differences[0] / 100, "credit_difference": differences[1] / 100,
        "balance_difference": differences[2] / 100,
        "reconciliation_method": "printed_debit_credit_totals_and_closing_balance",
        "reconciled": all(value == 0 for value in differences),
        "transaction_count": len(records), "mismatched_rows": 0,
    }


def read_statement(document, bank: str) -> tuple[str, tuple[date, date], list[dict], dict]:
    first_page = document[0].get_text()
    page_texts = [page.get_text() for page in document]
    full_text = "\n".join(page_texts)
    if re.search(r"\b(?:home loan|residential invest(?:ment)? loan|credit card|loan)\s+statement\b", first_page, re.I):
        raise ValueError("This layout is for AUD transaction and savings accounts")
    if re.search(r"\bforeign currency account\b|\bcurrency\s*:\s*(?!AUD\b)[A-Z]{3}\b", first_page, re.I):
        raise ValueError("This ledger accepts AUD statement amounts")
    pages = [page_rows(page) for page in document]
    period_parser = up_period if bank == "UP" else read_period
    try:
        period = period_parser(first_page)
    except ValueError:
        period = period_parser("\n".join(row_text(row) for row in pages[0]))
    number = read_account_number(full_text, pages, bank)
    # Some downloads include a completely blank duplex-printing page after
    # the numbered statement. Do not treat that padding as a missing page.
    last_text_page = max((index for index, text in enumerate(page_texts, start=1) if text.strip()), default=0)
    numbered = [(index, int(number), int(total)) for index, text in enumerate(page_texts, start=1)
                for number, total in re.findall(r"\bpage\s*:?\s*(\d+)\s*(?:of|/)\s*(\d+)", text, re.I)]
    if any(index != number or total != last_text_page for index, number, total in numbered):
        raise ValueError("The PDF does not contain the complete numbered statement")

    if bank == "UP" and not any(Table.from_header(row) for rows in pages for row in rows):
        transactions, summary = read_grouped_up(pages, period)
        return number, period, transactions, summary

    totals = read_printed_totals(pages)
    transactions = []
    table_found = False
    opening = None
    running = None
    mismatches = 0
    unchecked_rows = 0
    verified_rows = 0
    for page_index, rows in enumerate(pages, start=1):
        table = None
        current_date = None
        pending = None
        fee_summary_date = None
        page_debits = page_credits = 0

        def finish_transaction() -> None:
            nonlocal pending, opening, running, mismatches, page_debits, page_credits, unchecked_rows, verified_rows
            if pending is None:
                return
            amounts = pending["amounts"]
            if not amounts:
                # A dated interest-rate or administrative entry may have no
                # monetary activity. Independent statement totals still apply.
                pending = None
                return
            balance_present = table.balance is not None and amounts[-1][0] >= table.balance - 8
            transaction_amounts = sorted(amounts[:-1] if balance_present else amounts)
            if len(transaction_amounts) not in (1, 2):
                raise ValueError(f"Transaction without a complete amount on page {page_index}")
            if running is None:
                if not totals["opening"]:
                    raise ValueError("No printed opening balance was found")
                opening = running = totals["opening"][0]

            printed_balance = amounts[-1][1] if balance_present else None
            if len(transaction_amounts) == 2:
                if table.credit is None:
                    raise ValueError("A signed-amount table has more than one amount per row")
                left, right = (abs(amount[1]) for amount in transaction_amounts)
                debit, credit = (left, right) if table.debit < table.credit else (right, left)
            else:
                amount_right, amount = transaction_amounts[0]
                if table.credit is None:
                    debit, credit = max(-amount, 0), max(amount, 0)
                else:
                    # Amount columns are right-aligned. The balance delta
                    # establishes the direction even for long numeric amounts.
                    left_is_debit = table.debit < table.credit
                    right_heading = max(table.debit, table.credit)
                    if amount_right < right_heading - 6:
                        debit, credit = (abs(amount), 0) if left_is_debit else (0, abs(amount))
                    elif amount_right > right_heading + 12:
                        debit, credit = (0, abs(amount)) if left_is_debit else (abs(amount), 0)
                    elif printed_balance is not None and unchecked_rows == 0:
                        delta = printed_balance - running
                        debit, credit = (abs(amount), 0) if delta < 0 else (0, abs(amount))
                    else:
                        raise ValueError(f"Could not determine debit or credit column on page {page_index}")
                    if amount < 0 and credit:
                        mismatches += 1
            running += credit - debit
            if printed_balance is not None:
                verified_rows += 1
                if running != printed_balance:
                    mismatches += 1
                unchecked_rows = 0
            else:
                unchecked_rows += 1
            page_debits += debit
            page_credits += credit
            transactions.append({
                "date": pending["date"].isoformat(), "source_page": page_index,
                "statement_page": page_index,
                "raw_description": " ".join(pending["descriptions"]).strip(),
                "debit": debit / 100, "credit": credit / 100,
            })
            pending = None

        for row in rows:
            text = row_text(row)
            lower = text.lower()
            header = Table.from_header(row)
            if header:
                finish_transaction()
                table = header
                table_found = True
                continue
            if table is None:
                continue
            if "totals at end of page" in lower:
                finish_transaction()
                printed = money_values(text)
                if len(printed) == 2 and printed != [page_debits, page_credits]:
                    mismatches += 1
                table = None
                continue
            if any(heading in lower for heading in ("account balance summary", "totals at end of period", "this statement includes", "your credit interest rate summary")):
                finish_transaction()
                table = None
                continue
            amounts = table.monetary_cells(row)
            date_cell = table.date_text(row)
            # Both banks often put an opening/closing row in the transaction
            # table; this provides independent evidence of the balances.
            if "opening balance" in lower or re.search(r"\b(?:balance )?brought forward\b", lower) and "interest rate" not in lower:
                finish_transaction()
                if not amounts:
                    raise ValueError("Opening balance row has no readable balance")
                value = amounts[-1][1]
                if running is None:
                    opening = running = value
                    totals["opening"].append(value)
                elif running != value:
                    mismatches += 1
                continue
            if "closing balance" in lower or re.search(r"\b(?:balance )?carried forward\b", lower):
                finish_transaction()
                if not amounts:
                    raise ValueError("Closing balance row has no readable balance")
                value = amounts[-1][1]
                if running != value:
                    mismatches += 1
                if "closing balance" in lower:
                    totals["closing"].append(value)
                table = None
                continue

            row_date = transaction_date(date_cell, period)
            description = table.description_text(row)
            # Bendigo includes a detailed fee calculation inside the
            # transaction table. Only its final net charge affects the account.
            if bank == "BENDIGO" and "monthly transaction summary" in lower:
                finish_transaction()
                fee_summary_date = row_date or current_date
                if fee_summary_date is None:
                    raise ValueError("Fee summary has no date")
                continue
            if fee_summary_date is not None:
                if "net transaction fees" not in lower:
                    if row_date:
                        raise ValueError("Fee summary ended before the net charge")
                    continue
                if len(amounts) != 2:
                    raise ValueError("Fee summary has no readable net charge and balance")
                current_date = fee_summary_date
                row_date = current_date
                fee_summary_date = None
            if row_date:
                finish_transaction()
                current_date = row_date
                pending = {"date": row_date, "descriptions": [], "amounts": [], "top": row[0].top}
            elif date_cell:
                continue
            elif amounts and pending and pending["amounts"] and (
                table.balance is None or amounts[0][0] < table.balance - 8
                or pending["amounts"][-1][0] >= table.balance - 8
            ):
                # Some statements omit a repeated date on consecutive rows.
                finish_transaction()
            if amounts and pending is None:
                if current_date is None:
                    raise ValueError(f"Transaction without a date on page {page_index}")
                pending = {"date": current_date, "descriptions": [], "amounts": [], "top": row[0].top}

            # CBA prints amounts beside the final line of a wrapped
            # description; ANZ often prints them on the first line instead.
            # Assemble all of those physical lines into one logical row.
            if pending is not None and (row_date or amounts or (
                description and row[0].top - pending["top"] <= 20
                and all(word.left >= table.description - 4 and word.right < table.amount_start + 4
                        for word in row if word.left >= table.date - 6)
            )):
                if description:
                    pending["descriptions"].append(description)
                pending["amounts"].extend(amounts)
                pending["top"] = row[0].top
        finish_transaction()
        if fee_summary_date is not None:
            raise ValueError("Incomplete Bendigo fee summary")

    if opening is None and totals["opening"] and not transactions:
        opening = totals["opening"][0]
    if not table_found or opening is None or not totals["closing"]:
        raise ValueError("A complete transaction table with printed opening and closing balances is required")
    for field in ("debits", "credits"):
        if re.search(TOTAL_FIELDS[field], full_text, re.I) and not totals[field]:
            raise ValueError(f"Could not read the printed total {field}")
    if any(not row["raw_description"].strip() for row in transactions):
        raise ValueError("A transaction has no readable description")
    closing = totals["closing"][0]
    debits = sum(round(row["debit"] * 100) for row in transactions)
    credits = sum(round(row["credit"] * 100) for row in transactions)
    expected = {"opening": opening, "closing": closing, "debits": debits, "credits": credits}
    for field, values in totals.items():
        if any((abs(value) if field in ("debits", "credits") else value) != expected[field] for value in values):
            mismatches += 1
    # The transaction balance and independently stated closing balance must
    # agree to the cent, even when a statement has no activity or printed totals.
    balance_difference = opening + credits - debits - closing
    printed_debits = abs(totals["debits"][0]) if totals["debits"] else None
    printed_credits = abs(totals["credits"][0]) if totals["credits"] else None
    # NAB sometimes prints a running balance only after the last transaction
    # of a day. Formats with no individual balances need both independent
    # transaction totals; a matching closing balance alone is insufficient.
    if verified_rows < len(transactions) and (printed_debits is None or printed_credits is None):
        raise ValueError("Transactions without individual running balances require both printed debit and credit totals")
    summary = {
        "bank": bank, "opening_balance": opening / 100, "closing_balance": closing / 100,
        "printed_debits": printed_debits / 100 if printed_debits is not None else None,
        "printed_credits": printed_credits / 100 if printed_credits is not None else None,
        "computed_debits": debits / 100, "computed_credits": credits / 100,
        "debit_difference": (debits - printed_debits) / 100 if printed_debits is not None else None,
        "credit_difference": (credits - printed_credits) / 100 if printed_credits is not None else None,
        "balance_difference": balance_difference / 100, "mismatched_rows": mismatches,
        "reconciliation_method": "every_available_balance_and_printed_totals",
        "reconciled": mismatches == 0 and balance_difference == 0,
        "transaction_count": len(transactions),
    }
    return number, period, transactions, summary
