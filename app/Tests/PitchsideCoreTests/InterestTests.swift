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
}
