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

    /// Column keys that only native-reader scans can fill.
    public static let columnKeys: Set<String> = ["apps", "goals", "assists", "xg", "xa", "avgRating", "passPct", "kmPerMatch"]
}
