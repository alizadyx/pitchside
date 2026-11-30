import Foundation

/// A reason to bid now, wait, or not bother.
public struct BidSignal: Identifiable, Sendable, Hashable {
    public enum Kind: Int, Sendable { case blocked, opportunity, caution }
    public var id: String { text }
    public let text: String
    public let kind: Kind
}

/// Signals already worked out for this context (a new context starts empty).
public final class BidCache: @unchecked Sendable {
    private let lock = NSLock()
    private var map: [UInt32: [BidSignal]] = [:]
    public init() {}
    func get(_ id: UInt32) -> [BidSignal]? { lock.lock(); defer { lock.unlock() }; return map[id] }
    func set(_ id: UInt32, _ s: [BidSignal]) { lock.lock(); map[id] = s; lock.unlock() }
}

/// What the signals need beyond the player himself.
public struct BidContext: Sendable {
    public var gameDate: String?
    /// Your club's country; British and Irish rules apply for clubs in England, Scotland, Wales or N. Ireland.
    public var clubCountry: String?
    public var clauses: [UInt32: [SaveStats.ReleaseClause]] = [:]
    public var lastSeason: LeagueIndex?
    public var formatMoney: @Sendable (Int) -> String = { "£\($0)" }
    /// Filled as signals are asked for; lists, filters and cards share it.
    public let cache = BidCache()
    public init() {}

    public var ukRules: Bool { clubCountry.map(BidSignals.ukClubCountries.contains) ?? false }
}

public enum BidSignals {
    public static let ukClubCountries: Set<String> = ["England", "Scotland", "Wales", "N.Ireland", "Northern Ireland"]
    /// Nationalities that need no work permit at a British club.
    public static let britishIrish: Set<String> = ["England", "Scotland", "Wales", "N.Ireland", "Northern Ireland", "Ireland",
                                                   "Republic of Ireland"]

    /// Every signal for one player, most decisive first.
    public static func of(_ r: PlayerRow, _ c: BidContext) -> [BidSignal] {
        if let s = c.cache.get(r.id) { return s }
        let s = compute(r, c)
        c.cache.set(r.id, s)
        return s
    }

    static func compute(_ r: PlayerRow, _ c: BidContext) -> [BidSignal] {
        let p = r.person
        var out: [BidSignal] = []
        func add(_ t: String, _ k: BidSignal.Kind) { out.append(BidSignal(text: t, kind: k)) }

        // Who you're allowed to sign (British clubs, after Brexit).
        if c.ukRules {
            let first = p.nat.map { britishIrish.contains($0) } ?? false
            let second = (p.nat2 ?? []).first { britishIrish.contains($0) }
            if !first {
                if let s = second {
                    add("Second nationality \(s): no work permit needed", .opportunity)
                } else if p.nat != nil {
                    if r.age < 18 {
                        let eighteen = p.dob.flatMap { d -> String? in
                            guard let y = Int(d.prefix(4)) else { return nil }
                            return DateText.dayMonth("\(y + 18)" + d.dropFirst(4)) + " \(y + 18)"
                        }
                        add("Foreign under-18: can't be signed until he turns 18" + (eighteen.map { " (\($0))" } ?? ""), .blocked)
                    } else {
                        add("Needs a work permit (GBE): hard below the top divisions", .caution)
                    }
                }
            }
        }

        let club = p.club ?? ""
        if club.isEmpty {
            add("Free agent: no transfer fee", .opportunity)
        } else {
            if let e = p.exp, let today = c.gameDate, let months = monthsBetween(today, e), months >= 0 {
                let when = DateText.dayMonth(e) + " " + e.prefix(4)
                if months <= 6 { add("Contract ends \(when): free then, cheap now", .opportunity) }
                else if months <= 12 { add("Contract ends \(when): the fee should be low", .opportunity) }
            }
            if p.lst == true { add("Transfer listed", .opportunity) }
            if let ask = p.ask, ask > 0, let v = p.val, v > 0, ask < v { add("Asking \(c.formatMoney(ask)), under his value", .opportunity) }
            for cl in c.clauses[r.id] ?? [] {
                let below = p.val.map { cl.fee <= $0 } ?? false
                add("\(cl.label): \(c.formatMoney(cl.fee))" + (below ? ", below his value" : ""), below ? .opportunity : .caution)
            }
            if let idx = c.lastSeason, r.age >= 19 {
                let minutes = idx.byUid[r.id]?.line.minutes ?? 0
                if idx.byUid[r.id] != nil, minutes < 900 {
                    add("Only \(minutes) minutes last season: may welcome a move", .opportunity)
                }
            }
            if p.nfs == true { add("Not for sale", .caution) }
        }
        if let d = Fitness.daysOut(p, today: c.gameDate), d >= 21 { add("Injured for about \(d) days: bid low or wait", .caution) }
        return out.sorted { $0.kind.rawValue < $1.kind.rawValue }
    }

    /// One line on timing, from the signals.
    public static func advice(_ s: [BidSignal]) -> (text: String, kind: BidSignal.Kind)? {
        if s.contains(where: { $0.kind == .blocked }) { return ("Can't sign him yet", .blocked) }
        if s.contains(where: { $0.text.hasPrefix("Free agent") }) { return ("Sign now: no fee", .opportunity) }
        if let c = s.first(where: { $0.text.hasPrefix("Contract ends") && $0.text.contains("free then") }) {
            return ("Wait and sign him free, or bid low now (" + c.text.dropFirst("Contract ends ".count).prefix { $0 != ":" } + ")", .opportunity)
        }
        if s.contains(where: { $0.kind == .opportunity }) { return ("Good time to bid", .opportunity) }
        if s.contains(where: { $0.kind == .caution }) { return ("Expect it to be hard", .caution) }
        return nil
    }

    static func monthsBetween(_ a: String, _ b: String) -> Int? {
        guard let x = Ages.date(a), let y = Ages.date(b) else { return nil }
        return Calendar(identifier: .gregorian).dateComponents([.month], from: x, to: y).month
    }
}

/// Readiness for the next match: condition, sharpness and recent form as a multiplier on a player's
/// score (1 = fully fit, sharp and in normal form).
public enum Readiness {
    public struct Factors: Sendable {
        public let condition: Double, sharpness: Double, form: Double
        public var total: Double { condition * sharpness * form }
        public let formRating: Double?
    }

    public static func factors(_ p: Person, recent: [SaveStats.Match]) -> Factors {
        let c = Double(p.cond ?? 95)
        let cond = c >= 90 ? 1 : c >= 80 ? 0.96 : c >= 70 ? 0.88 : 0.75
        let s = Double(p.shp ?? 90)
        let shp = s >= 80 ? 1 : s >= 60 ? 0.97 : s >= 40 ? 0.93 : 0.88
        let last = recent.prefix(5).map(\.rating).filter { $0 > 0 }
        let avg = last.isEmpty ? nil : last.reduce(0, +) / Double(last.count)
        let form = avg.map { 1 + max(-0.05, min(0.05, ($0 - 6.8) * 0.04)) } ?? 1
        return Factors(condition: cond, sharpness: shp, form: form, formRating: avg)
    }
}
