import Foundation

/// Reporting metadata only. Statement readers own the signed amounts and balances.
struct Classification {
    let kind: String
    let category: String
    let reason: String
    let confidence: Double
    let source: String
    let review: Bool
    let suggestion: String?

    init(_ kind: String, _ category: String, _ reason: String, _ confidence: Double = 0.96,
         source: String = "statement", review: Bool = false, suggestion: String? = nil) {
        self.kind = kind
        self.category = category
        self.reason = reason
        self.confidence = confidence
        self.source = source
        self.review = review
        self.suggestion = suggestion
    }
}

struct TransactionClassifier {
    private struct Brand {
        let name: String
        let category: String
        let aliases: [String]

        init(_ name: String, _ category: String, _ aliases: String...) {
            self.name = name
            self.category = category
            self.aliases = [name.lowercased()] + aliases
        }
    }

    // Longest token prefix wins independently of the order of catalogue entries.
    private static let brandsByPrefix: [String: Brand] = {
        var result = [String: Brand]()
        for brand in brands {
            for alias in brand.aliases {
                let key = normalise(alias)
                if result[key] == nil { result[key] = brand }
            }
        }
        return result
    }()

    private static let maxPrefix = brandsByPrefix.keys.map { $0.split(separator: " ").count }.max() ?? 1

    private static func matchBrand(_ name: String) -> Brand? {
        let words = name.split(separator: " ")
        for length in (1...maxPrefix).reversed() where words.count >= length {
            if words.count > length, MerchantEvidence.roadSuffixes.contains(String(words[length])) { continue }
            if let brand = brandsByPrefix[words.prefix(length).joined(separator: " ")] { return brand }
        }
        return nil
    }

    static let publicBusinessNames = brands.map(\.name)

    private static let brands: [Brand] = [
        Brand("Uber Eats", "Dining & Takeaway", "ubereats", "uber payment eats", "uber bv eats"),
        Brand("Uber One", "Subscriptions"),
        Brand("Uber Trip", "Transport", "uber ride", "uber bv trip", "uber trips"),
        Brand("Coles Express", "Transport", "coles express fuel", "reddy express"),
        Brand("Woolworths Petrol", "Transport", "woolworths fuel", "woolworths caltex"),
        Brand("Woolworths Mobile", "Utilities", "woolworths everyday mobile"),
        Brand("Coles Insurance", "Insurance"),
        Brand("Woolworths Insurance", "Insurance"),
        Brand("Woolworths Everyday Extra", "Subscriptions", "everyday extra"),
        Brand("Coles Plus", "Subscriptions", "colesplus"),
        Brand("Woolworths Everyday Market", "Shopping", "everyday market by woolworths"),
        Brand("Woolworths At Work", "Groceries"),
        Brand("Woolworths", "Groceries", "woolies", "woolworths metro", "woolworths online"),
        Brand("Coles", "Groceries", "coles local", "coles online", "coles supermarket"),
        Brand("ALDI", "Groceries"), Brand("IGA", "Groceries", "supa iga"),
        Brand("Harris Farm", "Groceries"), Brand("Costco Fuel", "Transport"), Brand("Costco", "Groceries"),
        Brand("DoorDash", "Dining & Takeaway", "door dash"), Brand("Menulog", "Dining & Takeaway"),
        Brand("McDonalds", "Dining & Takeaway", "mcdonald s", "maccas"),
        Brand("KFC", "Dining & Takeaway"), Brand("Hungry Jacks", "Dining & Takeaway", "hungry jack s"),
        Brand("Dominos", "Dining & Takeaway", "domino s"), Brand("Guzman y Gomez", "Dining & Takeaway"),
        Brand("Subway Restaurants", "Dining & Takeaway"),
        Brand("China Bar", "Dining & Takeaway"), Brand("Haidilao", "Dining & Takeaway"),
        Brand("Sushi Sushi", "Dining & Takeaway"), Brand("Sushi Train", "Dining & Takeaway"),
        Brand("Noodle Box", "Dining & Takeaway"), Brand("GyG", "Dining & Takeaway"),
        Brand("Breadtop", "Cafes & Drinks"), Brand("The Coffee Emporium", "Cafes & Drinks"),
        Brand("The Alley Tea", "Cafes & Drinks"), Brand("T2 Tea", "Cafes & Drinks"),
        Brand("Starbucks", "Cafes & Drinks"), Brand("Coffee Club", "Cafes & Drinks"),
        Brand("Myki", "Transport"), Brand("PTV", "Transport"), Brand("Opal", "Transport", "tfnsw opal", "opal fare"),
        Brand("Transport for NSW", "Transport", "transportnsw", "transport for nsw", "tfnsw"),
        Brand("Linkt", "Transport", "transurban"), Brand("Eastlink", "Transport"), Brand("VicRoads", "Transport", "vic roads"),
        Brand("Ampol", "Transport"), Brand("BP Connect", "Transport"), Brand("Shell Coles", "Transport"),
        Brand("Chemist Warehouse", "Health", "chemistwh", "chemist warehou"),
        Brand("Priceline Pharmacy", "Health"), Brand("Amcal", "Health"),
        Brand("Bupa", "Insurance"), Brand("Medibank", "Insurance"),
        Brand("JB Hi-Fi", "Shopping", "jb hi fi", "jbhifi"), Brand("Bunnings", "Shopping", "bunningsgro"),
        Brand("Kmart", "Shopping"), Brand("Big W", "Shopping"), Brand("Myer", "Shopping"),
        Brand("Officeworks", "Shopping"), Brand("David Jones", "Shopping"), Brand("IKEA", "Shopping"),
        Brand("Ticketmaster Australia", "Entertainment", "ticketmaster au"),
        Brand("Eventbrite", "Entertainment"), Brand("Palace Cinemas", "Entertainment"),
        Brand("Village Cinemas", "Entertainment"), Brand("Dendy Cinemas", "Entertainment"),
        Brand("Netflix", "Entertainment"), Brand("Spotify", "Entertainment"), Brand("Hoyts", "Entertainment"),
        Brand("Telstra", "Utilities"), Brand("Optus", "Utilities"), Brand("AGL Energy", "Utilities"),
        Brand("Origin Energy", "Utilities"), Brand("EnergyAustralia", "Utilities"),
        Brand("Qantas", "Travel"), Brand("Jetstar", "Travel"), Brand("Virgin Australia", "Travel"),
        Brand("Sydney Trains", "Transport"), Brand("Sydney Metro", "Transport"),
        Brand("Translink", "Transport", "translink qld"), Brand("SkyBus", "Transport"),
        Brand("Metro Trains", "Transport"), Brand("Transperth", "Transport"),
        Brand("13cabs", "Transport", "13 cabs"), Brand("DiDi", "Transport", "didi mobility"),
        Brand("Wilson Parking", "Transport"), Brand("Secure Parking", "Transport"),
        Brand("7-Eleven Fuel", "Transport", "7 eleven fuel"), Brand("Metro Petroleum", "Transport"),
        Brand("EG Ampol", "Transport"),
        Brand("Flybuys Travel", "Travel"), Brand("Flight Centre", "Travel"),
        Brand("Webjet", "Travel"), Brand("Hotels.com", "Travel", "hotels com"), Brand("Agoda", "Travel"),
        Brand("Singapore Airlines", "Travel"), Brand("Air New Zealand", "Travel"), Brand("Emirates", "Travel"),
        Brand("Travelodge", "Travel"), Brand("Accor Hotels", "Travel"), Brand("Expedia", "Travel"),
        Brand("Oporto", "Dining & Takeaway"), Brand("Red Rooster", "Dining & Takeaway"),
        Brand("Grill'd", "Dining & Takeaway", "grill d"), Brand("Nandos", "Dining & Takeaway", "nando s"),
        Brand("Sushi Hub", "Dining & Takeaway"), Brand("Schnitz", "Dining & Takeaway"),
        Brand("Roll'd", "Dining & Takeaway", "roll d"), Brand("Zambrero", "Dining & Takeaway"),
        Brand("Bakers Delight", "Cafes & Drinks", "baker s delight"), Brand("Gloria Jeans", "Cafes & Drinks"),
        Brand("Boost Juice", "Cafes & Drinks"), Brand("Gong Cha", "Cafes & Drinks"),
        Brand("Chatime", "Cafes & Drinks"), Brand("San Churro", "Cafes & Drinks"),
        Brand("Foodland", "Groceries"), Brand("Foodworks", "Groceries"), Brand("Drakes", "Groceries"),
        Brand("FreshChoice", "Groceries"), Brand("Spudshed", "Groceries"),
        Brand("Dan Murphys", "Cafes & Drinks", "dan murphy s"), Brand("BWS", "Cafes & Drinks"),
        Brand("Liquorland", "Cafes & Drinks"), Brand("First Choice Liquor", "Cafes & Drinks"),
        Brand("Uniqlo", "Shopping"), Brand("Harvey Norman", "Shopping"), Brand("The Good Guys", "Shopping"),
        Brand("The Reject Shop", "General Retail", "reject shop"),
        Brand("Miniso", "General Retail"), Brand("Daiso", "General Retail"), Brand("Muji", "General Retail"),
        Brand("TK Maxx", "Shopping", "tkmaxx"), Brand("Cotton On", "Shopping"),
        Brand("Country Road", "Shopping"), Brand("Anaconda Stores", "Shopping"),
        Brand("Rebel Sport", "Shopping"), Brand("Spotlight Stores", "Shopping"),
        Brand("Supercheap Auto", "Shopping"), Brand("Bonds Outlet", "Shopping"),
        Brand("Decathlon", "Shopping"), Brand("Amazon AU", "Shopping", "amazon marketplace", "amazon reta"),
        Brand("Disney Plus", "Entertainment", "disneyplus"), Brand("Event Cinemas", "Entertainment"),
        Brand("Ticketek", "Entertainment"), Brand("Ticketmaster", "Entertainment"),
        Brand("Audible", "Subscriptions"), Brand("YouTube Premium", "Subscriptions"),
        Brand("Amazon Prime", "Subscriptions"), Brand("Adobe Creative Cloud", "Subscriptions"),
        Brand("Anytime Fitness", "Health"), Brand("Fitness First", "Health"),
        Brand("Snap Fitness", "Health"), Brand("TerryWhite Chemmart", "Health", "terry white chemmart"),
        Brand("nib Health", "Insurance"), Brand("AAMI Insurance", "Insurance"),
        Brand("RACV Insurance", "Insurance"), Brand("Allianz Insurance", "Insurance"),
        Brand("Vodafone", "Utilities"), Brand("Aussie Broadband", "Utilities"),
        Brand("TPG Internet", "Utilities"), Brand("iiNet", "Utilities"),
        Brand("Red Energy", "Utilities"), Brand("Sydney Water", "Utilities"),
        Brand("Yarra Valley Water", "Utilities"), Brand("Greater Western Water", "Utilities"),
        Brand("Australia Post", "Government & Fees", "auspost"),
        Brand("Travel Insurance Direct", "Insurance"),
        Brand("Avis Car Rental", "Travel"), Brand("Europcar", "Travel"),
        Brand("Avis Rent A Car", "Travel"), Brand("Budget Rent A Car", "Travel"),
        Brand("AirAsia", "Travel", "air asia"), Brand("Scoot Airlines", "Travel", "flyscoot"),
        Brand("Malaysia Airlines", "Travel"), Brand("Thai Airways", "Travel"),
        Brand("Cathay Pacific", "Travel"), Brand("Korean Air", "Travel"),
        Brand("Trip.com", "Travel", "trip com"), Brand("Klook", "Travel"),
        Brand("Tripadvisor", "Travel", "trip advisor"), Brand("Luxury Escapes", "Travel"),
        Brand("Airbnb", "Travel"), Brand("Booking.com", "Travel", "booking com")
    ]

    let merchant: String
    let decision: Classification
    let ruleKey: String

    private static func clean(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // The retail layouts append terminal, city and card references after
        // the merchant. Limit truncation to recognised card records.
        if let abn = name.range(of: #"(?i)\bABN\s*[:#-]?\s*(?:\d\s*){10}\d(?!\d)"#, options: .regularExpression) {
            name.removeSubrange(abn)
            name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let card = name.range(of: #"(?i)^(?:EFTPOS|VISA|MASTERCARD|CARD PURCHASE|\d{1,2}[A-Z]{3}\d{2}\s)"#,
                              options: .regularExpression) != nil
        if card {
            name = name.replacingOccurrences(of: #"\s+\d{5,}\b.*$"#, with: "", options: .regularExpression)
        }
        for pattern in [
            #"(?i)^(?:visa |mastercard |eftpos )?debit card (?:purchase|refund)\s*[-–]?\s*"#,
            #"(?i)^\d{1,2}[A-Z]{3}\d{2}\s+.*?\b(?:VISA|MASTERCARD)\s+AUD\s+"#,
            #"(?i)\s+(?:(?:eftpos|visa|mastercard|debit|card)\s+)?purchase\s*[-–]?\s*card\s+[*x\d]+$"#,
            #"(?i)^(?:(?:card |visa |mastercard |debit |eftpos )*(?:purchase|refund|reversal|eftpos|visa|mastercard)\b[\s*-]*(?:AUD\s+)?|(?:TEN|TAN)\d+\s+|\d{1,2}[A-Z]{3}\d{2}\s+)+"#,
            #"(?i)^(?:SQ|SQUARE|KPAY|PAYPAL|SP|ZLR)\s*\*\s*"#,
            #"(?i)\s+(?:ABN\s*[:#-]?\s*(?:\d\s*){11}|(?:ref\s*[:#]?\s*)?\d{6,}|CWA[A-Z0-9]{4})$"#
        ] {
            name = name.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        return name.isEmpty ? raw : name
    }

    // Compatibility for exact scoped rules persisted before additional
    // issuer and payment processor wrappers were recognised.
    static func previousRuleKey(_ raw: String) -> String? {
        let key = normalise(clean(raw))
        guard !genericMerchants.contains(key), key.contains(where: \.isLetter) else { return nil }
        return key
    }

    private static func merchantName(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Match processors only at the start and with their statement delimiter.
        // A bank name or processor by itself is not a merchant identity.
        let wrappers = [
            #"(?i)^(?:eftpos |pos |visa |mastercard |debit card )?(?:auth|pos auth|terminal|trace|approval|ref no)\s*[:#]?\s*\d{5,}\s+"#,
            #"(?i)^(?:pos|purchase) (?:authorisation|authorization|ref)\s*[:#]?\s*\d{5,}\s+"#,
            #"(?i)^(?:(?:visa |mastercard |eftpos )?(?:debit |credit )?card (?:purchase|refund)|(?:visa|mastercard) debit (?:card )?(?:purchase|refund)|(?:visa |mastercard |eftpos )?debit (?:purchase|transaction))\s*[-–:]?\s*(?:AUD\s+)?"#,
            #"(?i)^(?:(?:visa |mastercard |eftpos )?(?:cr |dr )?card (?:purchase|payment|transaction)|pos purchase|point[- ]of[- ]sale|visa debit|mastercard debit)\b\s*[-–:]?\s*(?:AUD\s+)?"#
        ]
        for pattern in wrappers {
            if let prefix = text.range(of: pattern, options: .regularExpression) { text.removeSubrange(prefix) }
        }
        let wrapped = text != raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if wrapped {
            text = text.replacingOccurrences(of: #"\s+\d{5,}\b.*$"#, with: "", options: .regularExpression)
        }
        let issuer = clean(text)
        text = issuer.replacingOccurrences(
            of: #"(?i)^(?:TST|TOAST|SUMUP|STRIPE|IZETTLE|IZ|PP|TYRO|SHOPIFY)\s*\*+\s*"#,
            with: "", options: .regularExpression
        )
        if wrapped || raw.range(of: #"(?i)^(?:EFTPOS|VISA|MASTERCARD|CARD PURCHASE|SQ\s*\*|PAYPAL\s*\*)"#, options: .regularExpression) != nil {
            text = text.replacingOccurrences(of: #"(?i)\s+(?:AU|AUS)$"#, with: "", options: .regularExpression)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func normalise(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_AU"))
            .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    static let genericMerchants: Set<String> = ["", "eftpos visa aud", "card transaction", "sumup", "square payment", "pos", "mcc", "tyro", "stripe", "eftpos purchase", "visa debit", "mastercard", "sq", "card", "debit", "pending", "osko", "payid", "unknown", "unknown merchant", "paypal", "square", "card purchase", "eftpos", "visa", "transfer", "payment", "uber", "bank transfer"]

    init(_ row: Transaction, library: MerchantLibrary? = nil) {
        let details = MerchantEvidence.extractCode(from: row.description)
        let cleaned = Self.merchantName(details.name)
        let key = Self.normalise(cleaned)
        let text = " " + Self.normalise(row.description) + " "
        let name = " " + key + " "
        let multipleServices = ["coles money", "coles financial", "coles credit", "woolworths money",
                                "woolworths financial", "woolworths credit"]
        let brand = multipleServices.contains { name.hasPrefix(" " + $0 + " ") } ? nil : Self.matchBrand(key)
        merchant = brand?.name ?? (cleaned.isEmpty ? "Unknown merchant" : cleaned)
        let base = Self.classify(text, credit: row.cents > 0, brand: brand, name: name, code: details.code)
        let usable = !Self.genericMerchants.contains(key) && key.contains(where: \.isLetter)
            && !["paypal ", "visa debit ", "mastercard debit ", "sq ", "stripe "].contains(where: key.hasPrefix)
        ruleKey = usable ? Self.normalise(merchant) : ""
        decision = library?.decision(for: usable ? key : "", text: text, fallback: base, credit: row.cents > 0) ?? base
    }

    private static func classify(_ text: String, credit: Bool, brand: Brand?, name: String,
                                 code: String?) -> Classification {
        func has(_ phrases: String...) -> Bool {
            phrases.contains { text.contains(" " + $0 + " ") }
        }
        let transfer = credit ? "incoming_transfer" : "outgoing_transfer"
        let reversal = has("refund", "refunded", "reversal", "chargeback", "purchase return")
        let refund = credit && (reversal || has("eftpos", "visa purchase", "card purchase", "mastercard purchase"))
        if credit && !reversal && has("cashback", "cash back", "cash rewards") {
            return Classification("cashback", "Income", "Cashback")
        }
        if !refund {
            if credit && has("salary", "payroll", "wages", "pay run", "payrun") {
                return Classification("income", "Income", "Salary")
            }
            if has("interest paid", "credit interest", "debit interest", "interest earned", "interest charged", "bonus interest", "interest payment") || text == " interest "
                || (credit && text == " base interest ") {
                return Classification(credit ? "income" : "expense", credit ? "Income" : "Government & Fees", "Interest")
            }
            if credit && has("dividend", "distribution payment") {
                return Classification("income", "Income", "Investment income")
            }
            if !credit && has("account fee", "transaction fee", "overdraw fee", "monthly fee", "annual fee",
                              "atm fee", "payment fee", "bank fee", "late fee", "dishonour fee", "foreign currency fee") {
                return Classification("expense", "Government & Fees", "Fee")
            }
            if !credit && has("rent", "rental payment", "real estate") && !has("car rent", "rent a car") {
                return Classification("expense", "Housing & Rent", "Rent")
            }
            if has("broker funding", "brokerage deposit", "betashares", "ibkr", "interactive brokers",
                   "commsec", "stake funding", "investment contribution", "super contribution") {
                return Classification(transfer, "Investments", "Investment movement")
            }
            if has("credit card payment", "card payment received", "card repayment", "card autopay")
                || (credit && has("payment received thank you", "payment thank you", "payment received thanks")) {
                return Classification(transfer, "Transfers", "Card repayment")
            }
            if has("to own account", "from own account", "to saver", "from saver", "to offset", "from offset",
                   "own account", "between accounts", "internal transfer", "to savings", "from savings",
                   "to my account", "from my account") {
                return Classification(transfer, "Transfers", "Own account")
            }
            if !credit && has("atm withdrawal", "cash withdrawal", "atm cash") {
                return Classification("expense", "Cash & ATM", "Cash withdrawal")
            }
            if [" transfer ", " to ", " from ", " rtp ", " osko ", " payid "].contains(where: text.hasPrefix) {
                return Classification("unknown", "Uncategorised", "Check transfer", 0.4, source: "possible_transfer", review: true)
            }
            if credit {
                return Classification("unknown", "Uncategorised", "Check credit", 0, review: true)
            }
        }
        let kind = credit ? "refund" : "expense"
        if brand == nil && (name == " uber " || name.hasPrefix(" uber bv ")) {
            return Classification(kind, "Uncategorised", "Which Uber service?", 0, source: "ambiguous", review: true)
        }
        let alias = brand.map { Classification(kind, $0.category, $0.name, 0.94, source: "merchant_alias") }
        return MerchantEvidence.classify(name, kind: kind, code: code, brand: alias)
    }
}

extension TransactionClassifier {
    /// Both legs must have transfer evidence. Equal amounts on their own are
    /// common for unrelated purchases and deposits, especially on payday.
    static func pairedTransfers(in ledger: Ledger, library: MerchantLibrary? = nil) -> Set<String> {
        struct Reference: Hashable {
            let day: String
            let amount: UInt64
            let reference: String
        }
        struct Leg {
            let id: String
            let account: String
            let isCredit: Bool
            let row: Transaction
        }
        guard ledger.accountCount > 1 else { return [] }
        // A word boundary also matches inside "123456-A". Never pair on a
        // prefix or choose between competing reference and trace fields.
        guard let label = try? NSRegularExpression(pattern: #"\b(?:ref(?:erence)?|trace)\b"#),
              let token = try? NSRegularExpression(pattern: #"^\s*[#:-]?\s*([a-z0-9]{6,})[.,;:]?(?=\s|$)"#) else { return [] }
        // BOQ's To:/From: rows identify the opposite account without a trace.
        // Match both full identities using the importer, never the display suffix.
        struct Movement: Hashable {
            let day: String
            let amount: UInt64
            let sender: String
            let recipient: String
        }
        var movements = [Movement: [Leg]]()
        var groups = [Reference: [Leg]]()
        for statement in ledger.statements {
            for (index, row) in statement.transactions.enumerated() {
                let raw = row.description.lowercased()
                let credit = row.cents > 0
                if row.cents != 0, raw.hasPrefix(credit ? "from:" : "to:"),
                   raw.range(of: #"\A(?:to|from): +(?:everyday account|future saver) +[0-9]{9}\z"#, options: .regularExpression) != nil,
                   TransactionClassifier(row).decision.source == "possible_transfer" {
                    let other = PDFStatementLayout.identity("BOQ", String(raw.suffix(9))).id
                    let key = Movement(day: row.date, amount: row.cents.magnitude,
                                       sender: credit ? other : statement.accountID,
                                       recipient: credit ? statement.accountID : other)
                    movements[key, default: []].append(Leg(id: "\(statement.id)/\(index)",
                                                            account: statement.accountID, isCredit: credit, row: row))
                    continue
                }
                guard raw.contains("transfer") || raw.contains("osko") || raw.contains("payid"),
                      TransactionClassifier(row).decision.source == "possible_transfer" else { continue }
                let labels = label.matches(in: raw, range: NSRange(raw.startIndex..., in: raw))
                guard labels.count == 1, let field = Range(labels[0].range, in: raw) else { continue }
                let tail = String(raw[field.upperBound...])
                guard let match = token.firstMatch(in: tail, range: NSRange(tail.startIndex..., in: tail)),
                      let value = Range(match.range(at: 1), in: tail) else { continue }
                let ref = tail[value]
                guard !ref.hasPrefix("ref"), !ref.hasPrefix("trace") else { continue }
                let key = Reference(day: row.date, amount: row.cents.magnitude, reference: String(ref))
                groups[key, default: []].append(Leg(id: "\(statement.id)/\(index)", account: statement.accountID,
                                                    isCredit: credit, row: row))
            }
        }
        var paired = Set<String>()
        for legs in Array(groups.values) + Array(movements.values) where legs.count == 2 {
            guard legs[0].account != legs[1].account, legs[0].isCredit != legs[1].isCredit else { continue }
            // Count competing legs before applying a saved salary rule.
            if let library, legs.contains(where: {
                TransactionClassifier($0.row, library: library).decision.source != "possible_transfer"
            }) { continue }
            paired.formUnion(legs.map(\.id))
        }
        return paired
    }
}
