import Foundation

/// Match stats from the matches FM keeps in memory, and plain-language notes on them.
public enum Performance {
    public enum Tone: Sendable { case good, bad, info }

    public struct Note: Identifiable, Sendable {
        public var id: String { "\(player)-\(text)" }
        public let player: UInt32
        public let name: String
        public let text: String
        public let tone: Tone
    }

    public static func passPct(_ p: Person) -> Double? {
        guard let a = p.pas, a > 0, let c = p.pcm else { return nil }
        return Double(c) / Double(a) * 100
    }

    public static func kmPerMatch(_ p: Person) -> Double? {
        guard let d = p.dst, d > 0, let n = p.apps, n > 0 else { return nil }
        return d / Double(n)
    }

    public static func ratingLevel(_ r: Double) -> Fitness.Level { r >= 7.0 ? .good : r >= 6.7 ? .fair : r >= 6.4 ? .warn : .bad }

    /// Notes for a squad: who leads, who is beating or missing his chances, who is struggling.
    /// Only players with at least `minApps` matches count, so one good game doesn't make a headline.
    public static func notes(_ rows: [PlayerRow], minApps: Int = 3) -> [Note] {
        let played = rows.filter { ($0.person.apps ?? 0) >= minApps }
        guard !played.isEmpty else { return [] }
        var out: [Note] = []
        func note(_ r: PlayerRow, _ t: String, _ tone: Tone) { out.append(Note(player: r.id, name: r.name, text: t, tone: tone)) }
        func f(_ v: Double, _ d: Int = 1) -> String { String(format: "%.\(d)f", v) }

        if let top = played.max(by: { ($0.person.gls ?? 0, $0.person.xg ?? 0) < ($1.person.gls ?? 0, $1.person.xg ?? 0) }),
           let g = top.person.gls, g > 0 {
            note(top, "Top scorer: \(g) goals in \(top.person.apps!) matches (xG \(f(top.person.xg ?? 0)))", .info)
        }
        if let best = played.max(by: { ($0.person.rat ?? 0) < ($1.person.rat ?? 0) }), let r = best.person.rat {
            note(best, "Best average rating: \(f(r, 2)) over \(best.person.apps!) matches", .good)
        }
        if let creator = played.max(by: { ($0.person.xa ?? 0) < ($1.person.xa ?? 0) }), let xa = creator.person.xa, xa >= 1 {
            note(creator, "Chief creator: \(f(xa)) expected assists, \(creator.person.ast ?? 0) actual", .info)
        }
        for r in played {
            let p = r.person
            let g = Double(p.gls ?? 0), xg = p.xg ?? 0
            if g - xg >= 2 { note(r, "Finishing above his chances: \(Int(g)) goals from \(f(xg)) xG", .good) }
            else if xg - g >= 2 { note(r, "Missing chances: \(Int(g)) goals from \(f(xg)) xG", .bad) }
            if let rat = p.rat, rat < 6.5, (p.apps ?? 0) >= 4 {
                note(r, "Struggling: averaging \(f(rat, 2)) over \(p.apps!) matches", .bad)
            }
            if let pct = passPct(p), (p.pas ?? 0) >= 80, pct < 70, !r.isGoalkeeper {
                note(r, "Gives the ball away: \(Int(pct.rounded()))% of passes completed", .bad)
            }
        }
        return out
    }

    /// The Performance screen's views, each with its own columns and notes.
    public enum Tab: String, CaseIterable, Identifiable, Sendable {
        case overview = "Overview", attacking = "Attacking", creating = "Creating", defending = "Defending",
             goalkeeping = "Goalkeeping", league = "vs League"
        public var id: String { rawValue }
    }

    /// A squad player with the stats being shown.
    public struct Entry: Sendable {
        public let row: PlayerRow
        public let line: SaveStats.Line
        public init(row: PlayerRow, line: SaveStats.Line) { self.row = row; self.line = line }
    }

    /// Notes for one view. Per-90 leaders need `minMinutes` (five full matches by default) so a cameo
    /// doesn't top the list; totals need a few matches.
    public static func notes(_ view: Tab, _ entries: [Entry], minMinutes: Int = 450) -> [Note] {
        var out: [Note] = []
        func note(_ e: Entry, _ t: String, _ tone: Tone) { out.append(Note(player: e.row.id, name: e.row.name, text: t, tone: tone)) }
        func f(_ v: Double, _ d: Int = 1) -> String { String(format: "%.\(d)f", v) }
        let played = entries.filter { $0.line.apps >= 3 }
        let regulars = entries.filter { $0.line.minutes >= minMinutes }
        func best(_ list: [Entry], _ key: (SaveStats.Line) -> Double?) -> (Entry, Double)? {
            list.compactMap { e in key(e.line).map { (e, $0) } }.max { $0.1 < $1.1 }
        }
        switch view {
        case .overview:
            if let (e, g) = best(played, { Double($0.goals) }), g > 0 {
                note(e, "Top scorer: \(Int(g)) goals in \(e.line.apps) matches", .info)
            }
            if let (e, a) = best(played, { Double($0.assists) }), a > 0 {
                note(e, "Most assists: \(Int(a)) in \(e.line.apps) matches", .info)
            }
            if let (e, r) = best(played.filter { $0.line.rated >= 5 }, { $0.rated > 0 ? $0.rating : nil }) {
                note(e, "Best average rating: \(f(r, 2)) over \(e.line.rated) matches", .good)
            }
            if let (e, p) = best(played, { Double($0.pom) }), p >= 2 { note(e, "Player of the match \(Int(p)) times", .good) }
            for e in played where e.line.rated >= 5 && e.line.rating < 6.5 {
                note(e, "Struggling: averaging \(f(e.line.rating, 2)) over \(e.line.rated) matches", .bad)
            }
        case .attacking:
            if let (e, v) = best(regulars, { $0.per90(Double($0.goals)) }), v > 0 {
                note(e, "Most goals per 90: \(f(v, 2)) (\(e.line.goals) in \(e.line.minutes) min)", .good)
            }
            for e in played {
                let d = e.line.goalsMinusXg
                if d >= 2 { note(e, "Finishing above his chances: \(e.line.goals) goals from \(f(e.line.xg)) xG", .good) }
                else if d <= -2 { note(e, "Missing chances: \(e.line.goals) goals from \(f(e.line.xg)) xG", .bad) }
            }
            if let (e, c) = best(entries.filter { $0.line.shots >= 15 }, { $0.conversion }) {
                note(e, "Best conversion: \(Int(c.rounded()))% of \(e.line.shots) shots scored", .info)
            }
            for e in entries where e.line.shots >= 20 {
                if let a = e.line.shotAccuracy, a < 30 { note(e, "Shooting wild: \(Int(a.rounded()))% of shots on target", .bad) }
            }
        case .creating:
            if let (e, v) = best(regulars, { $0.per90(Double($0.assists)) }), v > 0 {
                note(e, "Most assists per 90: \(f(v, 2))", .good)
            }
            if let (e, v) = best(regulars, { $0.per90($0.xgi) }), v > 0 {
                note(e, "Most involved: \(f(v, 2)) xG+xA per 90", .info)
            }
            if let (e, v) = best(regulars, { $0.per90(Double($0.keyPasses)) }), v > 0 {
                note(e, "Most key passes: \(f(v)) per 90", .info)
            }
            for e in played where e.line.xa >= 2 && Double(e.line.assists) <= e.line.xa - 2 {
                note(e, "Unlucky creator: \(e.line.assists) assists from \(f(e.line.xa)) xA", .info)
            }
            if let (e, c) = best(entries.filter { $0.line.crosses >= 20 }, { $0.crossPct }) {
                note(e, "Best crosser: \(Int(c.rounded()))% of \(e.line.crosses) crosses found a man", .good)
            }
        case .defending:
            if let (e, v) = best(regulars, { $0.per90(Double($0.tacklesWon)) }), v > 0 {
                note(e, "Most tackles won: \(f(v)) per 90", .good)
            }
            if let (e, v) = best(regulars, { $0.per90(Double($0.interceptions)) }), v > 0 {
                note(e, "Reads the game: \(f(v)) interceptions per 90", .good)
            }
            if let (e, h) = best(entries.filter { $0.line.aerials >= 20 }, { $0.headerPct }) {
                note(e, "Dominant in the air: \(Int(h.rounded()))% of headers won", .good)
            }
            for e in entries where e.line.tackles >= 20 {
                if let t = e.line.tacklePct, t < 60 { note(e, "Loses his tackles: \(Int(t.rounded()))% won", .bad) }
            }
            for e in entries where e.line.mistakes >= 2 {
                note(e, "\(e.line.mistakes) mistakes leading to goals", .bad)
            }
        case .league:
            break
        case .goalkeeping:
            let keepers = entries.filter { $0.row.isGoalkeeper && $0.line.apps > 0 }
            for e in keepers {
                if let s = e.line.savePct, e.line.shotsOnTargetFaced >= 20 {
                    note(e, "Saves \(Int(s.rounded()))% of shots on target", s >= 70 ? .good : s < 62 ? .bad : .info)
                }
                let xp = e.line.xgPrevented
                if abs(xp) >= 1 {
                    note(e, xp > 0 ? "Saved \(f(xp)) goals more than expected" : "Let in \(f(-xp)) goals more than expected",
                         xp > 0 ? .good : .bad)
                }
                if e.line.cleanSheets > 0 { note(e, "\(e.line.cleanSheets) clean sheets in \(e.line.apps) matches", .info) }
            }
        }
        return out
    }

    /// Column keys that only native-reader scans can fill.
    public static let columnKeys: Set<String> = ["apps", "goals", "assists", "xg", "xa", "avgRating", "passPct", "kmPerMatch"]
}
