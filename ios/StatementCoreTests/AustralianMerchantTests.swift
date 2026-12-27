import XCTest
@testable import StatementCore

final class AustralianMerchantTests: XCTestCase {
    private func classify(_ text: String, credit: Bool = false) -> TransactionClassifier {
        TransactionClassifier(Transaction(date: "2026-01-01", description:  text, cents:  credit ? 100 : -100, balanceCents:  0))
    }

    func testIssuerAndProcessorWrappers() {
        let variants = ["VISA DEBIT PURCHASE - SQ *River Thai 123456 Sydney AU",
                        "PAYPAL *RIVER THAI CWA9876", "RIVER THAI VISA Purchase - Card xx1234",
                        "Debit Card Purchase River Thai ABN 51 824 753 556"]
        XCTAssertEqual(Set(variants.map { classify($0).ruleKey }), ["river thai"])
        XCTAssertTrue(variants.allSatisfy { classify($0).decision.category == "Dining & Takeaway" })
        XCTAssertEqual(classify("UBER *ONE").decision.category, "Subscriptions")
        XCTAssertEqual(classify("UBER *EATS").decision.category, "Dining & Takeaway")
        XCTAssertEqual(classify("Uber *TRIP").decision.category, "Transport")
        XCTAssertEqual(classify("Woolworths Insurance").decision.category, "Insurance")
        XCTAssertEqual(classify("Woolworths Everyday Mobile").decision.category, "Utilities")
        XCTAssertEqual(classify("Woolworths Money").decision.category, "Uncategorised")
        XCTAssertEqual(classify("Debit card purchase Chemist Warehouse", credit: true).decision.kind, "refund")
        XCTAssertEqual(classify("EFTPOS ALDI 567890 NSW", credit: true).decision.kind, "refund")
    }

    func testSpecificTermsAndConflictingEvidence() {
        for merchant in ["SQ *West Dumpling House", "Spice Tandoori", "Bay Fish & Chips", "Village Pizzeria"] {
            XCTAssertEqual(classify(merchant).decision.category, "Dining & Takeaway")
        }
        for merchant in ["Park Hotel", "City Airport", "Travel Insurance Premium", "Uber", "Unknown",
                         "Mini Mart Cafe", "PAYPAL", "OPEN MARKET", "Coles Financial Services"] {
            XCTAssertTrue(classify(merchant).decision.review, merchant)
        }
        XCTAssertEqual(classify("City Airport Shuttle").decision.category, "Travel")
        XCTAssertEqual(classify("ACME Tourism Booking").decision.category, "Travel")
        XCTAssertEqual(classify("Linkt Sydney").decision.category, "Transport")
        XCTAssertEqual(classify("card purchase Coles Express").decision.category, "Transport")
        XCTAssertEqual(classify("Cafe Annual Fee refund", credit: true).decision.kind, "refund")
    }
}
