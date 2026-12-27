import XCTest
@testable import StatementCore

final class UnfamiliarMerchantTests: XCTestCase {
    private func classify(_ raw: String, cents: Int64 = -100) -> TransactionClassifier {
        TransactionClassifier(Transaction(date: "2026-03-14", description: raw, cents: cents, balanceCents: 0))
    }

    func testIssuerAndProcessorVariantsPreserveService() {
        for variant in ["VISA DEBIT PURCHASE - TST*DUNE AIRWAYS AU",
                        "EFTPOS VISA AUD DUNE AIRWAYS 567890 ADELAIDE AU",
                        "Dune Airways", "PayPal *DUNE AIRWAYS", "CARD PURCHASE - DUNE AIRWAYS"] {
            let result = classify(variant)
            XCTAssertEqual(result.decision.category, "Travel")
            XCTAssertEqual(result.ruleKey, "dune airways")
        }
        XCTAssertEqual(classify("VISA DEBIT PURCHASE - ZLR*COLES EXPRESS").decision.category, "Transport")
        XCTAssertEqual(classify("CARD PURCHASE - SQ *RIDGE PATISSERIE").decision.category, "Cafes & Drinks")
        XCTAssertEqual(classify("PAYMENT TO STRANGE ACCOUNT").decision.category, "Uncategorised")
        XCTAssertEqual(classify("EFTPOS VISA AUD BIRDSONG PHYSIO 100011").decision.category, "Health")
    }

    func testConflictingAndOpaqueDescriptionsStayInReview() {
        for text in ["DAYLIGHT ANYTHING", "FOOTBALL CLUB", "AERO AUTO AIR CONDITIONING",
                     "ICE CREAM T-SHIRTS", "MEDIA HOUSE", "PAYPAL *102030", "NORTHSIDE TRAVEL INSURANCE",
                     "COFFEE DENTAL CLINIC", "UPTOWN PTY LTD", "AIRLINE ROAD", "TRAVEL CENTRE ACCOUNT FEE"] {
            let result = classify(text)
            if text.contains("ACCOUNT FEE") {
                XCTAssertEqual(result.decision.category, "Government & Fees")
            } else {
                XCTAssertTrue(result.decision.review, text)
            }
        }
    }

    func testExplicitMerchantCodeIsNotAnAmountOrReference() {
        for (key, expected) in [("5411", "Groceries"), ("5812", "Dining & Takeaway"), ("7523", "Transport"),
                                ("8011", "Health"), ("7832", "Entertainment")] {
            let output = classify("CARD PURCHASE - EVERGREEN GROUP MCC: \(key)").decision
            XCTAssertEqual(output.category, expected)
            XCTAssertEqual(output.source, "merchant_code")
        }
        for text in ["EVERGREEN GROUP REF 5411", "EVERGREEN GROUP 5812", "EVERGREEN GROUP MCC 80116",
                     "EVERGREEN GROUP MCC 5411 MCC 5812", "MCC 5411", "EVERGREEN GROUP MCC: 9999"] {
            XCTAssertTrue(classify(text).decision.review, text)
        }
        XCTAssertTrue(classify("CARD PURCHASE COLES MCC 8011").decision.review)
        XCTAssertEqual(classify("CARD PURCHASE EVERGREEN GROUP MCC:5411", cents: 200).decision.kind, "refund")
        XCTAssertEqual(classify("SALARY MCC: 8011", cents: 200).decision.kind, "income")
        XCTAssertEqual(classify("Transfer to lease RENT MCC: 5411").decision.category, "Housing & Rent")
        XCTAssertEqual(classify("Credit card repayment MCC 5812").decision.category, "Transfers")
    }

    func testIssuerPagesAndOpaqueTerminal() {
        let undecidable = classify("VISA CARD PURCHASE - PAYPAL *123456")
        XCTAssertTrue(undecidable.ruleKey.isEmpty)
        XCTAssertTrue(undecidable.decision.review)
        XCTAssertNotEqual(classify("SQ *West Coast Workshops").ruleKey, classify("SQ *West Coast Workshop Supplies").ruleKey)
    }

    func testConflictAndLocationNeverOverrideSpecificEvidence() {
        for item in ["Pharmacy Road Melbourne", "Rice St Services", "Dentist Highway", "Dinner Cruise Buffet",
                     "PLATINUM TRAVEL BAG", "Holiday Travel Insurance", "Card purchase - HOTEL SUPPLIES",
                     "Unknown Trading MCC: 5812 MCC 5411", "Tap and go MCC 5812X", "CASH DEPOSIT 5812"] {
            XCTAssertTrue(classify(item).decision.review, item)
        }
        XCTAssertEqual(classify("Sushi Train").decision.category, "Dining & Takeaway")
        XCTAssertEqual(classify("SQ *Sprout Supermarket Pharmacy").decision.source, "ambiguous")
        XCTAssertTrue(classify("Woolworths insurance MCC: 5411").decision.review)
        XCTAssertTrue(classify("EFTPOS PAYPAL *759135").ruleKey.isEmpty)
    }

    func testUnseenBusinessesAcrossCategories() {
        for (text,category) in [
            ("BLUE GUM TAKE-AWAY", "Dining & Takeaway"), ("SQ *Dawn's Paediatric Clinic", "Health"),
            ("RISE AIRWAYS LTD", "Travel"), ("PAYPAL *BLUE PENGUIN MOTOR LODGE", "Travel"),
            ("OLD ORCHARD BAKESHOP", "Cafes & Drinks"), ("UNITED FISH AND CHIPS", "Dining & Takeaway"),
            ("GREAT SOUTHERN CAR HIRE", "Travel"), ("CEDAR TRAVEL AGENTS", "Travel"),
            ("Spring Court Asian Minimart", "Groceries"), ("RED HEART FRUIT AND VEG", "Groceries"),
            ("EFTPOS VISA AUD NORTH SHORE NOODLE BAR 997211 NSW AU", "Dining & Takeaway"),
            ("ZLR*RAINDROP GLASS REPAIR", "Uncategorised"),
            ("Southpark Supermarket Stationery", "Uncategorised"),
            ("Lucky Tea Room", "Cafes & Drinks"), ("VISA DR CARD PURCHASE - COLES EXPRESS AU", "Transport"),
            ("MY CITY PARKING METER", "Transport"), ("SQ *West End Tapas", "Dining & Takeaway")
        ] {
            XCTAssertEqual(classify(text).decision.category, category, text)
        }
    }

    func testSavedIdentitySurvivesDescriptorUpgrade() throws {
        let initial = try JSONDecoder().decode(DashboardEdits.self, from: Data(#"""
            {
              "byTransaction": {},
              "futureByMerchant": {},
              "scopedRules": {
                "A/expense/tst west lake": {"category":"Utilities","alreadyImported":["first"]},
                "A/expense/west lake": {"category":"Groceries","alreadyImported":["first"]}
              }
            }
            """#.utf8))
        let record: [String: Any] = ["rule_account":"A", "transaction_id":"next", "direction":"debit",
                                     "kind":"expense", "merchant_key":"west lake", "category":"Uncategorised",
                                     "raw_description":"TST*West Lake"]
        XCTAssertEqual(initial.applying(to: record)["category"] as? String, "Groceries")
        var archive = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(initial)) as? [String: Any])
        archive["scopedRules"] = ["A/expense/tst west lake": ["category":"Utilities","alreadyImported":["first"]]]
        var old = try JSONDecoder().decode(DashboardEdits.self, from: JSONSerialization.data(withJSONObject: archive))
        XCTAssertEqual(old.applying(to: record)["category"] as? String, "Utilities")
        var outside = record
        outside["rule_account"] = "B"
        XCTAssertEqual(old.applying(to: outside)["category"] as? String, "Uncategorised")
        outside["rule_account"] = "A"
        outside["transaction_id"] = "first"
        XCTAssertEqual(old.applying(to: outside)["category"] as? String, "Uncategorised")

        let payload = DashboardPayload(transactions: try JSONSerialization.data(withJSONObject: [record]),
                                       statements: Data(), categories: Data(#"["Uncategorised"]"#.utf8),
                                       netWorth: Data(), generatedAt: Date())
        _ = try old.save("Uncategorised", for: "next", in: payload, allFromMerchant: false, forFuture: true)
        var future = record
        future["transaction_id"] = "later"
        XCTAssertEqual(old.applying(to: future)["category"] as? String, "Uncategorised")
    }

    func testCollapsedBusinessSuffixAndDangerousNeighbours() {
        XCTAssertEqual(classify("SPRINGBOKSUPERMARKET").decision.category, "Groceries")
        XCTAssertEqual(classify("CHARREDNOODLES").decision.category, "Dining & Takeaway")
        XCTAssertEqual(classify("SQ*CAFE ON PIER").decision.category, "Cafes & Drinks")
        for name in ["COFFEE STREET FURNITURE", "DENTAL SUPPLIES", "AIRLINE SERVICES INSURANCE",
                     "TRAVEL ACCESSORIES", "WREN TRAVEL BOTTLES", "TRAVEL KITS", "MR KIM MART", "PAPA COFFEE EQUIPMENT", "BURGER KING STREET",
                     "COFFEE MACHINES", "PATTY CATERING SUPPLIES", "FLIGHT ROAD", "TICKET REFERENCE 7523"] {
            XCTAssertTrue(classify(name).decision.review, name)
        }
    }
}
