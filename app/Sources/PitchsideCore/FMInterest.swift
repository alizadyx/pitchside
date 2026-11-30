import Foundation

/// A stand-in for FM's own "Player's interest" filter (Transfer only / Transfer or loan).
///
/// The rules come from comparing that filter's lists with a whole save (an English League Two club, July 2029):
/// who FM lists depends mostly on how good the player is next to your starters and where he plays, and
/// hardly at all on his fame, ambition or loyalty.
/// - Free agents from your league's country come if they're clearly below your starters' level, about one in
///   three around it, and none well above it.
/// - Players at clubs in weaker leagues of your country sometimes come (about one in five), if below your level.
/// - Players at clubs in your league or above almost never come for a transfer, but 18–21-year-olds at clubs
///   up to about one and a half times your league's level often will on loan.
/// - Players already out on loan, and players at clubs abroad, were (almost) never listed.
public enum FMInterest: Int, Sendable, CaseIterable, Identifiable {
    case off = 0, transfer, transferOrLoan

    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .off: "Off"
        case .transfer: "Transfer only"
        case .transferOrLoan: "Transfer or loan"
        }
    }

    public enum Route: Int, Sendable, Comparable {
        case loan = 0, maybeTransfer, transfer
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
        public var label: String {
            switch self {
            case .transfer: "Transfer"
            case .maybeTransfer: "Transfer?"
            case .loan: "Loan"
            }
        }
        public var help: String {
            switch self {
            case .transfer: "FM lists nearly every player like this as interested in a transfer."
            case .maybeTransfer: "FM lists about one in three to one in five players like this as interested in a transfer. Check in FM before bidding."
            case .loan: "Young player at a bigger club: FM lists most like this as interested in a loan, not a transfer."
            }
        }
    }

    /// Ability margins against your starters' average CA.
    static let freeAgentSure = -5.0, freeAgentMax = 6.0, lowerLeagueMax = -5.0, loanMax = 10.0
    static let loanAges = 18...21, loanLevelMax = 1.5

    /// How a player would join, or nil when FM most likely wouldn't list him.
    /// - Parameters:
    ///   - xiCA: your starters' average CA.
    ///   - myDivision: your club's league; `levelOf` and `countryOf` describe leagues.
    public static func route(_ r: PlayerRow, xiCA: Double, myDivision: String?, model: InterestModel,
                             countryOf: (String) -> String?, loans: Bool) -> Route? {
        if let own = r.person.own, !own.isEmpty { return nil }      // already out on loan
        let ca = Double(r.ca)
        let home = myDivision.flatMap(countryOf)
        let club = r.person.club ?? ""
        if club.isEmpty {
            if let home {
                let nats = [r.person.nat].compactMap { $0 } + (r.person.nat2 ?? [])
                guard nats.contains(where: { $0.compare(home, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame })
                else { return nil }
            }
            if ca <= xiCA + freeAgentSure { return .transfer }
            if ca <= xiCA + freeAgentMax { return .maybeTransfer }
            return nil
        }
        guard let mine = myDivision, let myLevel = model.leagueLevel[mine],
              let div = model.division(ofClub: club), let level = model.leagueLevel[div] else { return nil }
        if let home, countryOf(div) != home { return nil }
        if level < myLevel * 0.99 {
            return ca <= xiCA + lowerLeagueMax ? .maybeTransfer : nil
        }
        if loans, loanAges.contains(r.age), ca <= xiCA + loanMax, level <= myLevel * loanLevelMax { return .loan }
        return nil
    }

    /// Your starters' average CA (the best 11 of the squad when the tactic has no starters).
    public static func startersCA(_ report: SquadReport) -> Double {
        var cas = report.slots.compactMap(\.starter).map { Double($0.ca) }
        if cas.isEmpty { cas = report.squad.map { Double($0.ca) }.sorted(by: >).prefix(11).map { $0 } }
        return cas.isEmpty ? 0 : cas.reduce(0, +) / Double(cas.count)
    }
}
