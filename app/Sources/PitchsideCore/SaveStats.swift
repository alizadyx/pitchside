import Foundation

/// Season, career and recent-match stats imported from an FM save (via fmsave; see Resources/SaveReader).
public struct SaveStats: Sendable {
    /// One block of stats: a season at a club, this season so far, or a career total.
    /// Stored as the exporter's number list (see `fields` in the JSON, version 3); named accessors below.
    public struct Line: Sendable, Equatable {
        public static let count = 42
        enum F: Int {
            case starts, subs, minutes, goals, assists, xg, xa, rated, rating, pom, shots, onTarget, passes,
                 passesCompleted, tackles, tacklesWon, interceptions, km, yellow, red, cleanSheets, keyPasses,
                 cccCreated, crosses, crossesCompleted, dribbles, progressivePasses, aerials, headersWon,
                 clearances, blocks, possessionWon, possessionLost, fouls, mistakes, goalsAllowed, savesHeld,
                 savesParried, savesTipped, shotsOnTargetFaced, xgPrevented, npxg
        }
        /// Stored as Float: hundreds of thousands of season lines, half the memory of Double, plenty of precision.
        var v: [Float]
        /// Matches in blocks that record distance (older seasons often have none).
        public var kmApps = 0

        public init() { v = [Float](repeating: 0, count: Self.count) }

        init(_ values: ArraySlice<Any>) {
            v = values.prefix(Self.count).map { ($0 as? NSNumber)?.floatValue ?? 0 }
            if v.count < Self.count { v += [Float](repeating: 0, count: Self.count - v.count) }
            kmApps = v[F.km.rawValue] > 0 ? Int(v[0] + v[1]) : 0
        }

        subscript(_ f: F) -> Double {
            get { Double(v[f.rawValue]) }
            set { v[f.rawValue] = Float(newValue) }
        }
        private func i(_ f: F) -> Int { Int(v[f.rawValue]) }

        public var starts: Int { i(.starts) }
        public var subs: Int { i(.subs) }
        public var apps: Int { starts + subs }
        public var minutes: Int { i(.minutes) }
        public var goals: Int { i(.goals) }
        public var assists: Int { i(.assists) }
        public var xg: Double { self[.xg] }
        public var xa: Double { self[.xa] }
        public var npxg: Double { self[.npxg] }
        public var rated: Int { i(.rated) }
        public var rating: Double { self[.rating] }
        public var pom: Int { i(.pom) }
        public var shots: Int { i(.shots) }
        public var onTarget: Int { i(.onTarget) }
        public var passes: Int { i(.passes) }
        public var passesCompleted: Int { i(.passesCompleted) }
        public var tackles: Int { i(.tackles) }
        public var tacklesWon: Int { i(.tacklesWon) }
        public var interceptions: Int { i(.interceptions) }
        public var km: Double { self[.km] }
        public var yellow: Int { i(.yellow) }
        public var red: Int { i(.red) }
        public var cleanSheets: Int { i(.cleanSheets) }
        public var keyPasses: Int { i(.keyPasses) }
        public var cccCreated: Int { i(.cccCreated) }
        public var crosses: Int { i(.crosses) }
        public var crossesCompleted: Int { i(.crossesCompleted) }
        public var dribbles: Int { i(.dribbles) }
        public var progressivePasses: Int { i(.progressivePasses) }
        public var aerials: Int { i(.aerials) }
        public var headersWon: Int { i(.headersWon) }
        public var clearances: Int { i(.clearances) }
        public var blocks: Int { i(.blocks) }
        public var possessionWon: Int { i(.possessionWon) }
        public var possessionLost: Int { i(.possessionLost) }
        public var fouls: Int { i(.fouls) }
        public var mistakes: Int { i(.mistakes) }
        public var goalsAllowed: Int { i(.goalsAllowed) }
        public var saves: Int { i(.savesHeld) + i(.savesParried) + i(.savesTipped) }
        public var shotsOnTargetFaced: Int { i(.shotsOnTargetFaced) }
        public var xgPrevented: Double { self[.xgPrevented] }

        // Rates. Per 90 needs minutes; nil when there are none (stats read from memory have no minutes).
        public func per90(_ x: Double) -> Double? { minutes > 0 ? x * 90 / Double(minutes) : nil }
        public func pct(_ a: Int, _ b: Int) -> Double? { b > 0 ? Double(a) / Double(b) * 100 : nil }
        public var xgi: Double { xg + xa }
        public var goalsMinusXg: Double { Double(goals) - xg }
        public var minutesPerGoal: Double? { goals > 0 && minutes > 0 ? Double(minutes) / Double(goals) : nil }
        public var shotAccuracy: Double? { pct(onTarget, shots) }
        public var conversion: Double? { pct(goals, shots) }
        public var passPct: Double? { pct(passesCompleted, passes) }
        public var crossPct: Double? { pct(crossesCompleted, crosses) }
        public var tacklePct: Double? { pct(tacklesWon, tackles) }
        public var headerPct: Double? { pct(headersWon, aerials) }
        public var savePct: Double? { pct(saves, shotsOnTargetFaced) }
        public var kmPerMatch: Double? { kmApps > 0 && km > 0 ? km / Double(kmApps) : nil }

        public static func + (a: Line, b: Line) -> Line {
            var o = Line()
            for k in 0..<count { o.v[k] = a.v[k] + b.v[k] }   // Float sums: fine at these sizes
            let rated = a.rated + b.rated
            o[.rating] = rated > 0 ? (a.rating * Double(a.rated) + b.rating * Double(b.rated)) / Double(rated) : 0
            o.kmApps = a.kmApps + b.kmApps
            return o
        }

        /// Stats read from memory (no minutes or the extra counters).
        public static func from(_ p: Person) -> Line {
            var o = Line()
            guard let apps = p.apps else { return o }
            o[.starts] = Double(apps); o[.goals] = Double(p.gls ?? 0); o[.assists] = Double(p.ast ?? 0)
            o[.xg] = p.xg ?? 0; o[.xa] = p.xa ?? 0; o[.shots] = Double(p.sht ?? 0); o[.onTarget] = Double(p.sot ?? 0)
            o[.passes] = Double(p.pas ?? 0); o[.passesCompleted] = Double(p.pcm ?? 0)
            if let r = p.rat { o[.rated] = Double(apps); o[.rating] = r }
            if let d = p.dst, d > 0 { o[.km] = d; o.kmApps = apps }
            return o
        }

        /// The same numbers in the match-stat fields of a person (notes and profile use them).
        public func applied(to p: Person) -> Person {
            var x = p
            x.apps = apps; x.gls = goals; x.ast = assists; x.sht = shots; x.sot = onTarget
            x.pas = passes; x.pcm = passesCompleted
            x.xg = (xg * 100).rounded() / 100; x.xa = (xa * 100).rounded() / 100
            x.dst = kmPerMatch.map { $0 * Double(apps) }
            x.rat = rated > 0 ? (rating * 100).rounded() / 100 : nil
            return x
        }
    }

    /// One of your club's first-team fixtures.
    public struct Fixture: Sendable, Identifiable {
        public var id: String { "\(date)-\(opponent)" }
        public let date: String
        public let time: String?
        public let home: Bool
        public let opponent: String
        public let competition: String
        public let goalsFor: Int?, goalsAgainst: Int?
        public let played: Bool

        /// "W", "D" or "L" for a played match.
        public var result: String? {
            guard played, let f = goalsFor, let a = goalsAgainst else { return nil }
            return f > a ? "W" : f == a ? "D" : "L"
        }
    }

    public struct Season: Sendable, Identifiable {
        public var id: String { "\(year)-\(club)-\(group)" }
        public let year: Int          // the season's first year: 2028 = 2028/29
        public let club: String
        public let group: String      // "club" (league, cups, continental), "friendly", "intl"
        public let line: Line

        public var label: String { String(format: "%d/%02d", year, (year + 1) % 100) }
    }

    public struct Match: Sendable, Identifiable {
        public var id: String { "\(date ?? "")-\(opponent)-\(minutes)" }
        public let date: String?
        public let opponent: String
        public let minutes: Int, goals: Int, assists: Int
        public let rating: Double
        public let passes: Int, passesCompleted: Int
    }

    /// A team's numbers in one match.
    public struct TeamMatch: Sendable {
        public let shots, onTarget: Int
        public let xg: Double
        public let possession, passes, passesCompleted, chances, corners, fouls, yellow, red, tackles, tacklesWon,
                   crosses, crossesCompleted: Int
        public let km: Double
        public let outsideBox: Int

        init?(_ a: Any?) {
            guard let v = a as? [Any], v.count >= 16 else { return nil }
            func i(_ k: Int) -> Int { (v[k] as? NSNumber)?.intValue ?? 0 }
            func d(_ k: Int) -> Double { (v[k] as? NSNumber)?.doubleValue ?? 0 }
            shots = i(0); onTarget = i(1); xg = d(2); possession = i(3); passes = i(4); passesCompleted = i(5)
            chances = i(6); corners = i(7); fouls = i(8); yellow = i(9); red = i(10); tackles = i(11); tacklesWon = i(12)
            crosses = i(13); crossesCompleted = i(14); km = d(15); outsideBox = v.count > 16 ? i(16) : 0
        }
    }

    /// Both teams' numbers in one of your first team's matches.
    public struct Report: Sendable, Identifiable {
        public var id: String { "\(date)-\(opponent)" }
        public let date: String
        public let home: Bool
        public let opponent: String
        public let us: TeamMatch
        public let them: TeamMatch?
    }

    /// A recent result of some club, for opponents' form.
    public struct Result: Sendable, Identifiable {
        public var id: String { "\(date)-\(opponent)" }
        public let date: String
        public let home: Bool
        public let opponent: String
        public let goalsFor: Int, goalsAgainst: Int
        public var letter: String { goalsFor > goalsAgainst ? "W" : goalsFor == goalsAgainst ? "D" : "L" }
    }

    /// One first team's numbers and score in one match (every club, for league analysis).
    public struct ClubMatch: Sendable {
        public let date: String
        public let competition: Int
        public let club: Int
        public let opponent: Int
        public let home: Bool
        public let goalsFor: Int, goalsAgainst: Int
        public let line: TeamMatch
        /// The season it belongs to (European calendar: from July).
        public var season: Int { SaveStats.season(of: date) }
    }

    /// One first-team result (complete, unlike the team stats).
    public struct Score: Sendable {
        public let date: String
        public let competition: Int
        public let home: Int, away: Int
        public let homeGoals: Int, awayGoals: Int
        public var season: Int { SaveStats.season(of: date) }
    }

    public static func season(of date: String) -> Int {
        let y = Int(date.prefix(4)) ?? 0, m = Int(date.dropFirst(5).prefix(2)) ?? 1
        return m >= 7 ? y : y - 1
    }

    public struct PersonIDs: Sendable {
        public let nation: Int?
        public let second: [Int]
        public let club: Int?
    }

    public struct ClubInfo: Sendable {
        public let name: String
        public let nation: Int?
        public let competition: Int?
        public let reputation: Int
    }

    /// A release clause: the fee that lets a club talk to the player.
    public struct ReleaseClause: Sendable {
        public let kind: String
        public let fee: Int
        public var label: String {
            switch kind {
            case "MINIMUM_FEE_RELEASE_FOREIGN": "Release clause (foreign clubs)"
            case "MINIMUM_FEE_RELEASE_DOMESTIC": "Release clause (clubs in his country)"
            case "MINIMUM_FEE_RELEASE_DOMESTIC_HIGHER_DIVISION": "Release clause (higher-division clubs)"
            default: "Release clause"
            }
        }
    }

    public let file: String
    public let build: String
    public let gameDate: String?
    public let exportedAt: String?
    public let career: [UInt32: [Season]]
    public let current: [UInt32: (club: String, line: Line)]
    public let matches: [UInt32: [Match]]
    public let club: String?
    public let clubUid: Int?
    public let people: [UInt32: PersonIDs]
    public let clubs: [Int: ClubInfo]
    public let clauses: [UInt32: [ReleaseClause]]
    public let reports: [Report]
    public let form: [String: [Result]]
    public let clubMatches: [ClubMatch]
    public let scores: [Score]
    public let fixtures: [Fixture]
    /// The latest season in the save's history (the one just finished, early in a new season).
    public let lastSeasonYear: Int?

    public static let fileName = "save-stats.json"
    public static var url: URL { ScoutFiles.dir.appendingPathComponent(fileName) }

    public static func load(_ data: Data) throws -> SaveStats {
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // Version 1 keyed players by fmsave's own uid, which isn't the id the game uses: import again.
        // Version 5 adds every club's matches and results: older imports are read again.
        guard ((j["version"] as? NSNumber)?.intValue ?? 1) >= 5 else { throw CocoaError(.fileReadUnsupportedScheme) }
        func num(_ a: Any?) -> Int? { (a as? NSNumber)?.intValue }
        var people: [UInt32: PersonIDs] = [:]
        for (k, v) in j["people"] as? [String: [Any]] ?? [:] {
            guard let uid = UInt32(k), v.count >= 3 else { continue }
            people[uid] = PersonIDs(nation: num(v[0]), second: (v[1] as? [NSNumber] ?? []).map(\.intValue), club: num(v[2]))
        }
        var clubs: [Int: ClubInfo] = [:]
        for (k, v) in j["clubs"] as? [String: [Any]] ?? [:] {
            guard let id = Int(k), v.count >= 4 else { continue }
            clubs[id] = ClubInfo(name: v[0] as? String ?? "", nation: num(v[1]), competition: num(v[2]), reputation: num(v[3]) ?? 0)
        }
        var clauses: [UInt32: [ReleaseClause]] = [:]
        for (k, v) in j["clauses"] as? [String: [[Any]]] ?? [:] {
            guard let uid = UInt32(k) else { continue }
            clauses[uid] = v.compactMap { c in
                guard c.count >= 2, let kind = c[0] as? String, let fee = num(c[1]) else { return nil }
                return ReleaseClause(kind: kind, fee: fee)
            }
        }
        let reports: [Report] = (j["reports"] as? [[Any]] ?? []).compactMap { r in
            guard r.count >= 5, let d = r[0] as? String, let us = TeamMatch(r[3]) else { return nil }
            return Report(date: d, home: (r[1] as? NSNumber)?.boolValue ?? false, opponent: r[2] as? String ?? "",
                          us: us, them: TeamMatch(r[4]))
        }
        let clubMatches: [ClubMatch] = (j["leagueMatches"] as? [[Any]] ?? []).compactMap { r in
            guard r.count >= 8, let d = r[0] as? String, let comp = num(r[1]), let c = num(r[2]), let o = num(r[3]),
                  let line = TeamMatch(r[7]) else { return nil }
            return ClubMatch(date: d, competition: comp, club: c, opponent: o, home: (r[4] as? NSNumber)?.boolValue ?? false,
                             goalsFor: num(r[5]) ?? 0, goalsAgainst: num(r[6]) ?? 0, line: line)
        }
        let scores: [Score] = (j["results"] as? [[Any]] ?? []).compactMap { r in
            guard r.count >= 6, let d = r[0] as? String, let comp = num(r[1]), let h = num(r[2]), let a = num(r[3]) else { return nil }
            return Score(date: d, competition: comp, home: h, away: a, homeGoals: num(r[4]) ?? 0, awayGoals: num(r[5]) ?? 0)
        }
        var form: [String: [Result]] = [:]
        for (k, v) in j["form"] as? [String: [[Any]]] ?? [:] {
            form[k] = v.compactMap { r in
                guard r.count >= 5, let d = r[0] as? String else { return nil }
                return Result(date: d, home: (r[1] as? String) == "H", opponent: r[2] as? String ?? "",
                              goalsFor: num(r[3]) ?? 0, goalsAgainst: num(r[4]) ?? 0)
            }
        }
        var career: [UInt32: [Season]] = [:]
        var maxYear: Int?
        for (k, v) in j["career"] as? [String: [[Any]]] ?? [:] {
            guard let uid = UInt32(k) else { continue }
            career[uid] = v.compactMap { r in
                guard r.count >= 4, let y = (r[0] as? NSNumber)?.intValue else { return nil }
                if y > (maxYear ?? 0) { maxYear = y }
                return Season(year: y, club: r[1] as? String ?? "", group: r[2] as? String ?? "club", line: Line(r[3...]))
            }
        }
        var current: [UInt32: (club: String, line: Line)] = [:]
        for (k, v) in j["current"] as? [String: [Any]] ?? [:] {
            guard let uid = UInt32(k), v.count >= 2 else { continue }
            current[uid] = (v[0] as? String ?? "", Line(v[1...]))
        }
        var matches: [UInt32: [Match]] = [:]
        for (k, v) in j["matches"] as? [String: [[Any]]] ?? [:] {
            guard let uid = UInt32(k) else { continue }
            matches[uid] = v.compactMap { m in
                guard m.count >= 8 else { return nil }
                func n(_ i: Int) -> NSNumber? { m[i] as? NSNumber }
                return Match(date: m[0] as? String, opponent: m[1] as? String ?? "", minutes: n(2)?.intValue ?? 0,
                             goals: n(3)?.intValue ?? 0, assists: n(4)?.intValue ?? 0, rating: n(5)?.doubleValue ?? 0,
                             passes: n(6)?.intValue ?? 0, passesCompleted: n(7)?.intValue ?? 0)
            }
            .sorted { ($0.date ?? "") > ($1.date ?? "") }
        }
        return SaveStats(file: j["file"] as? String ?? "", build: j["build"] as? String ?? "",
                         gameDate: j["gameDate"] as? String, exportedAt: j["exportedAt"] as? String,
                         career: career, current: current, matches: matches,
                         club: j["club"] as? String,
                         clubUid: num(j["clubUid"]), people: people, clubs: clubs, clauses: clauses, reports: reports, form: form,
                         clubMatches: clubMatches, scores: scores,
                         fixtures: (j["fixtures"] as? [[Any]] ?? []).compactMap { f in
                             guard f.count >= 8, let d = f[0] as? String else { return nil }
                             return Fixture(date: d, time: f[1] as? String, home: (f[2] as? String) == "H",
                                            opponent: f[3] as? String ?? "", competition: f[4] as? String ?? "",
                                            goalsFor: (f[5] as? NSNumber)?.intValue, goalsAgainst: (f[6] as? NSNumber)?.intValue,
                                            played: (f[7] as? NSNumber)?.boolValue ?? false)
                         },
                         lastSeasonYear: lastSeason(gameDate: j["gameDate"] as? String) ?? maxYear)
    }

    /// The season before the one under way on the game date, European calendar: from July a new
    /// season has started, so 1 July 2029 → 2028 (2028/29); March 2029 → 2027 (2027/28).
    static func lastSeason(gameDate: String?) -> Int? {
        guard let g = gameDate, g.count >= 7, let y = Int(g.prefix(4)), let m = Int(g.dropFirst(5).prefix(2)) else { return nil }
        return m >= 7 ? y - 1 : y - 2
    }

    /// The first unplayed fixture on or after `date` (yyyy-MM-dd).
    public func nextFixture(after date: String?) -> Fixture? {
        fixtures.first { !$0.played && $0.date >= (date ?? gameDate ?? "") }
    }

    /// The latest played fixtures, newest last.
    public func recentResults(_ n: Int) -> [Fixture] { Array(fixtures.filter { $0.result != nil }.suffix(n)) }

    /// Competitive club football in one season, summed over clubs (a player who moved mid-season).
    public func season(_ uid: UInt32, year: Int) -> Line? {
        let rows = (career[uid] ?? []).filter { $0.year == year && $0.group == "club" }
        return rows.isEmpty ? nil : rows.dropFirst().reduce(rows[0].line) { $0 + $1.line }
    }

    /// Competitive club football over a whole career.
    public func careerTotal(_ uid: UInt32) -> Line? {
        let rows = (career[uid] ?? []).filter { $0.group == "club" }
        return rows.isEmpty ? nil : rows.dropFirst().reduce(rows[0].line) { $0 + $1.line }
    }
}
