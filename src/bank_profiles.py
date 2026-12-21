"""Australian retail statement issuers and their distinctive PDF text.

Brand-specific signatures take precedence over a parent bank's legal name.
The profiles only identify issuers; transaction layouts are discovered from the
PDF table and independently reconciled before any transaction is imported.
"""
import re


# Include consumer banking brands as well as independent institutions.
# More specific brands come before their parent issuers.
BANK_PROFILES = {
    "BANKWEST": (r"\bBankwest\s*,?\s*(?:a division of|is a division of)\b", r"\bbankwest\.com\.au\b", r"^\s*Bankwest\b"),
    "ST.GEORGE": (r"\bSt\.?\s*George\s+Bank\b", r"\bstgeorge\.com\.au\b", r"^\s*St\.?\s*George\b"),
    "BANK OF MELBOURNE": (r"\bBank of Melbourne\b",),
    "BANKSA": (r"\bBankSA\b", r"\bBank of South Australia\b"),
    "UBANK": (r"\bU\s*Bank\s+(?:is a division of|a division of|is a brand of)\b", r"\bubank\.com\.au\b", r"^\s*U\s*Bank\s*$"),
    "UP": (r"\bUp\s+(?:is a brand of|is a collaboration between)\b", r"\bup\.com\.au\b", r"\bFerocia Pty Ltd\b", r"^\s*Up(?: Bank)?\s*$"),
    "ME": (r"\bMembers Equity Bank(?: Limited| Pty Ltd)?\b", r"\bmebank\.com\.au\b", r"^\s*ME(?: Bank)?\s*$"),
    "VIRGIN MONEY": (r"\bVirgin Money(?: Australia)?\b", r"\bvirginmoney\.com\.au\b"),
    "SUNCORP": (r"\bSuncorp(?: Bank|-Metway(?: Ltd| Limited)?)\b", r"\bsuncorp(?:bank)?\.com\.au\b", r"^\s*Suncorp\b"),
    "GREAT SOUTHERN BANK": (r"\bGreat Southern Bank\b", r"\bCredit Union Australia Limited\b", r"\bgreatsouthernbank\.com\.au\b"),
    "PEOPLE FIRST BANK": (r"\bPeople First Bank\b", r"\bpeoplefirstbank\.com\.au\b"),
    "HERITAGE BANK": (r"\bHeritage Bank\b", r"\bheritage\.com\.au\b"),
    "PEOPLE'S CHOICE": (r"\bPeople['’]s Choice(?: Credit Union)?\b", r"\bpeopleschoice\.com\.au\b"),
    "BANK AUSTRALIA": (r"^\s*Bank Australia(?: Limited| Ltd)?\b", r"\bbankaust\.com\.au\b"),
    "BEYOND BANK": (r"\bBeyond Bank(?: Australia)?\b", r"\bbeyondbank\.com\.au\b"),
    "TEACHERS MUTUAL BANK": (r"\bTeachers Mutual Bank\b", r"\btmbank\.com\.au\b"),
    "P&N BANK": (r"\bP\s*&\s*N Bank\b", r"\bpnbank\.com\.au\b"),
    "IMB BANK": (r"\bIMB\s+Bank\b", r"\bIMB Ltd\b", r"\bimb\.com\.au\b"),
    "NEWCASTLE PERMANENT": (r"\bNewcastle Permanent\b", r"\bnewcastlepermanent\.com\.au\b"),
    "GREATER BANK": (r"\bGreater Bank\b", r"\bgreater\.com\.au\b"),
    "BANK OF SYDNEY": (r"\bBank of Sydney\b", r"\bbanksyd\.com\.au\b"),
    "AMP BANK": (r"\bAMP Bank(?: Limited| Ltd| GO)?\b", r"\bamp\.com\.au\b"),
    "MACQUARIE": (r"\bMacquarie Bank(?: Limited| Ltd)?\b", r"\bMacquarie Business Banking\b", r"\bmacquarie\.com(?:\.au)?\b", r"^\s*Macquarie\b"),
    "BENDIGO": (r"\bBendigo and Adelaide Bank Limited\b", r"\bBendigo Bank\b", r"\bbendigobank\.com\.au\b", r"^\s*Bendigo\b"),
    "NAB": (r"\bNational Australia Bank Limited\b", r"\bnab\.com\.au\b", r"^\s*(?:\d[\d -]+\s+)?NAB\b"),
    "WESTPAC": (r"\bWestpac Banking Corporation\b", r"\bwestpac\.com\.au\b", r"^\s*Westpac\b"),
    "CBA": (r"\bCommonwealth Bank of Australia\b", r"\bCommonwealthBank\b", r"^\s*CommBank\b"),
    "ANZ": (r"\bAustralia and New Zealand Banking Group Limited\b", r"\bwelcome to your ANZ account\b", r"^\s*ANZ\s+[A-Za-z ]+\bSTATEMENT\s*$"),
}

SPECIALIZED_BANKS = ("HSBC", "ING", "BOQ")


def detect_retail_bank(text: str) -> str | None:
    """Use statement branding and issuer details, avoiding merchant mentions."""
    normalized = " ".join(text.split())
    if not re.search(r"\b(?:statement|transaction summary|account activity)\b", normalized, re.I):
        return None

    # A consumer brand generally appears in the title/header or issuer footer.
    # Transaction descriptions between those regions can mention other banks.
    lines = text.splitlines()
    first_table = next((i for i, line in enumerate(lines)
                        if re.fullmatch(r"\s*(?:transactions?|transaction details|transaction history|account transactions|account activity)\s*", line, re.I)), len(lines))
    header = "\n".join(lines[:min(first_table, 65)])
    footer = "\n".join(lines[-18:])
    for region in (header, footer):
        for bank, patterns in BANK_PROFILES.items():
            if any(re.search(pattern, region, re.I | re.M) for pattern in patterns):
                return bank

    # Some CommBank PDFs contain the logo as an image without selectable brand
    # text, but still identify their banking app and account on the first page.
    if (re.search(r"\bYour Statement\b", normalized, re.I)
            and re.search(r"\bCommBank App\b", normalized, re.I)
            and re.search(r"\bAccount Number\b", normalized, re.I)):
        return "CBA"
    return None
