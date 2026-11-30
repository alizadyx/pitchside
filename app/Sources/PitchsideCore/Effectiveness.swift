import Foundation

/// How effective an FM preset would be for your squad: one 0–100 rating from four parts, with what
/// holds it back and the signing that would help most.
public struct PresetEffectiveness: Sendable {
    public let total: Double
    public let roles: Double          // XI level against your best preset's (3 levels below = 0)
    public let style: Double          // the squad's lean towards the style's demands (50 = your average)
    public let depth: Double          // back-ups against starters
    public let evidence: Double?      // your matches show the style's traits (needs an imported save)
    public let evidenceNotes: [String]
    public let holdingBack: [String]
    public let signing: Signing?

    public struct Signing: Sendable {
        public let slot: String       // "DL"
        public let position: String   // position key, e.g. "DL"
        public let role: String
        public let current: String?   // who plays there now
        public let gain: Double       // XI level gained if he were as good as the XI average
        public let text: String
    }
}

public enum Effectiveness {
    /// Team traits each style needs, as (team metric id, wants more?). Percentiles come from
    /// LeagueAnalysis (higher = better for that metric), so "wants less" flips them.
    static let traits: [String: [(String, Bool)]] = [
        "Control Possession": [("possession", true), ("passPct", true)],
        "Tiki-Taka": [("possession", true), ("passPct", true), ("outside", true)],
        "Vertical Tiki-Taka": [("possession", true), ("passPct", true), ("xgFor", true)],
        "Gegenpress": [("km", true), ("shotsFor", true), ("xgAgainst", true)],
        "Wing Play": [("crosses", true), ("corners", true)],
        "Route One": [("possession", false), ("outside", false)],
        "Fluid Counter-Attack": [("possession", false), ("xgFor", true)],
        "Direct Counter-Attack": [("possession", false), ("shotsFor", true)],
        "Catenaccio": [("xgAgainst", true), ("shotsAgainst", true), ("possession", false)],
        "Park the Bus": [("xgAgainst", true), ("shotsAgainst", true), ("possession", false)],
    ]

    static let traitText: [String: (more: String, less: String)] = [
        "possession": ("more of the ball", "less of the ball"),
        "passPct": ("tidier passing", "riskier passing"),
        "outside": ("fewer shots from distance", "more shots from distance"),
        "xgFor": ("more chances created", "fewer chances created"),
        "km": ("more running", "less running"),
        "shotsFor": ("more shots", "fewer shots"),
        "xgAgainst": ("fewer chances conceded", "more chances conceded"),
        "shotsAgainst": ("fewer shots conceded", "more shots conceded"),
        "crosses": ("more crosses", "fewer crosses"),
        "corners": ("more corners", "fewer corners"),
    ]

    /// Rates every fitted preset. `team` holds your club's league percentiles by team metric id
    /// (LeagueAnalysis.percentiles), when a save is imported.
    public static func rate(_ fits: [TacticsAdvisor.PresetFit], team: [String: Double]?) -> [String: PresetEffectiveness] {
        let best = fits.map(\.fit.level).max() ?? 0
        var out: [String: PresetEffectiveness] = [:]
        for f in fits {
            let roles = max(0, min(100, (f.fit.level - (best - 3)) / 3 * 100))
            let style = max(0, min(100, 50 + f.styleScore * 25))
            let depth = f.fit.level > 0 ? max(0, min(100, f.fit.depth / f.fit.level * 100)) : 0
            var evidence: Double?, notes: [String] = []
            if let team, let wants = traits[f.preset.style] {
                let vals = wants.compactMap { id, more -> Double? in
                    guard let p = team[id] else { return nil }
                    let v = more ? p : 100 - p
                    if let t = traitText[id] {
                        if v < 35 { notes.append("Your matches point the other way: the style wants \(more ? t.more : t.less) (you're at the \(Int(p.rounded()))th percentile).") }
                        else if v >= 65 { notes.append("Your matches already show it: \(more ? t.more : t.less) (\(Int(p.rounded()))th percentile).") }
                    }
                    return v
                }
                if !vals.isEmpty { evidence = vals.reduce(0, +) / Double(vals.count) }
            }
            let total = evidence.map { 0.45 * roles + 0.2 * style + 0.15 * depth + 0.2 * $0 }
                ?? (0.45 * roles + 0.2 * style + 0.15 * depth) / 0.8

            // What holds it back
            func role(_ code: String) -> String { Roles.role(code)?.name ?? code }
            var back: [String] = []
            let picks = f.fit.picks
            let filled = picks.filter { $0.player != nil }
            let avg = filled.isEmpty ? 0 : filled.map(\.score).reduce(0, +) / Double(filled.count)
            for p in picks where p.player == nil { back.append("Nobody can play \(p.slot.label) (\(role(p.slot.role))).") }
            for p in filled.sorted(by: { $0.score < $1.score }).prefix(2) where p.score < avg - 0.8 {
                back.append(String(format: "%@ as %@: %@ scores %.1f, the XI averages %.1f.", p.slot.label, role(p.slot.role),
                                   p.player!.name, p.score, avg))
            }
            if f.fit.outOfPosition > 0 { back.append("\(f.fit.outOfPosition) player\(f.fit.outOfPosition == 1 ? "" : "s") out of position.") }
            for d in (f.style?.demands ?? []).filter({ $0.score <= -0.5 }).prefix(2) {
                back.append(String(format: "%@: your %@ are %.1f below their usual level in %@.", d.label, d.group.lowercased(),
                                   -d.score, d.attributes.prefix(3).joined(separator: ", ")))
            }
            if depth < 80 { back.append(String(format: "Thin cover: back-ups average %.1f against the starters' %.1f.", f.fit.depth, f.fit.level)) }

            // The signing that lifts it most: the weakest spot brought up to the XI average.
            var signing: PresetEffectiveness.Signing?
            if let empty = picks.first(where: { $0.player == nil }) {
                signing = .init(slot: empty.slot.label, position: empty.slot.position, role: role(empty.slot.role), current: nil,
                                gain: avg / Double(max(picks.count, 1)),
                                text: "A \(role(empty.slot.role)) for \(empty.slot.label): nobody plays there now.")
            } else if let w = filled.min(by: { $0.score < $1.score }), avg - w.score >= 0.5 {
                let gain = (avg - w.score) / Double(max(picks.count, 1))
                signing = .init(slot: w.slot.label, position: w.slot.position, role: role(w.slot.role), current: w.player?.name, gain: gain,
                                text: String(format: "A %@ for %@ as good as the rest of the XI would add %.2f to the XI level (replacing %@).",
                                             role(w.slot.role), w.slot.label, gain, w.player?.name ?? "nobody"))
            }
            out[f.id] = PresetEffectiveness(total: total, roles: roles, style: style, depth: depth, evidence: evidence,
                                            evidenceNotes: notes, holdingBack: back, signing: signing)
        }
        return out
    }

    /// Your club's league percentiles by team metric, from the latest league season with at least
    /// ten matches of team stats.
    public static func teamPercentiles(_ stats: SaveStats) -> [String: Double]? {
        guard let me = stats.clubUid else { return nil }
        let a = LeagueAnalysis(stats: stats)
        for l in a.myLeagues() {
            let prof = a.profiles(competition: l.competition, season: l.season)
            guard (prof[me]?["matches"] ?? 0) >= 10 else { continue }
            let ranks = LeagueAnalysis.percentiles(me, in: prof)
            if !ranks.isEmpty { return Dictionary(ranks.map { ($0.0.id, $0.2) }, uniquingKeysWith: { a, _ in a }) }
        }
        return nil
    }
}

extension PositionGroup {
    /// The group a position key belongs to.
    public static func of(position: String) -> PositionGroup? {
        switch position {
        case "GK": .gk
        case "SW", "DC": .cb
        case "DL", "DR", "WBL", "WBR": .fb
        case "DM", "MC": .cm
        case "ML", "MR", "AML", "AMR", "AMC": .am
        case "ST": .st
        default: nil
        }
    }
}
