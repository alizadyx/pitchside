import XCTest
@testable import PitchsideCore

final class LeagueStatsTests: XCTestCase {
    let keys = ["GK", "SW", "DL", "DC", "DR", "DM", "ML", "MC", "MR", "AML", "AMC", "AMR", "ST", "WBL", "WBR"]

    func meta() -> ExportMeta {
        ExportMeta(scannedAt: nil, gameDate: "2029-07-01", offsetsVersion: nil, offsetsVerified: nil, plugin: nil, scanMs: nil,
                   playerAttrKeys: [], hiddenKeys: [], personalityKeys: [], positionKeys: keys, staffAttrKeys: [], warnings: nil)
    }

    func person(_ id: UInt32, club: String, div: String, pos: String) -> Person {
        var p = Person(id: id, n: "P\(id)", ca: 100, pa: 120)
        p.club = club; p.div = div
        var a = [UInt8](repeating: 1, count: keys.count)
        a[keys.firstIndex(of: pos)!] = 20
        p.pos = a
        return p
    }

    /// 20 strikers in League A scoring 1…20 goals in 1800 minutes, plus 10 in League B.
    func save() -> (SaveStats, [PlayerRow]) {
        var career: [String: Any] = [:]
        var people: [Person] = []
        for i in 1...30 {
            let league = i <= 20 ? "League A" : "League B"
            let club = "Club \(i % 4)\(league.suffix(1))"
            people.append(person(UInt32(i), club: club, div: league, pos: "ST"))
            // starts, subs, minutes, goals, assists, xg, xa, rated, rating, …, shots(10), onTarget(11)
            var line: [Any] = [20, 0, 1800, i <= 20 ? i : 5, 2, Double(i) * 0.8, 1.0, 20, 6.5 + Double(i % 10) / 10, 0, 40, 15]
            line += Array(repeating: 0, count: 30) as [Any]
            career["\(i)"] = [[2028, club, "club"] + line]
        }
        let json: [String: Any] = ["version": 5, "file": "t.fm", "build": "27", "gameDate": "2029-07-01",
                                   "career": career, "current": [:], "matches": [:], "fixtures": []]
        let s = try! SaveStats.load(JSONSerialization.data(withJSONObject: json))
        let rows = RowBuilder.players(people, meta: meta(), reference: Ages.date("2029-07-01")!, shortlist: [], growth: [:], previousIds: nil)
        return (s, rows)
    }

    func testPercentilesWithinLeagueAndGroup() throws {
        let (s, rows) = save()
        let idx = LeagueIndex(rows: rows, stats: s, season: .last, positionKeys: keys)
        XCTAssertEqual(idx.minMinutes, 900)
        XCTAssertEqual(idx.cohort(division: "League A", group: .st).count, 20)
        let top = try XCTUnwrap(idx.rank(20, Metrics.goals))
        let bottom = try XCTUnwrap(idx.rank(1, Metrics.goals))
        XCTAssertGreaterThan(top.percentile, 95)
        XCTAssertLessThan(bottom.percentile, 5)
        XCTAssertEqual(top.cohort, 20)
        // League B is ranked on its own: all 5 goals, so everyone is in the middle
        XCTAssertEqual(try XCTUnwrap(idx.rank(25, Metrics.goals)).percentile, 50, accuracy: 0.01)
        // unrecorded counters (all zero) are hidden
        XCTAssertNil(idx.rank(20, Metrics.keyPasses))
        XCTAssertFalse(idx.profile(20).isEmpty)
        XCTAssertGreaterThan(idx.output(20) ?? 0, idx.output(1) ?? 100)
    }

    func testSimilarAndTeams() throws {
        let (s, rows) = save()
        let idx = LeagueIndex(rows: rows, stats: s, season: .last, positionKeys: keys)
        let sim = idx.similar(10, limit: 3)
        XCTAssertEqual(sim.count, 3)
        XCTAssertFalse(sim.contains { $0.entry.uid == 10 })
        XCTAssertTrue(sim.contains { $0.entry.uid == 9 || $0.entry.uid == 11 })
        let teams = LeagueIndex.teams(in: "League A", rows: rows, stats: s, season: .last)
        XCTAssertEqual(teams.count, 4)
        XCTAssertNotNil(teams.first?.values["goals"])
        XCTAssertEqual(PositionGroup.of(person(1, club: "", div: "", pos: "DC"), keys: keys), .cb)
    }
}
