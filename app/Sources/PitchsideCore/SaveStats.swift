import Foundation

/// Season, career and recent-match stats imported from an FM save (via fmsave; see Resources/SaveReader).
public struct SaveStats: Sendable {
    /// One block of stats: a season at a club, this season so far, or a career total.
    public struct Line: Sendable, Equatable {
        public var starts = 0, subs = 0, minutes = 0, goals = 0, assists = 0
        public var xg = 0.0, xa = 0.0
        public var rated = 0, rating = 0.0
        public var pom = 0, shots = 0, onTarget = 0, passes = 0, passesCompleted = 0
        public var tackles = 0, tacklesWon = 0, interceptions = 0
        public var km = 0.0
        public var yellow = 0, red = 0, cleanSheets = 0
        /// Matches in blocks that record distance (older seasons often have none).
        public var kmApps = 0

        public init() {}

        public var apps: Int { starts + subs }

        /// From the exporter's number list (see `fields` in the JSON).
        init(_ v: ArraySlice<Any>) {
            var it = v.makeIterator()
            func i() -> Int { (it.next() as? NSNumber)?.intValue ?? 0 }
            func d() -> Double { (it.next() as? NSNumber)?.doubleValue ?? 0 }
            starts = i(); subs = i(); minutes = i(); goals = i(); assists = i()
            xg = d(); xa = d(); rated = i(); rating = d(); pom = i(); shots = i(); onTarget = i()
            passes = i(); passesCompleted = i(); tackles = i(); tacklesWon = i(); interceptions = i()
            km = d(); yellow = i(); red = i(); cleanSheets = i()
            kmApps = km > 0 ? starts + subs : 0
        }

        public static func + (a: Line, b: Line) -> Line {
            var o = Line()
            o.starts = a.starts + b.starts; o.subs = a.subs + b.subs; o.minutes = a.minutes + b.minutes
            o.goals = a.goals + b.goals; o.assists = a.assists + b.assists
            o.xg = a.xg + b.xg; o.xa = a.xa + b.xa
            o.rated = a.rated + b.rated
            o.rating = o.rated > 0 ? (a.rating * Double(a.rated) + b.rating * Double(b.rated)) / Double(o.rated) : 0
            o.pom = a.pom + b.pom; o.shots = a.shots + b.shots; o.onTarget = a.onTarget + b.onTarget
            o.passes = a.passes + b.passes; o.passesCompleted = a.passesCompleted + b.passesCompleted
            o.tackles = a.tackles + b.tackles; o.tacklesWon = a.tacklesWon + b.tacklesWon
            o.interceptions = a.interceptions + b.interceptions; o.km = a.km + b.km
            o.yellow = a.yellow + b.yellow; o.red = a.red + b.red; o.cleanSheets = a.cleanSheets + b.cleanSheets
            o.kmApps = a.kmApps + b.kmApps
            return o
        }

        /// The same numbers in the match-stat fields of a person, so the Performance table and notes
        /// can show them like the stats read from memory.
        public func applied(to p: Person) -> Person {
            var x = p
            x.apps = apps; x.gls = goals; x.ast = assists; x.sht = shots; x.sot = onTarget
            x.pas = passes; x.pcm = passesCompleted
            x.xg = (xg * 100).rounded() / 100; x.xa = (xa * 100).rounded() / 100
            // km a match over the matches that record distance, expressed as a total over all matches
            x.dst = km > 0 && kmApps > 0 ? km / Double(kmApps) * Double(apps) : nil
            x.rat = rated > 0 ? (rating * 100).rounded() / 100 : nil
            return x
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

    public let file: String
    public let build: String
    public let gameDate: String?
    public let exportedAt: String?
    public let career: [UInt32: [Season]]
    public let current: [UInt32: (club: String, line: Line)]
    public let matches: [UInt32: [Match]]
    /// The latest season in the save's history (the one just finished, early in a new season).
    public let lastSeasonYear: Int?

    public static let fileName = "save-stats.json"
    public static var url: URL { ScoutFiles.dir.appendingPathComponent(fileName) }

    public static func load(_ data: Data) throws -> SaveStats {
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // Version 1 keyed players by fmsave's own uid, which isn't the id the game uses: import again.
        guard ((j["version"] as? NSNumber)?.intValue ?? 1) >= 2 else { throw CocoaError(.fileReadUnsupportedScheme) }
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
                         lastSeasonYear: lastSeason(gameDate: j["gameDate"] as? String) ?? maxYear)
    }

    /// The season before the one under way on the game date, European calendar: from July a new
    /// season has started, so 1 July 2029 → 2028 (2028/29); March 2029 → 2027 (2027/28).
    static func lastSeason(gameDate: String?) -> Int? {
        guard let g = gameDate, g.count >= 7, let y = Int(g.prefix(4)), let m = Int(g.dropFirst(5).prefix(2)) else { return nil }
        return m >= 7 ? y - 1 : y - 2
    }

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
