import XCTest
@testable import PitchsideCore

final class InterestTests: XCTestCase {
    let meta = ExportMeta(scannedAt: nil, gameDate: nil, offsetsVersion: nil, offsetsVerified: nil, plugin: nil,
                          scanMs: nil, playerAttrKeys: SquadTests.attrKeys, hiddenKeys: [],
                          personalityKeys: ["Adaptability", "Ambition", "Loyalty", "Pressure"],
                          positionKeys: SquadTests.posKeys, staffAttrKeys: [], warnings: nil)

    func world() -> [PlayerRow] {
        var t = Factory()
        var people: [Person] = []
        for i in 0..<16 { people.append(t.make("Home \(i)", club: "Home FC", pos: ["MC"], level: 12, rep: 5000)) }
        for i in 0..<16 { people.append(t.make("Giant \(i)", club: "Giant FC", pos: ["MC"], level: 16, rep: 8500)) }
        for i in 0..<16 { people.append(t.make("Small \(i)", club: "Small FC", pos: ["MC"], level: 9, rep: 2000)) }
        people.append(t.make("Peer", club: "Peer FC", pos: ["MC"], level: 12, rep: 5500))
        people.append(t.make("Star", club: nil, pos: ["MC"], level: 18, rep: 9500))
        var listed = t.make("Listed Giant", club: "Giant FC", pos: ["MC"], level: 15, age: 33, rep: 8000)
        listed.lst = true
        people.append(listed)
        return RowBuilder.players(people, meta: meta, reference: Ages.date("2026-07-13")!, shortlist: [],
                                  growth: [:], previousIds: nil)
    }

    func level(_ name: String, _ rows: [PlayerRow], _ m: InterestModel) -> InterestLevel? {
        m.assess(rows.first { $0.name == name }!, joining: "Home FC", season: 2026)?.level
    }

    func testBiggerClubsAndStarsRefuseSmallerOnesAccept() {
        let rows = world()
        let m = InterestModel(rows: rows, meta: meta)
        XCTAssertEqual(m.clubLevel["Home FC"], 5000)
        XCTAssertEqual(level("Small 3", rows, m), .interested)
        XCTAssertEqual(level("Giant 3", rows, m), .unlikely)
        XCTAssertEqual(level("Star", rows, m), .unlikely, "free, but far too famous")
        // An ageing, transfer-listed player from the big club is much more willing than his teammates.
        func score(_ n: String) -> Double { m.assess(rows.first { $0.name == n }!, joining: "Home FC", season: 2026)!.score }
        XCTAssertGreaterThan(score("Listed Giant"), score("Giant 3") + 0.2)
        XCTAssertEqual(level("Peer", rows, m), .persuadable, "a slightly bigger peer club needs persuading")
        XCTAssertNil(level("Home 1", rows, m), "already at the club")
    }

    func testSuggestionsRespectMinimumInterest() {
        let rows = world()
        let m = InterestModel(rows: rows, meta: meta)
        let f = Formation(name: "one", slots: [Slot("CM", "MC", "CM")])
        let report = SquadBuilder.analyse(club: "Home FC", formation: f, rows: rows, meta: meta, season: 2026)
        var c = SigningCriteria()
        c.minGain = 0.1
        c.maxAge = 40
        let all = SquadBuilder.suggestions(for: report.slots[0], report: report, rows: rows, meta: meta, criteria: c,
                                           interest: m, season: 2026)
        XCTAssertTrue(all.contains { $0.row.name == "Giant 1" })
        c.minInterest = .persuadable
        let keen = SquadBuilder.suggestions(for: report.slots[0], report: report, rows: rows, meta: meta, criteria: c,
                                            interest: m, season: 2026)
        XCTAssertFalse(keen.contains { $0.row.name.hasPrefix("Giant ") })
        XCTAssertTrue(keen.allSatisfy { ($0.interest?.level ?? .unlikely) >= .persuadable })
    }

    func testLeagueScopeAndFreeAgents() {
        var t = Factory()
        var people: [Person] = []
        func club(_ name: String, _ div: String, _ nat: String, _ level: UInt8, _ rep: Int) {
            for i in 0..<16 {
                var p = t.make("\(name) \(i)", club: name, pos: ["MC"], level: level, rep: rep)
                p.div = div; p.nat = nat; p.trep = rep
                people.append(p)
            }
        }
        club("Home FC", "National League", "England", 10, 3000)
        club("Rival FC", "National League", "England", 13, 3000)
        club("South FC", "National League South", "England", 13, 1500)
        club("Abroad FC", "Foreign League", "Spain", 13, 1000)
        club("Giant FC", "Premier League", "England", 13, 8000)
        // A youth side of the giant in a weak youth league still counts as the giant's league.
        var kid = t.make("Giant Kid", club: "Giant FC", pos: ["MC"], level: 13, age: 19, rep: 500)
        kid.div = "U21 League"; kid.nat = "England"; kid.trep = 400
        people.append(kid)
        var loanee = t.make("Loanee", club: "South FC", pos: ["MC"], level: 13, rep: 900)
        loanee.own = "Giant FC"; loanee.div = "National League South"; loanee.nat = "England"
        people.append(loanee)
        var free = t.make("Free Man", club: nil, pos: ["MC"], level: 13, rep: 900)
        free.nat = "England"
        people.append(free)
        let rows = RowBuilder.players(people, meta: meta, reference: Ages.date("2026-07-13")!, shortlist: [],
                                      growth: [:], previousIds: nil)
        let m = InterestModel(rows: rows, meta: meta)
        XCTAssertEqual(m.division(ofClub: "Giant FC"), "Premier League")
        XCTAssertEqual(m.leagueCountry["Foreign League"], "Spain")
        let report = SquadBuilder.analyse(club: "Home FC", formation: Formation(name: "one", slots: [Slot("CM", "MC", "CM")]),
                                          rows: rows, meta: meta, season: 2026)
        func names(_ scope: SigningCriteria.LeagueScope, free: Bool = true) -> Set<String> {
            var c = SigningCriteria()
            c.minGain = 0.1; c.maxAge = 40; c.leagues = scope; c.freeAgents = free
            let s = SquadBuilder.suggestions(for: report.slots[0], report: report, rows: rows, meta: meta, criteria: c,
                                             interest: m, season: 2026, limit: 0)
            return Set(s.map { $0.row.name.components(separatedBy: " ").first! })
        }
        XCTAssertEqual(names(.any), ["Rival", "South", "Abroad", "Giant", "Loanee", "Free"])
        XCTAssertEqual(names(.mineOrBelow), ["Rival", "South", "Abroad", "Free"])
        XCTAssertEqual(names(.below), ["South", "Abroad", "Free"])
        XCTAssertEqual(names(.belowHome), ["South", "Free"])
        XCTAssertEqual(names(.belowHome, free: false), ["South"])
    }

    func testFMInterestRoutes() {
        var t = Factory()
        var people: [Person] = []
        func club(_ name: String, _ div: String, _ nat: String, _ level: UInt8, _ rep: Int) {
            for i in 0..<16 {
                var p = t.make("\(name) \(i)", club: name, pos: ["MC"], level: level, rep: rep)
                p.div = div; p.nat = nat; p.trep = rep
                people.append(p)
            }
        }
        // Home starters: level 11 → CA 77.
        club("Home FC", "League Two", "England", 11, 4400)
        club("Rival FC", "League Two", "England", 11, 4400)
        club("Lower FC", "National League", "England", 9, 3500)
        club("Big FC", "League One", "England", 13, 5300)
        club("Giant FC", "Premier League", "England", 13, 8000)
        club("Abroad FC", "Foreign League", "Spain", 9, 1000)
        func add(_ n: String, club: String?, level: UInt8, age: Int, div: String? = nil, nat: String = "England",
                 own: String? = nil) {
            var p = t.make(n, club: club, pos: ["MC"], level: level, age: age, rep: 2000)
            p.div = div; p.nat = nat; p.own = own; p.trep = 100
            people.append(p)
        }
        add("FA weak", club: nil, level: 10, age: 25)                 // CA 70: transfer
        add("FA level", club: nil, level: 11, age: 25)                // CA 77: maybe
        add("FA strong", club: nil, level: 13, age: 25)               // CA 91: no
        add("FA foreign", club: nil, level: 10, age: 25, nat: "Spain") // not from your country: no
        add("Lower weak", club: "Lower FC", level: 10, age: 24, div: "National League")   // maybe
        add("Lower good", club: "Lower FC", level: 12, age: 24, div: "National League")   // too good: no
        add("Big kid", club: "Big FC", level: 12, age: 19, div: "League One")             // loan
        add("Big senior", club: "Big FC", level: 12, age: 27, div: "League One")          // no
        add("Giant kid", club: "Giant FC", level: 12, age: 19, div: "Premier League")     // club too big: no
        add("Out on loan", club: "Lower FC", level: 10, age: 20, div: "National League", own: "Big FC")
        let rows = RowBuilder.players(people, meta: meta, reference: Ages.date("2026-07-13")!, shortlist: [],
                                      growth: [:], previousIds: nil)
        let m = InterestModel(rows: rows, meta: meta)
        let report = SquadBuilder.analyse(club: "Home FC", formation: Formation(name: "one", slots: [Slot("CM", "MC", "CM")]),
                                          rows: rows, meta: meta, season: 2026)
        XCTAssertEqual(FMInterest.startersCA(report), 77)
        func route(_ n: String, loans: Bool) -> FMInterest.Route? {
            FMInterest.route(rows.first { $0.name == n }!, xiCA: 77, myDivision: "League Two", model: m,
                             countryOf: { m.leagueCountry[$0] }, loans: loans)
        }
        XCTAssertEqual(route("FA weak", loans: false), .transfer)
        XCTAssertEqual(route("FA level", loans: false), .maybeTransfer)
        XCTAssertNil(route("FA strong", loans: true))
        XCTAssertNil(route("FA foreign", loans: true))
        XCTAssertEqual(route("Lower weak", loans: false), .maybeTransfer)
        XCTAssertNil(route("Lower good", loans: true))
        XCTAssertNil(route("Big kid", loans: false))
        XCTAssertEqual(route("Big kid", loans: true), .loan)
        XCTAssertNil(route("Big senior", loans: true))
        XCTAssertNil(route("Giant kid", loans: true))
        XCTAssertNil(route("Out on loan", loans: true))
        // The filter in the signings list: transfer or loan finds the loanee, and ignores Willing to join.
        var c = SigningCriteria()
        c.minGain = -20; c.maxAge = 40; c.fmInterest = .transferOrLoan; c.minInterest = .interested
        let s = SquadBuilder.suggestions(for: report.slots[0], report: report, rows: rows, meta: meta, criteria: c,
                                         interest: m, season: 2026, limit: 0)
        XCTAssertEqual(Set(s.map(\.row.name).filter { !$0.hasPrefix("Lower FC") }), ["FA weak", "FA level", "Lower weak", "Big kid"])
        XCTAssertTrue(s.filter { $0.row.name.hasPrefix("Lower FC") }.allSatisfy { $0.fmRoute == .maybeTransfer })
        XCTAssertEqual(s.first { $0.row.name == "Big kid" }?.fmRoute, .loan)
    }
}
