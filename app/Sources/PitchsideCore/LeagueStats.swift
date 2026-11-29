import Foundation

/// Six position groups for comparing players' stats like for like.
public enum PositionGroup: String, CaseIterable, Identifiable, Sendable {
    case gk = "Goalkeepers", cb = "Centre-backs", fb = "Full-backs", cm = "Central midfielders",
         am = "Wingers & attacking mids", st = "Strikers"
    public var id: String { rawValue }

    /// The group of a player's best position (highest familiarity; ties go to the more defensive one).
    public static func of(_ p: Person, keys: [String]) -> PositionGroup? {
        guard let pos = p.pos, !pos.isEmpty else { return nil }
        var best: (Int, String)?
        for (i, k) in keys.enumerated() where i < pos.count {
            let v = Int(pos[i])
            if v >= 15, v > (best?.0 ?? 0) { best = (v, k) }
        }
        switch best?.1 {
        case "GK": return .gk
        case "SW", "DC": return .cb
        case "DL", "DR", "WBL", "WBR": return .fb
        case "DM", "MC": return .cm
        case "ML", "MR", "AML", "AMR", "AMC": return .am
        case "ST": return .st
        default: return nil
        }
    }
}

/// One stat that can be ranked: how to read it from a season's numbers and which way is better.
public struct Metric: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let digits: Int
    public let percent: Bool
    public let higherIsBetter: Bool
    /// A counter that lower leagues sometimes don't record: if most of a cohort has 0, it's hidden.
    public let counter: Bool
    let read: @Sendable (SaveStats.Line) -> Double?

    public func value(_ l: SaveStats.Line) -> Double? { read(l) }

    public func format(_ v: Double) -> String {
        percent ? "\(Int(v.rounded()))%" : String(format: "%.\(digits)f", v)
    }
}

public enum Metrics {
    static func p90(_ id: String, _ title: String, _ digits: Int = 2, higher: Bool = true, counter: Bool = true,
                    _ x: @escaping @Sendable (SaveStats.Line) -> Double) -> Metric {
        Metric(id: id, title: title, digits: digits, percent: false, higherIsBetter: higher, counter: counter) { $0.per90(x($0)) }
    }
    static func pct(_ id: String, _ title: String, higher: Bool = true,
                    _ x: @escaping @Sendable (SaveStats.Line) -> Double?) -> Metric {
        Metric(id: id, title: title, digits: 0, percent: true, higherIsBetter: higher, counter: false, read: x)
    }

    public static let goals = p90("g90", "Goals /90", counter: false) { Double($0.goals) }
    public static let xg = p90("xg90", "xG /90", counter: false) { $0.xg }
    public static let shots = p90("sh90", "Shots /90", 1) { Double($0.shots) }
    public static let shotAcc = pct("shacc", "Shots on target") { $0.shotAccuracy }
    public static let conversion = pct("conv", "Conversion") { $0.conversion }
    public static let assists = p90("a90", "Assists /90", counter: false) { Double($0.assists) }
    public static let xa = p90("xa90", "xA /90", counter: false) { $0.xa }
    public static let xgi = p90("xgi90", "xG+xA /90", counter: false) { $0.xgi }
    public static let keyPasses = p90("kp90", "Key passes /90", 1) { Double($0.keyPasses) }
    public static let chances = p90("ccc90", "Chances created /90") { Double($0.cccCreated) }
    public static let crossPct = pct("cross", "Cross completion") { $0.crosses >= 10 ? $0.crossPct : nil }
    public static let dribbles = p90("dr90", "Dribbles /90", 1) { Double($0.dribbles) }
    public static let passPct = pct("pass", "Pass completion") { $0.passPct }
    public static let progressive = p90("pp90", "Progressive passes /90", 1) { Double($0.progressivePasses) }
    public static let tackles = p90("tk90", "Tackles won /90", 1) { Double($0.tacklesWon) }
    public static let tacklePct = pct("tkpct", "Tackles won %") { $0.tackles >= 10 ? $0.tacklePct : nil }
    public static let interceptions = p90("int90", "Interceptions /90", 1) { Double($0.interceptions) }
    public static let headers = p90("hw90", "Headers won /90", 1) { Double($0.headersWon) }
    public static let headerPct = pct("hwpct", "Headers won %") { $0.aerials >= 10 ? $0.headerPct : nil }
    public static let clearances = p90("clr90", "Clearances /90", 1) { Double($0.clearances) }
    public static let blocks = p90("blk90", "Blocks /90", 1) { Double($0.blocks) }
    public static let ballWon = p90("won90", "Ball won /90", 1) { Double($0.possessionWon) }
    public static let rating = Metric(id: "rating", title: "Average rating", digits: 2, percent: false, higherIsBetter: true,
                                      counter: false) { $0.rated > 0 ? $0.rating : nil }
    public static let savePct = pct("save", "Save %") { $0.shotsOnTargetFaced >= 10 ? $0.savePct : nil }
    public static let conceded = p90("con90", "Conceded /90", higher: false, counter: false) { Double($0.goalsAllowed) }
    public static let xgPrevented = p90("xgp90", "xG prevented /90", counter: false) { $0.xgPrevented }
    public static let cleanSheets = pct("cs", "Clean sheet %") { $0.apps > 0 ? Double($0.cleanSheets) / Double($0.apps) * 100 : nil }

    public static let all: [Metric] = [goals, xg, shots, shotAcc, conversion, assists, xa, xgi, keyPasses, chances, crossPct,
                                       dribbles, passPct, progressive, tackles, tacklePct, interceptions, headers, headerPct,
                                       clearances, blocks, ballWon, rating, savePct, conceded, xgPrevented, cleanSheets]

    /// The stats that matter for a position group, in display order.
    public static func forGroup(_ g: PositionGroup) -> [Metric] {
        switch g {
        case .gk: [savePct, xgPrevented, conceded, cleanSheets, passPct, rating]
        case .cb: [tackles, tacklePct, interceptions, headers, headerPct, clearances, blocks, passPct, rating]
        case .fb: [tackles, interceptions, crossPct, keyPasses, xa, dribbles, passPct, rating]
        case .cm: [tackles, interceptions, ballWon, passPct, progressive, keyPasses, xgi, rating]
        case .am: [goals, xg, assists, xa, keyPasses, dribbles, crossPct, rating]
        case .st: [goals, xg, shots, shotAcc, conversion, xa, headers, rating]
        }
    }
}

/// Every player's season stats with his league and position group, for percentiles, team comparisons
/// and similar-player searches. Leagues are players' current divisions (from the scan).
public final class LeagueIndex: @unchecked Sendable {
    public enum Season: String, Sendable { case current = "This season", last = "Last season", previous = "Season before" }

    public struct Entry: Sendable, Identifiable {
        public var id: UInt32 { uid }
        public let uid: UInt32
        public let name: String
        public let club: String
        public let division: String
        public let group: PositionGroup
        public let line: SaveStats.Line
        public let ca: Int
        public let teamRep: Int
    }

    public struct Rank: Sendable, Identifiable {
        public var id: String { metric.id }
        public let metric: Metric
        public let value: Double
        public let percentile: Double     // 0…100, higher = better (flipped for lower-is-better stats)
        public let cohort: Int
    }

    public let season: Season
    public let minMinutes: Int
    public let entries: [Entry]
    public let byUid: [UInt32: Entry]
    /// Players with enough minutes, by "division|group".
    let cohorts: [String: [Entry]]
    private var sortedCache: [String: (values: [Double], missing: Double)] = [:]
    private var outputCache: [UInt32: Double]?
    private let lock = NSLock()

    public init(rows: [PlayerRow], stats: SaveStats, season: Season, positionKeys: [String], minMinutes: Int? = nil) {
        self.season = season
        let lastYear = stats.lastSeasonYear
        var list: [Entry] = []
        list.reserveCapacity(rows.count / 4)
        for r in rows {
            let line: SaveStats.Line?
            switch season {
            case .current: line = stats.current[r.id]?.line
            case .last: line = lastYear.flatMap { stats.season(r.id, year: $0) }
            case .previous: line = lastYear.flatMap { stats.season(r.id, year: $0 - 1) }
            }
            guard let line, line.minutes > 0, let g = PositionGroup.of(r.person, keys: positionKeys) else { continue }
            list.append(Entry(uid: r.id, name: r.name, club: r.club, division: r.division, group: g, line: line,
                              ca: r.ca, teamRep: r.person.trep ?? 0))
        }
        entries = list
        byUid = Dictionary(list.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        // Early in a season nobody has 900 minutes: use half the median of the regulars instead.
        let wanted = minMinutes ?? (season == .current ? Self.earlyThreshold(list) : 900)
        self.minMinutes = wanted
        cohorts = Dictionary(grouping: list.filter { $0.line.minutes >= wanted && !$0.division.isEmpty }) {
            "\($0.division)|\($0.group.rawValue)"
        }
    }

    static func earlyThreshold(_ list: [Entry]) -> Int {
        let m = list.map(\.line.minutes).sorted()
        guard !m.isEmpty else { return 900 }
        return min(900, max(90, m[m.count * 3 / 4] / 2))
    }

    public func cohort(division: String, group: PositionGroup) -> [Entry] { cohorts["\(division)|\(group.rawValue)"] ?? [] }

    /// Sorted values of a metric in a cohort, and the share with no value or a zero counter.
    private func sorted(_ key: String, _ m: Metric) -> (values: [Double], missing: Double) {
        let k = key + "#" + m.id
        lock.lock(); defer { lock.unlock() }
        if let c = sortedCache[k] { return c }
        let list = cohorts[key] ?? []
        let vals = list.compactMap { m.value($0.line) }
        let empty = list.count - vals.count + (m.counter ? vals.filter { $0 == 0 }.count : 0)
        let r = (vals.sorted(), list.isEmpty ? 1 : Double(empty) / Double(list.count))
        sortedCache[k] = r
        return r
    }

    /// Where a player stands in his league and position group for one stat; nil when he has no value,
    /// the cohort is tiny, or the league mostly doesn't record it.
    public func rank(_ uid: UInt32, _ m: Metric) -> Rank? {
        guard let e = byUid[uid], let v = m.value(e.line) else { return nil }
        let key = "\(e.division)|\(e.group.rawValue)"
        let (vals, missing) = sorted(key, m)
        guard vals.count >= 8, missing < 0.6 else { return nil }
        var lo = 0, hi = vals.count
        while lo < hi { let mid = (lo + hi) / 2; if vals[mid] < v { lo = mid + 1 } else { hi = mid } }
        var eq = lo
        while eq < vals.count && vals[eq] == v { eq += 1 }
        var p = (Double(lo) + Double(eq - lo) / 2) / Double(vals.count) * 100
        if !m.higherIsBetter { p = 100 - p }
        return Rank(metric: m, value: v, percentile: p, cohort: vals.count)
    }

    /// The player's group stats ranked in his league.
    public func profile(_ uid: UInt32) -> [Rank] {
        guard let e = byUid[uid] else { return [] }
        return Metrics.forGroup(e.group).compactMap { rank(uid, $0) }
    }

    /// Output score: the average percentile of his group's stats (rating left out), for players with
    /// enough minutes. 50 is a typical player in his league and position.
    public func output(_ uid: UInt32) -> Double? {
        lock.lock()
        if let c = outputCache { lock.unlock(); return c[uid] }
        lock.unlock()
        var all: [UInt32: Double] = [:]
        for e in entries where e.line.minutes >= minMinutes {
            let ranks = Metrics.forGroup(e.group).filter { $0.id != "rating" }.compactMap { rank(e.uid, $0) }
            if ranks.count >= 3 { all[e.uid] = ranks.map(\.percentile).reduce(0, +) / Double(ranks.count) }
        }
        lock.lock(); outputCache = all; lock.unlock()
        return all[uid]
    }

    /// Players whose per-90 profile is closest to this one's, among everyone in the same position group
    /// with enough minutes, in any league. Distance is over z-scores of the group's stats.
    public struct Match: Sendable, Identifiable {
        public var id: UInt32 { entry.uid }
        public let entry: Entry
        public let distance: Double
    }

    public func similar(_ uid: UInt32, limit: Int = 12) -> [Match] {
        guard let me = byUid[uid] else { return [] }
        let metrics = Metrics.forGroup(me.group)
        let pool = entries.filter { $0.group == me.group && $0.line.minutes >= minMinutes }
        guard pool.count > 10 else { return [] }
        // mean and spread of each stat in the pool
        var stats: [(mean: Double, sd: Double)] = []
        for m in metrics {
            let v = pool.compactMap { m.value($0.line) }
            let mean = v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count)
            let sd = v.isEmpty ? 1 : max(1e-6, sqrt(v.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(v.count)))
            stats.append((mean, sd))
        }
        func z(_ e: Entry) -> [Double?] { metrics.enumerated().map { i, m in m.value(e.line).map { ($0 - stats[i].mean) / stats[i].sd } } }
        let mine = z(me)
        var out: [(Entry, Double)] = []
        for e in pool where e.uid != uid {
            let theirs = z(e)
            var sum = 0.0, n = 0
            for i in mine.indices { if let a = mine[i], let b = theirs[i] { sum += (a - b) * (a - b); n += 1 } }
            if n >= max(3, metrics.count / 2) { out.append((e, sqrt(sum / Double(n)))) }
        }
        return out.sorted { $0.1 < $1.1 }.prefix(limit).map { Match(entry: $0.0, distance: $0.1) }
    }

    // MARK: teams

    /// A club's numbers per match in a season, from everyone who played for it.
    public struct TeamLine: Sendable, Identifiable {
        public var id: String { club }
        public let club: String
        public let values: [String: Double]
    }

    public struct TeamMetric: Sendable, Identifiable {
        public let id: String
        public let title: String
        public let higherIsBetter: Bool
        public let digits: Int
    }

    public static let teamMetrics: [TeamMetric] = [
        TeamMetric(id: "goals", title: "Goals", higherIsBetter: true, digits: 2),
        TeamMetric(id: "xg", title: "xG", higherIsBetter: true, digits: 2),
        TeamMetric(id: "shots", title: "Shots", higherIsBetter: true, digits: 1),
        TeamMetric(id: "shotAcc", title: "Shots on target %", higherIsBetter: true, digits: 0),
        TeamMetric(id: "keyPasses", title: "Key passes", higherIsBetter: true, digits: 1),
        TeamMetric(id: "passPct", title: "Pass completion %", higherIsBetter: true, digits: 0),
        TeamMetric(id: "tackles", title: "Tackles won", higherIsBetter: true, digits: 1),
        TeamMetric(id: "interceptions", title: "Interceptions", higherIsBetter: true, digits: 1),
        TeamMetric(id: "headerPct", title: "Headers won %", higherIsBetter: true, digits: 0),
        TeamMetric(id: "conceded", title: "Conceded", higherIsBetter: false, digits: 2),
        TeamMetric(id: "rating", title: "Average rating", higherIsBetter: true, digits: 2),
    ]

    /// Per-match team numbers for every club now in `division`, from the season's stats by club.
    public static func teams(in division: String, rows: [PlayerRow], stats: SaveStats, season: Season) -> [TeamLine] {
        let clubs = Set(rows.filter { $0.division == division && !$0.club.isEmpty }.map(\.club))
        var lines: [String: SaveStats.Line] = [:]
        switch season {
        case .current:
            for (_, v) in stats.current where clubs.contains(v.club) { lines[v.club] = (lines[v.club] ?? SaveStats.Line()) + v.line }
        case .last, .previous:
            guard let last = stats.lastSeasonYear else { return [] }
            let y = season == .last ? last : last - 1
            for (_, seasons) in stats.career {
                for s in seasons where s.year == y && s.group == "club" && clubs.contains(s.club) {
                    lines[s.club] = (lines[s.club] ?? SaveStats.Line()) + s.line
                }
            }
        }
        return lines.compactMap { club, l in
            let matches = Double(l.minutes) / 990
            guard matches >= 3 else { return nil }
            func per(_ x: Double) -> Double { x / matches }
            var v: [String: Double] = [
                "goals": per(Double(l.goals)), "xg": per(l.xg), "shots": per(Double(l.shots)),
                "keyPasses": per(Double(l.keyPasses)), "tackles": per(Double(l.tacklesWon)),
                "interceptions": per(Double(l.interceptions)), "conceded": per(Double(l.goalsAllowed)),
            ]
            if let x = l.shotAccuracy { v["shotAcc"] = x }
            if let x = l.passPct { v["passPct"] = x }
            if let x = l.headerPct { v["headerPct"] = x }
            if l.rated > 0 { v["rating"] = l.rating }
            return TeamLine(club: club, values: v)
        }
        .sorted { $0.club < $1.club }
    }
}

/// The last-season index used by scouting columns and filters (set by the app when it's built).
public enum ScoutContext {
    nonisolated(unsafe) public static var lastSeason: LeagueIndex?
    /// Context for bid signals and signing rules (set by the app).
    nonisolated(unsafe) public static var bid: BidContext?
}
