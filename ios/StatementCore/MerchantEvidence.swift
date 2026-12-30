import Foundation

/// Evidence about a business, independent of the bank's posting direction.
/// Only the merchant part is searched for business terms. Keep the original
/// text for a bank-supplied MCC, which may follow a terminal reference.
enum MerchantEvidence {
    private struct Signal {
        let category: String
        let phrase: String
    }

    // Visa Merchant Data Standards Manual, section 2. Limit this to codes
    // that map unambiguously to a supported reporting category.
    private static let codes = [
        "4111": "Transport", "5411": "Groceries", "5541": "Transport",
        "5812": "Dining & Takeaway", "5912": "Health", "7011": "Travel",
        "7523": "Transport", "7832": "Entertainment", "8011": "Health"
    ]

    static func verifiedCategory(in text: String) -> String? {
        extractCode(from: text).code.flatMap { codes[$0] }
    }

    private static let codeField = try! NSRegularExpression(
        pattern: #"(?i)\b(?:MCC|MERCHANT CATEGORY CODE)\s*(?:[:#=-]\s*)?([0-9]{4})(?![\p{L}\p{N}])"#
    )

    static func extractCode(from raw: String) -> (name: String, code: String?) {
        guard raw.localizedCaseInsensitiveContains("MCC") || raw.localizedCaseInsensitiveContains("merchant category code")
        else { return (raw, nil) }
        let fields = codeField.matches(in: raw, range: NSRange(raw.startIndex..., in: raw))
        var name = raw
        var codes = Set<String>()
        for field in fields.reversed() {
            guard let number = Range(field.range(at: 1), in: raw),
                  let range = Range(field.range, in: name) else { continue }
            codes.insert(String(raw[number]))
            name.replaceSubrange(range, with: " ")
        }
        let remaining = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // A merchant-type field does not identify the shop or service provider.
        guard !remaining.isEmpty else { return ("", nil) }
        return (remaining, codes.count > 1 ? "conflict" : codes.first)
    }

    private static let terms: [(String, [String])] = [
        ("Groceries", [
            "grocer", "grocers", "grocery", "groceries", "supermarket", "butcher", "fruit market",
            "fresh produce", "mini mart", "minimart", "asian grocery", "fish market", "fresh market",
            "produce market", "fishmonger", "meat market", "seafood market", "fruit and veg",
            "fruit and vegetables", "wholefoods", "health foods", "food mart", "farmers market",
            "farmers markets", "grocery store", "smallgoods", "small goods", "foodland", "fish shop",
            "butchery", "asian foods", "farm fresh produce", "fruit vegetables", "family grocer",
            "farm produce", "fruit and vegies", "gourmet grocer", "fine foods supermarket",
            "organic produce", "grocery shop", "vegetable market", "produce store", "fruit shops",
            "fruit veg", "asian supermarket", "convenience store", "fresh foods market", "food market",
            "local grocer", "meat and poultry", "frozen foods market", "orchard market"]),
        ("Dining & Takeaway", [
            "restaurant", "sushi", "pizza", "noodles", "ramen", "dumplings", "takeaway", "thai",
            "pizzeria", "tandoori", "dumpling", "chicken shop", "fish chips", "kebab", "kebabs",
            "fried chicken", "hot pot", "steakhouse", "izakaya", "bbq restaurant", "noodle house", "diner",
            "eatery", "burger", "burgers", "bistro", "take away", "hotpot", "bbq chicken",
            "charcoal chicken", "chargrill", "barbecue", "barbeque", "grill house", "seafood grill",
            "grill bar", "food court", "chip shop", "charcoal grill", "fish n chips", "chargrilled",
            "roast chicken", "taqueria", "tacos", "pho", "burritos", "dosa", "curry house", "souvlaki",
            "gourmet burgers", "yakiniku", "malatang", "dim sum", "yum cha", "asian kitchen", "pasta bar",
            "noodle bar", "thai kitchen", "thai food", "fish and chips", "bbq house", "fried rice",
            "schnitzel", "trattoria", "churrasco", "cantina", "doner kebab", "char chicken",
            "chicken restaurant", "chicken takeaway", "chicken grill", "charcoal poultry",
            "chicken and chips", "roast duck", "bbq pork", "asian cuisine", "street food", "fried noodles",
            "seafood restaurant", "korean bbq", "japanese bbq", "hot chicken", "fast food", "rice bowl",
            "seafood takeaway", "chicken bar", "malaysian cuisine", "grill chicken", "lunch bar",
            "wok kitchen", "sushi bar", "rice noodle", "dumpling bar", "takeout", "kebab shop",
            "bar grill", "chicken rice", "bar and grill", "noodle shop", "chicken burgers", "dimsum",
            "broasted chicken", "take out", "take away food", "noodle", "burger bar", "laksa", "gyros",
            "fish and chip", "dumpling house", "banh mi", "bagel shop", "hawker centre", "eat street",
            "hainanese", "take out food", "udon", "pizza shop", "fresh sushi", "poke bowl",
            "pancake house", "sandwich shop", "tapas", "charcoal bbq", "thai restaurant", "buffet",
            "spit roast", "rotisserie", "yakitori", "szechuan", "fish bar", "bbq", "malay kitchen",
            "tex mex", "pancakes", "chicken house", "hot wings", "yumcha", "deli sandwiches",
            "roast meats"]),
        ("Cafes & Drinks", [
            "cafe", "coffee", "bakery", "espresso", "roasters", "bubble tea", "gelato", "patisserie",
            "tea house", "coffeehouse", "cake shop", "tea shop", "milk tea", "tea room", "boba tea",
            "bakehouse", "roastery", "dessert bar", "smoothie bar", "frozen yoghurt", "ice creamery",
            "chai bar", "donut shop", "doughnuts", "juice bar", "bake house", "cake house",
            "french bakery", "tea bar", "tea lounge", "cafe bar", "tea cafe", "savoury pies", "croissants",
            "almond croissant", "donuts", "caffeine", "cakes", "smoothies", "smoothie bowls", "juice shop",
            "matcha tea", "milk bar coffee", "coffee cart", "gelateria", "frozen yogurt", "tearoom",
            "coffee shop", "coffee bar", "tapioca tea", "milkshake bar", "froyo", "churros", "desserts",
            "brown sugar tea", "waffle house", "bakeshop", "bread shop", "coffee roastery", "bubbletea",
            "bagel bar", "cookies", "cheesecake", "artisan bread", "ice cream parlour", "patisseries",
            "bakeries", "bubble drinks"]),
        ("Transport", [
            "parking", "train", "tram", "taxi", "service station", "petrol", "public transport",
            "rail fare", "toll road", "vehicle registration", "petrol station", "motor fuel",
            "motorway toll", "car park", "cabs", "petroleum", "ride share", "rideshare", "tyre service",
            "carpark", "park and ride", "tollway", "tollways", "public transit", "ride hailing",
            "transport fare", "quick fuel", "motor registry", "bus fare", "ferries ticket", "park ride",
            "transport ticketing", "automotive fuel", "meter parking", "fuel station", "filling station",
            "self serve fuel", "autogas", "e toll", "toll payment", "vehicle toll", "taxi service",
            "fuel outlet", "fuel stop", "taxi fare", "transport ticket", "toll collection", "rail tickets",
            "bus tickets", "card top up transport", "hire car fare", "parking fees", "car wash",
            "vehicle inspection", "roadside assistance", "smash repairs", "oil change", "tyre centre",
            "auto repairs", "automotive repair"]),
        ("Health", [
            "pharmacy", "chemist", "dental", "medical centre", "physiotherapy", "optometrist", "pathology",
            "physiotherapist", "health clinic", "chiropractic", "chiropractor", "dental surgery", "physio",
            "dentist", "orthodontist", "medical practice", "podiatry", "optical clinic", "radiology",
            "audiology", "skin clinic", "dental care", "health centre", "hospital", "optometry",
            "general practice", "vaccination", "medical clinic", "dental clinic", "physiotherapy clinic",
            "consulting rooms", "eye care", "medical imaging", "orthopaedics", "specialist clinic",
            "family practice", "psychology clinic", "day surgery", "audiologist", "dental practice",
            "dentistry", "podiatrist", "physiotherapy practice", "paediatric clinic", "pediatric clinic",
            "health services", "doctor surgery", "doctor s surgery", "physio clinic", "speech pathology",
            "family medicine", "day hospital", "clinic fees", "orthodontics", "optometrists", "opticians",
            "hearing clinic", "healthcare centre", "radiography"]),
        ("Travel", [
            "motel", "airlines", "resort", "tourism booking", "travel agency", "serviced apartments",
            "airport shuttle", "flight booking", "hostel", "hotel booking", "airways", "airline",
            "flight centre", "air tickets", "air fare", "airfare", "air fares", "travel", "tourism",
            "travelagent", "cruise line", "dinner cruise", "sightseeing cruise", "cruises", "motel accommodation", "motor lodge",
            "holiday resort", "car rental", "rental cars", "car hire", "tour operator",
            "tourist attraction", "tour tickets", "airport transfer", "ferry tickets", "vacations",
            "tourist pass", "travel services", "hotel reservations", "ferry booking", "overnight stays",
            "tour operators", "holiday rentals", "holiday park", "inn suites", "luggage storage",
            "travel booking", "plane tickets", "resort spa", "rental car", "rental vehicle",
            "airline ticket", "hotel room", "vacation rental", "guesthouse", "accommodation", "homestay",
            "airways tickets", "airline tickets", "rail pass", "hotel reservation", "flight tickets",
            "travel agents", "booking hotel", "airport bus", "hostel accommodation", "air services",
            "frequent flyer", "aviation tours", "travel consultancy", "guided tour", "tourism office",
            "tours and travel", "holiday village", "tourism centre", "travel group", "travel company", "travel agent", "travel centre", "travel service"]),
        ("Education", [
            "tuition", "school fees", "university fees", "enrolment fee", "university tuition",
            "training fees", "course fees", "child care fees", "school enrolment", "kindergarten fees",
            "school tuition", "daycare fees", "course enrolment", "school payments", "school books",
            "day care fees", "university enrolment", "private tuition", "tafe fees", "school uniforms"]),
        ("Insurance", [
            "insurance premium"]),
        ("Utilities", [
            "electricity", "water bill", "internet bill", "energy bill", "broadband", "power bill",
            "gas bill", "phone bill", "water rates"]),
        ("Entertainment", [
            "cinema", "theatre", "aquarium", "theme park", "bowling alley", "cinemas", "movie tickets",
            "film festival", "concert tickets", "zoo tickets", "bowling centre", "theatre tickets",
            "live music", "adventure park", "water park", "escape room", "indoor play", "movie theatre",
            "movie theater", "movie house", "drive in movies", "event tickets", "theatres",
            "movie complex", "tenpin bowling", "live theatre", "picture theatre", "cineplex",
            "cinematheque", "movie pass", "admission tickets", "arts centre", "ticket office cinema",
            "game centre", "amusement park", "aquatic centre", "zoo entry", "children s museum",
            "movie ticket", "concert hall", "theatre company", "comedy club"]),
        ("General Retail", [
            "department store", "homewares", "hardware store", "variety store", "clothing store",
            "shoes outlet", "factory outlet", "bookshop", "book store", "bookstore", "department stores",
            "sports store", "camping store", "gift shop", "op shop", "music store", "stationery store",
            "hardware supplies", "electronic goods", "camping equipment", "retail outlet",
            "discount variety", "office supplies", "furniture store", "clothing outlet", "apparel store"]),
        ("Government & Fees", [
            "council rates", "licence renewal", "council payment", "vehicle licence fee", "passport fee"]),
    ]

    // Index by first word once. Descriptions match whole words or consecutive
    // phrases, never substrings of a person's name or of another service.
    private static let index: [String: [Signal]] = {
        var result = [String: [Signal]]()
        for (category, phrases) in terms {
            for phrase in phrases {
                guard let first = phrase.split(separator: " ").first else { continue }
                result[String(first), default: []].append(Signal(category: category, phrase: " " + phrase + " "))
            }
        }
        return result
    }()

    static let roadSuffixes: Set<String> = ["street", "st", "road", "rd", "lane", "ln", "parade",
                                         "boulevard", "blvd", "drive", "dr", "avenue", "ave", "highway", "hwy"]
    // Card fields occasionally run the shop name and its trade together.
    // Include only unambiguous service endings. Never split short strings or
    // turn a resemblance to a known merchant into that merchant's identity.
    private static let serviceEndings = [
        "supermarket", "groceries", "butchery", "pharmacy", "physiotherapy",
        "airlines", "airways", "airfare", "restaurant", "takeaway", "noodles",
        "cinemas", "cinema", "pizzeria", "bakery"
    ]

    static func classify(_ name: String, kind: String, code: String?, brand: Classification?) -> Classification {
        let codeCategory = code.flatMap { codes[$0] }
        let uncertain = Classification(kind, "Uncategorised", "Multiple possible categories", 0.3,
                                       source: "ambiguous", review: true)
        if code == "conflict" { return uncertain }
        if [" supplies ", " stationery ", " equipment ", " machinery ", " machines ",
            " wholesaler ", " rental equipment "].contains(where: name.contains),
           codeCategory == nil {
            return uncertain
        }
        if name.contains(" insurance "), brand?.category != "Insurance", (name.contains(" travel insurance ") || !name.contains(" insurance premium ")) {
            return uncertain
        }
        if let brand {
            if let codeCategory, brand.category != codeCategory { return uncertain }
            return brand
        }
        if [" gift card ", " voucher ", " air conditioning "].contains(where: name.contains) {
            return uncertain
        }
        let words = name.split(separator: " ").map(String.init)
        var match: Signal?
        for (offset, word) in words.enumerated() {
            let adjacent = words.indices.contains(offset + 1) ? words[offset + 1] : ""
            if roadSuffixes.contains(adjacent) { continue }
            // A two-word street name can start with a trade ("Burger King Street").
            if offset == 0, words.count == 3, roadSuffixes.contains(words[2]) { continue }
            var candidates = index[word] ?? []
            if candidates.isEmpty, word.count >= 10,
               let suffix = serviceEndings.first(where: { word.hasSuffix($0) && word.count >= $0.count + 4 }) {
                candidates = index[suffix] ?? []
            }
            for signal in candidates {
                let compact = !signal.phrase.dropFirst().dropLast().contains(" ")
                // "Travel" can qualify merchandise. Require a specific service
                // phrase unless it is the final word in the business name.
                if signal.phrase == " travel ", !adjacent.isEmpty { continue }
                if !compact && !name.contains(signal.phrase) { continue }
                if !compact && roadSuffixes.contains(where: { name.contains(signal.phrase + $0 + " ") }) { continue }
                if let prior = match, prior.category != signal.category { return uncertain }
                if signal.phrase.count > (match?.phrase.count ?? 0) { match = signal }
            }
        }
        if let code, let codeCategory, !words.isEmpty {
            if let match, match.category != codeCategory { return uncertain }
            return Classification(kind, codeCategory, "Merchant code " + code, 0.93, source: "merchant_code")
        }
        if let match {
            let phrase = match.phrase.trimmingCharacters(in: .whitespaces)
            return Classification(kind, match.category, "Merchant term · " + phrase, 0.8, source: "category_rule")
        }
        return Classification(kind, "Uncategorised", kind == "refund" ? "Check refund" : "Needs review", 0,
                              source: "unmatched", review: true)
    }
}
