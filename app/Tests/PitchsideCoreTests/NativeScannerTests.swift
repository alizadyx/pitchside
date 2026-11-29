import XCTest
@testable import PitchsideCore

/// A tiny fake FM heap: byte regions plus a fixed class census.
final class FakeMemory: MemorySource {
    var regions: [(UInt64, [UInt8])] = []
    var classes: [VTableInfo] = []
    var objects: [UInt64: [UInt64]] = [:]          // vtable -> addresses (of the sub-object)

    func census(engineFilter: String) throws -> Census {
        Census(classes: classes, heapBytes: 1 << 20, unreadBytes: 0, regions: regions.count, ms: 1)
    }
    func find(_ vtables: [UInt64]) throws -> [(address: UInt64, index: Int)] {
        vtables.enumerated().flatMap { i, v in (objects[v] ?? []).map { (address: $0, index: i) } }
    }
    func gather(_ requests: [(address: UInt64, length: Int)]) throws -> [[UInt8]?] {
        requests.map { r in
            for (base, bytes) in regions where r.address >= base && r.address < base + UInt64(bytes.count) {
                let o = Int(r.address - base)
                let n = min(r.length, bytes.count - o)
                return Array(bytes[o..<o + n]) + [UInt8](repeating: 0, count: r.length - n)
            }
            return nil
        }
    }

    // writing helpers
    func put(_ addr: UInt64, _ v: [UInt8]) {
        let i = regions.firstIndex { addr >= $0.0 && addr + UInt64(v.count) <= $0.0 + UInt64($0.1.count) }!
        let o = Int(addr - regions[i].0)
        regions[i].1.replaceSubrange(o..<o + v.count, with: v)
    }
    func u16(_ a: UInt64, _ v: Int) { put(a, [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)]) }
    func u32(_ a: UInt64, _ v: UInt32) { put(a, (0..<4).map { UInt8(v >> (8 * $0) & 0xFF) }) }
    func u64(_ a: UInt64, _ v: UInt64) { put(a, (0..<8).map { UInt8(v >> (8 * $0) & 0xFF) }) }
    func str(_ a: UInt64, _ s: String) { put(a, Array(s.utf8) + [0]) }
}

final class NativeScannerTests: XCTestCase {
    func testFMDates() {
        XCTAssertEqual(FMDate.iso(2028 << 16 | 61), "2028-03-01")
        XCTAssertEqual(FMDate.iso(2027 << 16 | 1), "2027-01-01")
        XCTAssertNil(FMDate.iso(2027 << 16 | 366))
        XCTAssertEqual(FMDate.year(0), 0)
    }

    func testReadsOnePlayerWithNameNationContractAndClub() throws {
        let m = FakeMemory()
        m.regions = [(0x10000, [UInt8](repeating: 0, count: 0x4000))]
        var o = ScanOffsets()
        o.playerTypes = ["P"]; o.playerOffsets = [0x40]; o.staffOffsets = []
        o.objUid = 0x8
        o.player.attributeMap = [("Finishing", 0), ("LeftFoot", 1), ("RightFoot", 2)]
        o.club.teamSquad = 0                                   // no squad lists in this test
        let obj: UInt64 = 0x10000, person = obj + 0x40
        m.classes = [VTableInfo(vtable: 0xAAA0, count: 1, subObject: 0x40, name: "P"),
                     VTableInfo(vtable: 0xBBB0, count: 1, subObject: 0, name: "N2db4TEAME")]
        m.objects = [0xAAA0: [person]]
        // person block
        m.u32(person + 0x8, 4242)
        m.u16(obj + UInt64(o.player.ca), 95); m.u16(obj + UInt64(o.player.pa), 150)
        m.put(obj + UInt64(o.player.attributes), [75, 80, 30])  // ×5 scale: 15, 16, 6
        m.u16(obj + UInt64(o.player.height), 181)
        m.u32(obj + UInt64(o.player.value), 125_000)
        m.u32(obj + UInt64(o.player.askingPrice), .max)
        m.u32(person + UInt64(o.person.dob), 2004 << 16 | 32)
        // nested names: field -> outer -> inner, text at +4
        let outer: UInt64 = 0x11000, inner: UInt64 = 0x11100
        m.u64(person + UInt64(o.person.firstName), outer); m.u64(outer, inner); m.str(inner + 4, "Jamie")
        m.u64(person + UInt64(o.person.secondName), outer + 8); m.u64(outer + 8, inner + 0x40); m.str(inner + 0x44, "Vardy")
        // nation: short name indirect at +0x20
        let nation: UInt64 = 0x12000
        m.u64(person + UInt64(o.person.nation), nation); m.u64(nation + 0x20, 0x12100); m.str(0x12104, "England")
        // contract -> team -> club name, competition name
        let con: UInt64 = 0x13000, team: UInt64 = 0x13400, club: UInt64 = 0x13800, comp: UInt64 = 0x13C00
        m.u64(person + UInt64(o.person.contract), con)
        m.u32(con + UInt64(o.contract.weeklyWage), 2_500)
        m.u32(con + UInt64(o.contract.expiry), 2029 << 16 | 181)
        m.u32(con + UInt64(o.contract.signed), 2027 << 16 | 200)
        m.put(con + UInt64(o.contract.statusFlags), [0b1])
        m.u64(con + UInt64(o.contract.team), team)
        m.u64(team + UInt64(o.club.teamClub), club); m.u64(team + UInt64(o.club.teamCompetition), comp)
        m.u16(team + UInt64(o.club.teamReputation), 3100); m.put(team + UInt64(o.club.teamAgeLimit), [100])
        m.u64(club + UInt64(o.club.clubName), 0x13900); m.str(0x13904, "Horsham")
        m.u64(comp + UInt64(o.club.compName), 0x13D00); m.str(0x13D04, "National League")

        let r = try NativeScanner(memory: m, offsets: o, readerVersion: "test").scan()
        XCTAssertEqual(r.players, 1)
        let p = try XCTUnwrap(r.export.players.first)
        XCTAssertEqual(p.id, 4242)
        XCTAssertEqual(p.n, "Jamie Vardy"); XCTAssertEqual(p.sn, "Vardy")
        XCTAssertEqual(p.ca, 95); XCTAssertEqual(p.pa, 150)
        XCTAssertEqual(p.a, [15, 16, 6]); XCTAssertEqual(p.ft, "L")
        XCTAssertEqual(p.ht, 181); XCTAssertEqual(p.val, 125_000); XCTAssertNil(p.ask)
        XCTAssertEqual(p.dob, "2004-02-01"); XCTAssertEqual(p.nat, "England")
        XCTAssertEqual(p.wage, 2_500); XCTAssertEqual(p.exp, "2029-06-30"); XCTAssertEqual(p.lst, true)
        XCTAssertEqual(p.club, "Horsham"); XCTAssertEqual(p.div, "National League"); XCTAssertEqual(p.trep, 3100)
        XCTAssertEqual(p.tage, 100)
        XCTAssertNil(r.export.meta.gameDate)                   // one signing is not enough to trust
        XCTAssertTrue(r.export.meta.warnings?.contains { $0.contains("Very few players") } ?? false)
    }

    func testFitnessHelpers() {
        XCTAssertEqual(FMDate.adding(2028 << 16 | 50, days: 21), "2028-03-11")
        XCTAssertEqual(DateText.dayMonth("2028-03-11"), "11 Mar")
        var p = Person(id: 1, n: "A", ca: 100, pa: 120)
        p.injr = "2028-03-11"
        XCTAssertEqual(Fitness.daysOut(p, today: "2028-03-01"), 10)
        XCTAssertNil(Fitness.daysOut(p, today: "2028-03-11"))
        XCTAssertFalse(Fitness.isInjured(p, today: nil))
        XCTAssertEqual(Fitness.conditionLevel(93), .good)
        XCTAssertEqual(Fitness.conditionLevel(64), .bad)
    }

    func testPerformanceNotes() {
        let meta = ExportMeta(scannedAt: nil, gameDate: "2028-03-01", offsetsVersion: nil, offsetsVerified: nil, plugin: nil,
                              scanMs: nil, playerAttrKeys: [], hiddenKeys: [], personalityKeys: [], positionKeys: [],
                              staffAttrKeys: [], warnings: nil)
        func person(_ id: UInt32, _ name: String, apps: Int, gls: Int, xg: Double, rat: Double) -> Person {
            var p = Person(id: id, n: name, ca: 100, pa: 100)
            p.apps = apps; p.gls = gls; p.xg = xg; p.rat = rat; p.ast = 0; p.xa = 0.2; p.pas = 100; p.pcm = 85
            return p
        }
        let people = [person(1, "Striker", apps: 10, gls: 8, xg: 4.5, rat: 7.3),
                      person(2, "Wasteful", apps: 10, gls: 1, xg: 4.0, rat: 6.3),
                      person(3, "Sub", apps: 1, gls: 2, xg: 0.2, rat: 8.0)]
        let rows = RowBuilder.players(people, meta: meta, reference: Ages.date("2028-03-01")!, shortlist: [], growth: [:], previousIds: nil)
        let notes = Performance.notes(rows)
        XCTAssertTrue(notes.contains { $0.name == "Striker" && $0.text.hasPrefix("Top scorer") })
        XCTAssertTrue(notes.contains { $0.name == "Striker" && $0.text.hasPrefix("Finishing above") })
        XCTAssertTrue(notes.contains { $0.name == "Wasteful" && $0.text.hasPrefix("Missing chances") })
        XCTAssertTrue(notes.contains { $0.name == "Wasteful" && $0.text.hasPrefix("Struggling") })
        XCTAssertFalse(notes.contains { $0.name == "Sub" })          // one match isn't enough
        var p = Person(id: 9, n: "X", ca: 1, pa: 1); p.pas = 50; p.pcm = 40; p.dst = 33; p.apps = 3
        XCTAssertEqual(Performance.passPct(p), 80)
        XCTAssertEqual(Performance.kmPerMatch(p), 11)
    }

    func testSaveStatsLoad() throws {
        let json = """
        {"version":5,"file":"Test.fm","build":"27","club":"Horsham",
         "fixtures":[["2029-04-23","20:00","H","Buxton","",0,0,true],["2029-04-14","15:00","A","Scunthorpe United","",0,1,true],
                     ["2029-07-14","19:30","A","Poole Town","",null,null,false]],"gameDate":"2029-07-01","exportedAt":"x",
         "career":{"7":[[2027,"Horsham","club",30,4,2800,5,2,3.5,1.2,34,6.9,1,40,15,900,800,30,20,10,300.5,3,0,0],
                        [2028,"Horsham","club",20,0,1800,2,1,1.0,0.5,20,7.1,0,10,4,500,450,10,5,5,200.0,1,0,0],
                        [2028,"Dartford","club",5,1,450,1,0,0.4,0.1,6,6.5,0,3,1,100,80,2,1,1,50.0,0,0,0],
                        [2028,"Horsham","friendly",2,0,180,0,0,0,0,2,6.8,0,0,0,40,35,0,0,0,20.0,0,0,0]]},
         "current":{"7":["Horsham",1,0,90,1,0,0.5,0.1,1,7.5,1,2,1,30,28,1,1,0,10.2,0,0,0]},
         "matches":{"7":[["2029-06-01","Chester",90,1,0,7.5,30,28],["2029-06-08","Aldershot Town",70,0,0,6.4,16,15]]}}
        """
        let s = try SaveStats.load(Data(json.utf8))
        XCTAssertEqual(s.lastSeasonYear, 2028)
        XCTAssertEqual(SaveStats.lastSeason(gameDate: "2029-03-15"), 2027)
        let last = try XCTUnwrap(s.season(7, year: 2028))
        XCTAssertEqual(last.apps, 26)                    // both clubs, friendlies left out
        XCTAssertEqual(last.goals, 3)
        XCTAssertEqual(last.rating, (7.1 * 20 + 6.5 * 6) / 26, accuracy: 0.001)
        XCTAssertEqual(s.careerTotal(7)?.apps, 60)
        XCTAssertEqual(s.current[7]?.line.goals, 1)
        XCTAssertEqual(s.matches[7]?.first?.opponent, "Aldershot Town")   // newest first
        let p = last.applied(to: Person(id: 7, n: "A", ca: 1, pa: 1))
        XCTAssertEqual(p.apps, 26); XCTAssertEqual(p.gls, 3)
        XCTAssertEqual(Performance.kmPerMatch(p)!, 250.0 / 26, accuracy: 0.01)
        XCTAssertThrowsError(try SaveStats.load(Data(#"{"version":4,"career":{}}"#.utf8)))
        // fixtures: next after the game date, results
        XCTAssertEqual(s.nextFixture(after: "2029-07-01")?.opponent, "Poole Town")
        XCTAssertEqual(s.fixtures.first { $0.opponent == "Scunthorpe United" }?.result, "L")
        // rates
        XCTAssertEqual(last.per90(Double(last.goals))!, 3.0 * 90 / 2250, accuracy: 0.0001)
        XCTAssertEqual(last.xgi, 1.4 + 0.6, accuracy: 0.0001)
        XCTAssertNil(SaveStats.Line().per90(1))
    }

    func testRejectsImplausibleAbility() throws {
        let m = FakeMemory()
        m.regions = [(0x10000, [UInt8](repeating: 0, count: 0x1000))]
        var o = ScanOffsets()
        o.playerTypes = ["P"]; o.playerOffsets = [0x40]; o.staffOffsets = []; o.objUid = 0x11C
        m.classes = [VTableInfo(vtable: 0xAAA0, count: 1, subObject: 0x40, name: "P")]
        m.objects = [0xAAA0: [0x10040]]
        m.u32(0x10040 + 0x11C, 7)
        m.u16(0x10000 + UInt64(o.player.ca), 900)
        let r = try NativeScanner(memory: m, offsets: o, readerVersion: "test").scan()
        XCTAssertEqual(r.players, 0)
        XCTAssertTrue(r.diagnostics.contains("ability out of range"))
    }
}
