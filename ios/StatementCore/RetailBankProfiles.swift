import Foundation

enum RetailBankProfiles {
    // Issuer signatures correspond to src/bank_profiles.py. Order disambiguates parent brands.
    static let profiles: [(String, [String])] = [
        ("BANKWEST", [#"\bBankwest\s*,?\s*(?:a division of|is a division of)\b"#, #"\bbankwest\.com\.au\b"#, #"^\s*Bankwest\b"#]),
        ("ST.GEORGE", [#"\bSt\.?\s*George\s+Bank\b"#, #"\bstgeorge\.com\.au\b"#, #"^\s*St\.?\s*George\b"#]),
        ("BANK OF MELBOURNE", [#"\bBank of Melbourne\b"#]),
        ("BANKSA", [#"\bBankSA\b"#, #"\bBank of South Australia\b"#]),
        ("UBANK", [#"\bU\s*Bank\s+(?:is a division of|a division of|is a brand of)\b"#, #"\bubank\.com\.au\b"#, #"^\s*U\s*Bank\s*$"#]),
        ("UP", [#"\bUp\s+(?:is a brand of|is a collaboration between)\b"#, #"\bup\.com\.au\b"#, #"\bFerocia Pty Ltd\b"#, #"^\s*Up(?: Bank)?\s*$"#]),
        ("ME", [#"\bMembers Equity Bank(?: Limited| Pty Ltd)?\b"#, #"\bmebank\.com\.au\b"#, #"^\s*ME(?: Bank)?\s*$"#]),
        ("VIRGIN MONEY", [#"\bVirgin Money(?: Australia)?\b"#, #"\bvirginmoney\.com\.au\b"#]),
        ("SUNCORP", [#"\bSuncorp(?: Bank|-Metway(?: Ltd| Limited)?)\b"#, #"\bsuncorp(?:bank)?\.com\.au\b"#, #"^\s*Suncorp\b"#]),
        ("GREAT SOUTHERN BANK", [#"\bGreat Southern Bank\b"#, #"\bCredit Union Australia Limited\b"#, #"\bgreatsouthernbank\.com\.au\b"#]),
        ("PEOPLE FIRST BANK", [#"\bPeople First Bank\b"#, #"\bpeoplefirstbank\.com\.au\b"#]),
        ("HERITAGE BANK", [#"\bHeritage Bank\b"#, #"\bheritage\.com\.au\b"#]),
        ("PEOPLE'S CHOICE", [#"\bPeople['’]s Choice(?: Credit Union)?\b"#, #"\bpeopleschoice\.com\.au\b"#]),
        ("BANK AUSTRALIA", [#"^\s*Bank Australia(?: Limited| Ltd)?\b"#, #"\bbankaust\.com\.au\b"#]),
        ("BEYOND BANK", [#"\bBeyond Bank(?: Australia)?\b"#, #"\bbeyondbank\.com\.au\b"#]),
        ("TEACHERS MUTUAL BANK", [#"\bTeachers Mutual Bank\b"#, #"\btmbank\.com\.au\b"#]),
        ("P&N BANK", [#"\bP\s*&\s*N Bank\b"#, #"\bpnbank\.com\.au\b"#]),
        ("IMB BANK", [#"\bIMB\s+Bank\b"#, #"\bIMB Ltd\b"#, #"\bimb\.com\.au\b"#]),
        ("NEWCASTLE PERMANENT", [#"\bNewcastle Permanent\b"#, #"\bnewcastlepermanent\.com\.au\b"#]),
        ("GREATER BANK", [#"\bGreater Bank\b"#, #"\bgreater\.com\.au\b"#]),
        ("BANK OF SYDNEY", [#"\bBank of Sydney\b"#, #"\bbanksyd\.com\.au\b"#]),
        ("AMP BANK", [#"\bAMP Bank(?: Limited| Ltd| GO)?\b"#, #"\bamp\.com\.au\b"#]),
        ("MACQUARIE", [#"\bMacquarie Bank(?: Limited| Ltd)?\b"#, #"\bMacquarie Business Banking\b"#, #"\bmacquarie\.com(?:\.au)?\b"#, #"^\s*Macquarie\b"#]),
        ("BENDIGO", [#"\bBendigo and Adelaide Bank Limited\b"#, #"\bBendigo Bank\b"#, #"\bbendigobank\.com\.au\b"#, #"^\s*Bendigo\b"#]),
        ("NAB", [#"\bNational Australia Bank Limited\b"#, #"\bnab\.com\.au\b"#, #"^\s*(?:\d[\d -]+\s+)?NAB\b"#]),
        ("WESTPAC", [#"\bWestpac Banking Corporation\b"#, #"\bwestpac\.com\.au\b"#, #"^\s*Westpac\b"#]),
        ("CBA", [#"\bCommonwealth Bank of Australia\b"#, #"\bCommonwealthBank\b"#, #"^\s*CommBank\b"#]),
        ("ANZ", [#"\bAustralia and New Zealand Banking Group Limited\b"#, #"\bwelcome to your ANZ account\b"#, #"^\s*ANZ\s+[A-Za-z ]+\bSTATEMENT\s*$"#]),
    ]

    static func detect(_ text: String) -> String? {
        let normalized = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard normalized.range(of: #"\b(?:statement|transaction summary|account activity)\b"#,
                               options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        let lines = text.components(separatedBy: .newlines)
        let firstTable = lines.firstIndex {
            $0.range(of: #"^\s*(?:transactions?|transaction details|transaction history|account transactions|account activity)\s*$"#,
                     options: [.regularExpression, .caseInsensitive]) != nil
        } ?? lines.count
        let regions = [lines.prefix(min(firstTable, 65)).joined(separator: "\n"), lines.suffix(18).joined(separator: "\n")]
        for region in regions {
            for (bank, patterns) in profiles {
                if patterns.contains(where: {
                    !PDFStatementLayout.matches($0, in: region, options: [.caseInsensitive, .anchorsMatchLines]).isEmpty
                }) { return bank }
            }
        }
        if normalized.localizedCaseInsensitiveContains("Your Statement"),
           normalized.localizedCaseInsensitiveContains("CommBank App"),
           normalized.localizedCaseInsensitiveContains("Account Number") { return "CBA" }
        return nil
    }
}
