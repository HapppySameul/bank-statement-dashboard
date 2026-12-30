import XCTest
@testable import StatementCore

final class ManualLotTests: XCTestCase {
    func testListingAndQuoteValidation() throws {
        XCTAssertEqual(Listing.search("ivv").count, 2)
        let listing = try XCTUnwrap(Listing.search("Global Quality").first)
        let csv = "Fund,Date,NAV,Distribution,Total Fund Return\nQLTY,2025-11-06,35.28348,,100.0000000000"
        XCTAssertEqual(listing.nav(csv,through:"2025-11-07")?.1, Decimal(string:"35.28348"))
        XCTAssertNil(listing.nav(csv,through:"2025-11-05"))
        XCTAssertNil(listing.nav(csv.replacingOccurrences(of:"QLTY",with:"A200"),through:"2025-11-07"))
        XCTAssertNil(listing.nav(csv.replacingOccurrences(of:"35.28348",with:"35x"),through:"2025-11-07"))
        XCTAssertNil(Listing.search("Vanguard").first?.nav(csv,through:"2025-11-07"))
        XCTAssertFalse(Listing(symbol:"TEST",name:"",exchange:"ASX",currency:"AUD").hasFeed)
        XCTAssertFalse(Listing(symbol:"TEST",name:"Betashares fund",exchange:"OTHER",currency:"AUD").hasFeed)
        XCTAssertTrue(Listing(symbol:"TEST",name:"Betashares fund",exchange:"ASX",currency:"AUD").hasFeed)
        XCTAssertEqual(Listing.venue(" arca "), "NYSE ARCA")
    }

    func testManualCoverage() {
        var lot = ManualLot(broker:"IBKR",symbol:"VOO",exchange:"NYSE ARCA",currency:"USD",date:"2025-03-01",units:2,cost:40)
        func other(_ broker: String) -> ManualLot {
            ManualLot(broker:broker,symbol:"VOO",exchange:"NYSE ARCA",currency:"USD",date:"2025-03-01",units:2,cost:50)
        }
        XCTAssertTrue(lot.overlaps(other("Interactive Brokers")))
        XCTAssertFalse(lot.overlaps(other("Another")))
        lot.convert(nil)
        XCTAssertNil(lot.audRate)
        lot.convert(DisplayRates(amount:1,base:"EUR",date:"2025-03-01",rates:["USD":2,"AUD":3]))
        XCTAssertEqual(lot.audRate,1.5)
        for bad in ["0","-.2","1e8","1,00","1xyz"] { XCTAssertNil(ManualLot.number(bad)) }
    }
}
