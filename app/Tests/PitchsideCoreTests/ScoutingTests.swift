import XCTest
@testable import PitchsideCore

final class ScoutingTests: XCTestCase {
    let keys = ["GK", "SW", "DL", "DC", "DR", "DM", "ML", "MC", "MR", "AML", "AMC", "AMR", "ST", "WBL", "WBR"]

    func row(_ p: Person) -> PlayerRow {
        let meta = ExportMeta(scannedAt: nil, gameDate: "2029-07-01", offsetsVersion: nil, offsetsVerified: nil, plugin: nil, scanMs: nil,
                              playerAttrKeys: [], hiddenKeys: [], personalityKeys: [], positionKeys: keys, staffAttrKeys: [], warnings: nil)
        return RowBuilder.players([p], meta: meta, reference: Ages.date("2029-07-01")!, shortlist: [], growth: [:], previousIds: nil)[0]
    }

    func ctx() -> BidContext {
        var c = BidContext()
        c.gameDate = "2029-07-01"
        c.clubCountry = "England"
        return c
    }

    func testForeignUnder18IsBlockedAtBritishClubs() {
        var p = Person(id: 1, n: "Kid", ca: 90, pa: 160)
        p.nat = "Brazil"; p.dob = "2012-03-04"; p.club = "Santos"
        let s = BidSignals.of(row(p), ctx())
        XCTAssertTrue(s.contains { $0.kind == .blocked && $0.text.contains("4 Mar 2030") })
        XCTAssertEqual(BidSignals.advice(s)?.kind, .blocked)
        var eu = ctx(); eu.clubCountry = "Spain"
        XCTAssertFalse(BidSignals.of(row(p), eu).contains { $0.kind == .blocked })
    }

    func testSecondNationalityAvoidsWorkPermit() {
        var p = Person(id: 2, n: "Dual", ca: 90, pa: 100)
        p.nat = "Jamaica"; p.nat2 = ["England"]; p.dob = "2000-01-01"; p.club = "Kingston"
        let s = BidSignals.of(row(p), ctx())
        XCTAssertTrue(s.contains { $0.text.hasPrefix("Second nationality England") })
        XCTAssertFalse(s.contains { $0.text.hasPrefix("Needs a work permit") })
    }

    func testContractAndListingSignals() {
        var p = Person(id: 3, n: "Ending", ca: 90, pa: 100)
        p.nat = "England"; p.dob = "1998-01-01"; p.club = "Dover"; p.exp = "2029-12-31"; p.lst = true
        var c = ctx()
        c.clauses = [3: [SaveStats.ReleaseClause(kind: "MINIMUM_FEE_RELEASE", fee: 50_000)]]
        p.val = 80_000
        let s = BidSignals.of(row(p), c)
        XCTAssertTrue(s.contains { $0.text.hasPrefix("Contract ends 31 Dec 2029: free then") })
        XCTAssertTrue(s.contains { $0.text == "Transfer listed" })
        XCTAssertTrue(s.contains { $0.text.contains("Release clause") && $0.kind == .opportunity })
        XCTAssertTrue(BidSignals.advice(s)!.text.hasPrefix("Wait and sign him free"))
        var free = p; free.club = nil
        // signals are remembered per context, so a changed player needs a fresh one (the app makes one per scan)
        XCTAssertEqual(BidSignals.advice(BidSignals.of(row(free), ctx()))?.text, "Sign now: no fee")
    }

    func testReadiness() {
        var p = Person(id: 4, n: "Tired", ca: 90, pa: 100)
        p.cond = 72; p.shp = 95
        let f = Readiness.factors(p, recent: [])
        XCTAssertEqual(f.condition, 0.88); XCTAssertEqual(f.sharpness, 1); XCTAssertEqual(f.form, 1)
        let hot = Readiness.factors(Person(id: 5, n: "Hot", ca: 1, pa: 1),
                                    recent: (0..<5).map { _ in SaveStats.Match(date: "2029-06-01", opponent: "X", minutes: 90, goals: 1, assists: 0,
                                                                               rating: 8.0, passes: 0, passesCompleted: 0) })
        XCTAssertEqual(hot.form, 1.048, accuracy: 0.001)
    }
}

final class LeagueAnalysisTests: XCTestCase {
    func testExpectedPoints() {
        XCTAssertEqual(LeagueAnalysis.expectedPoints(1.2, 1.2), LeagueAnalysis.expectedPoints(1.2, 1.2))
        let even = LeagueAnalysis.expectedPoints(1.3, 1.3)
        XCTAssertEqual(even, 1.3, accuracy: 0.15)                     // about a third win, a quarter draw
        XCTAssertGreaterThan(LeagueAnalysis.expectedPoints(2.5, 0.5), 2.3)
        XCTAssertLessThan(LeagueAnalysis.expectedPoints(0.4, 2.0), 0.4)
        XCTAssertEqual(SaveStats.season(of: "2029-03-01"), 2028)
        XCTAssertEqual(SaveStats.season(of: "2029-07-01"), 2029)
    }
}
