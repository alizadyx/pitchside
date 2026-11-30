import Foundation

/// League-level analytics from the save: tables on expected goals, team profiles and style, fixture
/// difficulty. Clubs are save club ids; names come from the save.
/// Built once per imported save: results and matches are indexed by club and by league season, and every
/// table, profile and strength is remembered, so screens can ask again for free.
public final class LeagueAnalysis: @unchecked Sendable {
    public let stats: SaveStats
    let scoresByClub: [Int: [SaveStats.Score]]
    let scoresByLeague: [String: [SaveStats.Score]]
    let matchesByClub: [Int: [SaveStats.ClubMatch]]
    let matchesByLeague: [String: [SaveStats.ClubMatch]]
    /// "date|club" → that club's numbers in that match (to find the opponent's side of a match).
    let matchByKey: [String: SaveStats.ClubMatch]
    let clubByName: [String: Int]
    private let lock = NSLock()
    private var tables: [String: [TableRow]] = [:]
    private var profileCache: [String: [Int: [String: Double]]] = [:]
    private var strengths: [Int: (ppg: Double, xgDiff: Double)?] = [:]
    private var leagues: [String: Int?] = [:]

    public init(stats: SaveStats) {
        self.stats = stats
        var byClub: [Int: [SaveStats.Score]] = [:], byLeague: [String: [SaveStats.Score]] = [:]
        for s in stats.scores {
            byClub[s.home, default: []].append(s); byClub[s.away, default: []].append(s)
            byLeague["\(s.competition)|\(s.season)", default: []].append(s)
        }
        scoresByClub = byClub; scoresByLeague = byLeague
        var mClub: [Int: [SaveStats.ClubMatch]] = [:], mLeague: [String: [SaveStats.ClubMatch]] = [:]
        var key: [String: SaveStats.ClubMatch] = [:]
        for m in stats.clubMatches {
            mClub[m.club, default: []].append(m)
            mLeague["\(m.competition)|\(m.season)", default: []].append(m)
            key["\(m.date)|\(m.club)"] = m
        }
        matchesByClub = mClub; matchesByLeague = mLeague; matchByKey = key
        var names: [String: Int] = [:]
        for (id, c) in stats.clubs where !c.name.isEmpty && names[c.name] == nil { names[c.name] = id }
        clubByName = names
    }

    private func memo<T>(_ read: () -> T?, _ write: (T) -> Void, _ make: () -> T) -> T {
        lock.lock(); if let v = read() { lock.unlock(); return v }; lock.unlock()
        let v = make()
        lock.lock(); write(v); lock.unlock()
        return v
    }

    public func name(_ club: Int) -> String { stats.clubs[club]?.name ?? "Club \(club)" }

    /// The competition a club played most in a season (its league).
    public func league(of club: Int, season: Int) -> Int? {
        let k = "\(club)|\(season)"
        return memo({ leagues[k] }, { leagues[k] = $0 }) {
            var n: [Int: Int] = [:]
            for s in scoresByClub[club] ?? [] where s.season == season { n[s.competition, default: 0] += 1 }
            return n.max { $0.value < $1.value }?.key
        }
    }

    /// Seasons (newest first) in which your club played league football, with that league.
    public func myLeagues() -> [(season: Int, competition: Int)] {
        guard let me = stats.clubUid else { return [] }
        let seasons = Set((scoresByClub[me] ?? []).map(\.season)).sorted(by: >)
        return seasons.compactMap { s in league(of: me, season: s).map { (s, $0) } }
    }

    // MARK: table

    public struct Split: Sendable { public var played = 0, won = 0, drawn = 0, lost = 0, goalsFor = 0, goalsAgainst = 0
        public var points: Int { won * 3 + drawn }
        public var ppg: Double { played > 0 ? Double(points) / Double(played) : 0 }
        mutating func add(_ gf: Int, _ ga: Int) {
            played += 1; goalsFor += gf; goalsAgainst += ga
            if gf > ga { won += 1 } else if gf == ga { drawn += 1 } else { lost += 1 }
        }
    }

    public struct TableRow: Sendable, Identifiable {
        public var id: Int { club }
        public let club: Int
        public let name: String
        public var all = Split(), home = Split(), away = Split()
        /// Over the matches with team stats: expected goals for and against, expected and actual points.
        public var statMatches = 0
        public var xgFor = 0.0, xgAgainst = 0.0, xPoints = 0.0, pointsInStatMatches = 0
        public var homeXgFor = 0.0, homeXgAgainst = 0.0, homeStat = 0, awayXgFor = 0.0, awayXgAgainst = 0.0, awayStat = 0
        public var xPPG: Double { statMatches > 0 ? xPoints / Double(statMatches) : 0 }
        public var ppgInStatMatches: Double { statMatches > 0 ? Double(pointsInStatMatches) / Double(statMatches) : 0 }
        /// Points per game above (lucky) or below (unlucky) what the chances suggest.
        public var luck: Double { ppgInStatMatches - xPPG }
        public var xgDiffPerMatch: Double { statMatches > 0 ? (xgFor - xgAgainst) / Double(statMatches) : 0 }
    }

    /// Chance of each score from two expected-goals figures (Poisson), as expected points for the first team.
    public static func expectedPoints(_ a: Double, _ b: Double) -> Double {
        func pmf(_ l: Double) -> [Double] {
            var out = [exp(-l)]
            for k in 1...10 { out.append(out[k - 1] * l / Double(k)) }
            return out
        }
        let pa = pmf(max(a, 0.01)), pb = pmf(max(b, 0.01))
        var win = 0.0, draw = 0.0
        for i in 0...10 { for j in 0...10 { let p = pa[i] * pb[j]; if i > j { win += p } else if i == j { draw += p } } }
        return 3 * win + draw
    }

    /// The league table for a competition and season: results from every fixture, expected numbers from the
    /// matches the save kept team stats for. Sorted by points, then goal difference.
    public func table(competition: Int, season: Int) -> [TableRow] {
        let k = "\(competition)|\(season)"
        return memo({ tables[k] }, { tables[k] = $0 }) { makeTable(competition: competition, season: season) }
    }

    private func makeTable(competition: Int, season: Int) -> [TableRow] {
        let k = "\(competition)|\(season)"
        var rows: [Int: TableRow] = [:]
        func row(_ c: Int) -> TableRow { rows[c] ?? TableRow(club: c, name: name(c)) }
        for s in scoresByLeague[k] ?? [] {
            var h = row(s.home), a = row(s.away)
            h.all.add(s.homeGoals, s.awayGoals); h.home.add(s.homeGoals, s.awayGoals)
            a.all.add(s.awayGoals, s.homeGoals); a.away.add(s.awayGoals, s.homeGoals)
            rows[s.home] = h; rows[s.away] = a
        }
        for m in matchesByLeague[k] ?? [] {
            guard var r = rows[m.club], let o = matchByKey["\(m.date)|\(m.opponent)"] else { continue }
            r.statMatches += 1
            r.xgFor += m.line.xg; r.xgAgainst += o.line.xg
            r.xPoints += Self.expectedPoints(m.line.xg, o.line.xg)
            r.pointsInStatMatches += m.goalsFor > m.goalsAgainst ? 3 : m.goalsFor == m.goalsAgainst ? 1 : 0
            if m.home { r.homeXgFor += m.line.xg; r.homeXgAgainst += o.line.xg; r.homeStat += 1 }
            else { r.awayXgFor += m.line.xg; r.awayXgAgainst += o.line.xg; r.awayStat += 1 }
            rows[m.club] = r
        }
        return rows.values.sorted {
            ($0.all.points, $0.all.goalsFor - $0.all.goalsAgainst, $0.all.goalsFor) > ($1.all.points, $1.all.goalsFor - $1.all.goalsAgainst, $1.all.goalsFor)
        }
    }

    // MARK: team profiles and style

    public struct TeamMetric: Sendable, Identifiable {
        public let id: String
        public let title: String
        public let higherIsBetter: Bool
        public let percent: Bool
    }

    public static let teamMetrics: [TeamMetric] = [
        TeamMetric(id: "xgFor", title: "xG for", higherIsBetter: true, percent: false),
        TeamMetric(id: "xgAgainst", title: "xG against", higherIsBetter: false, percent: false),
        TeamMetric(id: "shotsFor", title: "Shots", higherIsBetter: true, percent: false),
        TeamMetric(id: "shotsAgainst", title: "Shots conceded", higherIsBetter: false, percent: false),
        TeamMetric(id: "cccFor", title: "Clear-cut chances", higherIsBetter: true, percent: false),
        TeamMetric(id: "cccAgainst", title: "Clear-cut chances conceded", higherIsBetter: false, percent: false),
        TeamMetric(id: "onTarget", title: "Shots on target", higherIsBetter: true, percent: true),
        TeamMetric(id: "conversion", title: "Shots scored", higherIsBetter: true, percent: true),
        TeamMetric(id: "possession", title: "Possession", higherIsBetter: true, percent: true),
        TeamMetric(id: "passPct", title: "Pass completion", higherIsBetter: true, percent: true),
        TeamMetric(id: "crosses", title: "Crosses completed", higherIsBetter: true, percent: false),
        TeamMetric(id: "outside", title: "Shots from outside the box", higherIsBetter: false, percent: true),
        TeamMetric(id: "corners", title: "Corners", higherIsBetter: true, percent: false),
        TeamMetric(id: "fouls", title: "Fouls", higherIsBetter: false, percent: false),
        TeamMetric(id: "yellow", title: "Yellow cards", higherIsBetter: false, percent: false),
        TeamMetric(id: "km", title: "Distance (km)", higherIsBetter: true, percent: false),
    ]

    /// Per-match averages for every club in a competition and season (matches with team stats).
    public func profiles(competition: Int, season: Int) -> [Int: [String: Double]] {
        let k = "\(competition)|\(season)"
        return memo({ profileCache[k] }, { profileCache[k] = $0 }) { makeProfiles(k) }
    }

    private func makeProfiles(_ k: String) -> [Int: [String: Double]] {
        let ms = matchesByLeague[k] ?? []
        let byKey = matchByKey
        var sums: [Int: [String: Double]] = [:], counts: [Int: Int] = [:]
        var shots: [Int: (Int, Int, Int, Int, Int, Int)] = [:]   // shots, on target, goals, outside, passes, completed
        for m in ms {
            guard let o = byKey["\(m.date)|\(m.opponent)"] else { continue }
            counts[m.club, default: 0] += 1
            var s = sums[m.club] ?? [:]
            s["xgFor", default: 0] += m.line.xg; s["xgAgainst", default: 0] += o.line.xg
            s["shotsFor", default: 0] += Double(m.line.shots); s["shotsAgainst", default: 0] += Double(o.line.shots)
            s["cccFor", default: 0] += Double(m.line.chances); s["cccAgainst", default: 0] += Double(o.line.chances)
            s["possession", default: 0] += Double(m.line.possession)
            s["crosses", default: 0] += Double(m.line.crossesCompleted); s["corners", default: 0] += Double(m.line.corners)
            s["fouls", default: 0] += Double(m.line.fouls); s["yellow", default: 0] += Double(m.line.yellow)
            s["km", default: 0] += m.line.km
            sums[m.club] = s
            var t = shots[m.club] ?? (0, 0, 0, 0, 0, 0)
            t.0 += m.line.shots; t.1 += m.line.onTarget; t.2 += m.goalsFor; t.3 += m.line.outsideBox
            t.4 += m.line.passes; t.5 += m.line.passesCompleted
            shots[m.club] = t
        }
        var out: [Int: [String: Double]] = [:]
        for (club, s) in sums {
            let n = Double(counts[club] ?? 1)
            guard n >= 3 else { continue }
            var v = s.mapValues { $0 / n }
            if let t = shots[club] {
                if t.0 > 0 { v["onTarget"] = Double(t.1) / Double(t.0) * 100; v["conversion"] = Double(t.2) / Double(t.0) * 100
                    v["outside"] = Double(t.3) / Double(t.0) * 100 }
                if t.4 > 0 { v["passPct"] = Double(t.5) / Double(t.4) * 100 }
            }
            v["matches"] = n
            out[club] = v
        }
        return out
    }

    /// Where a club ranks for each metric among the others (percentile, higher = better).
    public static func percentiles(_ club: Int, in profiles: [Int: [String: Double]]) -> [(TeamMetric, Double, Double)] {
        guard let mine = profiles[club] else { return [] }
        return teamMetrics.compactMap { m in
            guard let v = mine[m.id] else { return nil }
            let others = profiles.values.compactMap { $0[m.id] }
            guard others.count >= 4 else { return nil }
            let below = others.filter { m.higherIsBetter ? $0 < v : $0 > v }.count
            let equal = others.filter { $0 == v }.count
            return (m, v, (Double(below) + Double(equal - 1) / 2) / Double(max(others.count - 1, 1)) * 100)
        }
    }

    // MARK: form and fixtures

    public struct FormPoint: Sendable, Identifiable {
        public var id: String { date }
        public let date: String
        public let opponent: String
        public let xgFor: Double, xgAgainst: Double
        public let goalsFor: Int, goalsAgainst: Int
    }

    /// A club's latest matches with team stats (any competition), oldest first.
    public func form(_ club: Int, last n: Int = 12) -> [FormPoint] {
        (matchesByClub[club] ?? []).suffix(n).map { m in
            FormPoint(date: m.date, opponent: name(m.opponent), xgFor: m.line.xg,
                      xgAgainst: matchByKey["\(m.date)|\(m.opponent)"]?.line.xg ?? 0, goalsFor: m.goalsFor, goalsAgainst: m.goalsAgainst)
        }
    }

    /// Strength of a club now: points per game and xG difference per match over its last 10 matches.
    public func strength(_ club: Int) -> (ppg: Double, xgDiff: Double)? {
        lock.lock()
        if let cached = strengths[club] { lock.unlock(); return cached }
        lock.unlock()
        let v = makeStrength(club)
        lock.lock(); strengths[club] = .some(v); lock.unlock()
        return v
    }

    private func makeStrength(_ club: Int) -> (ppg: Double, xgDiff: Double)? {
        let res = (scoresByClub[club] ?? []).suffix(10)
        guard res.count >= 3 else { return nil }
        let pts = res.map { s -> Int in
            let (f, a) = s.home == club ? (s.homeGoals, s.awayGoals) : (s.awayGoals, s.homeGoals)
            return f > a ? 3 : f == a ? 1 : 0
        }.reduce(0, +)
        let f = form(club, last: 10)
        let xd = f.isEmpty ? 0 : f.map { $0.xgFor - $0.xgAgainst }.reduce(0, +) / Double(f.count)
        return (Double(pts) / Double(res.count), xd)
    }

    /// Difficulty of a fixture from 1 (easy) to 5 (hard), from the opponent's strength against yours, with
    /// a small home advantage.
    /// Results are compared within leagues, so club reputation carries the difference between leagues
    /// (a Championship side with a poor run is still far stronger than a National League leader).
    public func difficulty(opponent: Int, mine: Int, home: Bool) -> Int? {
        let ro = Double(stats.clubs[opponent]?.reputation ?? 0), rm = Double(stats.clubs[mine]?.reputation ?? 0)
        guard ro > 0 || strength(opponent) != nil else { return nil }
        let o = strength(opponent), m = strength(mine)
        var gap = (ro - rm) / 1000 + (home ? -0.15 : 0.15)
        if let o, let m {
            // form only counts fully when the clubs are at a similar level
            let oc = stats.clubs[opponent]?.competition, mc = stats.clubs[mine]?.competition
            let sameLevel = oc != nil && oc == mc ? 1.0 : 0.2
            gap += ((o.ppg - m.ppg) * 0.35 + (o.xgDiff - m.xgDiff) * 0.35) * sameLevel
        }
        switch gap {
        case ..<(-0.7): return 1
        case ..<(-0.25): return 2
        case ..<0.25: return 3
        case ..<0.7: return 4
        default: return 5
        }
    }

    public func clubId(named n: String) -> Int? { clubByName[n] }
}

/// Squad-level comparisons with the league, from the season stats of players now in your division.
public enum SquadAnalysis {
    public struct Gap: Sendable, Identifiable {
        public var id: String { group.rawValue }
        public let group: PositionGroup
        public let starter: LeagueIndex.Entry?
        public let output: Double?
        public let starterCA: Int?
        public let leagueStarterCA: Int?
    }

    /// For each position group: your most-used player there, his output percentile, and his CA against the
    /// typical starter's at the other clubs in the division.
    public static func gaps(club: String, division: String, index: LeagueIndex) -> [Gap] {
        let inDiv = index.entries.filter { $0.division == division }
        return PositionGroup.allCases.map { g in
            let mine = inDiv.filter { $0.club == club && $0.group == g }.max { $0.line.minutes < $1.line.minutes }
            let starters = Dictionary(grouping: inDiv.filter { $0.group == g && $0.club != club }, by: \.club)
                .compactMap { $0.value.max { $0.line.minutes < $1.line.minutes } }
            let cas = starters.map(\.ca).sorted()
            return Gap(group: g, starter: mine, output: mine.flatMap { index.output($0.uid) }, starterCA: mine?.ca,
                       leagueStarterCA: cas.isEmpty ? nil : cas[cas.count / 2])
        }
    }

    public struct Reliance: Sendable {
        public let topScorer: LeagueIndex.Entry?
        public let goalShare: Double
        public let xgShare: Double
        public let leagueGoalShare: Double
    }

    /// How much of a club's goals and xG come from its top scorer, against the median club.
    public static func reliance(club: String, division: String, index: LeagueIndex) -> Reliance? {
        func share(_ c: String) -> (LeagueIndex.Entry?, Double, Double)? {
            let ps = index.entries.filter { $0.club == c && $0.division == division }
            let goals = ps.map(\.line.goals).reduce(0, +), xg = ps.map(\.line.xg).reduce(0, +)
            guard goals >= 5 else { return nil }
            let top = ps.max { ($0.line.goals, $0.line.xg) < ($1.line.goals, $1.line.xg) }
            return (top, Double(top?.line.goals ?? 0) / Double(goals) * 100, xg > 0 ? (top?.line.xg ?? 0) / xg * 100 : 0)
        }
        guard let mine = share(club) else { return nil }
        let clubs = Set(index.entries.filter { $0.division == division && $0.club != club }.map(\.club))
        let others = clubs.compactMap { share($0)?.1 }.sorted()
        return Reliance(topScorer: mine.0, goalShare: mine.1, xgShare: mine.2,
                        leagueGoalShare: others.isEmpty ? 0 : others[others.count / 2])
    }

    public struct Profile: Sendable, Identifiable {
        public var id: String { club }
        public let club: String
        public let age: Double
        public let ca: Double
    }

    /// Average age and CA of each club's eleven most-used players.
    public static func profiles(division: String, index: LeagueIndex, age: (UInt32) -> Int?) -> [Profile] {
        Dictionary(grouping: index.entries.filter { $0.division == division }, by: \.club).compactMap { club, ps in
            let top = ps.sorted { $0.line.minutes > $1.line.minutes }.prefix(11)
            guard top.count >= 8 else { return nil }
            let a = top.compactMap { age($0.uid) }
            return Profile(club: club, age: a.isEmpty ? 0 : Double(a.reduce(0, +)) / Double(a.count),
                           ca: Double(top.map(\.ca).reduce(0, +)) / Double(top.count))
        }
        .sorted { $0.ca > $1.ca }
    }

    /// Average first-team reputation of the clubs in each division (a rough strength scale).
    public static func divisionStrength(rows: [PlayerRow]) -> [String: Double] {
        var reps: [String: [Int]] = [:]
        var seen = Set<String>()
        for r in rows where !r.division.isEmpty && !r.club.isEmpty {
            guard let rep = r.person.trep, seen.insert(r.club).inserted else { continue }
            reps[r.division, default: []].append(rep)
        }
        return reps.mapValues { Double($0.reduce(0, +)) / Double($0.count) }
    }

    /// Players who would improve your weakest spot: same position group, clearly higher output, in a
    /// league at least ~75% as strong as yours, signable, within budget.
    public static func upgrades(for gap: Gap, myClub: String, myDivision: String, index: LeagueIndex, byId: [UInt32: PlayerRow],
                                strength: [String: Double], maxValue: Int, bid: BidContext?, limit: Int = 25) -> [(PlayerRow, Double)] {
        let mine = strength[myDivision] ?? 0
        let floor = max(60, (gap.output ?? 40) + 10)
        var out: [(PlayerRow, Double)] = []
        for e in index.entries where e.group == gap.group && e.club != myClub && e.line.minutes >= index.minMinutes {
            guard let o = index.output(e.uid), o >= floor, (strength[e.division] ?? 0) >= mine * 0.75,
                  let r = byId[e.uid], r.age <= 31 else { continue }
            if maxValue > 0, let v = r.person.val, v > maxValue { continue }
            if let bid, BidSignals.of(r, bid).contains(where: { $0.kind == .blocked }) { continue }
            out.append((r, o))
        }
        return Array(out.sorted { $0.1 > $1.1 }.prefix(limit))
    }

    /// Young players whose output jumped from the season before to last season (or from last season to this).
    public static func breakouts(newer: LeagueIndex, older: LeagueIndex, byId: [UInt32: PlayerRow], divisions: Set<String>,
                                 maxAge: Int = 23, limit: Int = 25) -> [(PlayerRow, Double, Double)] {
        var out: [(PlayerRow, Double, Double)] = []
        for e in newer.entries where divisions.contains(e.division) && e.line.minutes >= newer.minMinutes {
            guard let r = byId[e.uid], r.age <= maxAge, let now = newer.output(e.uid) else { continue }
            let before = older.output(e.uid)
            if let b = before, now - b >= 15 { out.append((r, b, now)) }
            else if before == nil, (older.byUid[e.uid]?.line.minutes ?? 0) < 450, now >= 65 { out.append((r, -1, now)) }
        }
        return Array(out.sorted { ($0.2 - max($0.1, 0)) > ($1.2 - max($1.1, 0)) }.prefix(limit))
    }
}
