import PitchsideCore
import SwiftUI

// The imported save, league tables, bid signals and preset effectiveness: everything built on top of a
// scan and a save. Stored properties live in Store.swift.
extension Store {
    /// Learns nationality and league names from the scan whenever a scan and a save are both loaded.
    func learnSaveNames() {
        guard let s = saveStats, let file = lastScanFile, file.meta.plugin != "save" else { return }
        var n = saveNames
        n.learn(players: file.players, stats: s)
        if n != saveNames { saveNames = n; n.save() }
    }

    /// Bid signals and signing rules for every list (needs the save for clauses, nationality and club country).
    func refreshBidContext() {
        var c = BidContext()
        c.gameDate = currentGameDate
        if let s = saveStats {
            c.clauses = s.clauses
            c.clubCountry = saveNames.country(ofClub: s.clubUid, in: s)
            saveLeagueCountry = saveNames.divisionCountries(in: s)
        } else {
            saveLeagueCountry = [:]
        }
        if c.clubCountry == nil {
            // No save: assume the country most of your squad is from is where the club is (good enough for
            // lower-league British clubs, which is where the rules bite).
            let nats = squadRows.compactMap(\.person.nat)
            c.clubCountry = Dictionary(grouping: nats, by: { $0 }).max { $0.value.count < $1.value.count }?.key
        }
        c.lastSeason = leagueLast
        let symbol = currency.symbol, r = rate
        c.formatMoney = { Money.format($0, symbol: symbol, perGbp: r) }
        ScoutContext.bid = c
    }

    /// Builds the league indexes when the scan or the imported save changes (players are grouped by
    /// their current division from the scan).
    func rebuildLeague() {
        guard let s = saveStats, !allPlayers.isEmpty, let keys = meta?.positionKeys else { return }
        let key = "\(allPlayers.count)-\(meta?.scannedAt ?? "")-\(s.exportedAt ?? "")"
        guard key != leagueKey else { return }
        leagueKey = key
        let rows = allPlayers
        Task.detached(priority: .utility) {
            let started = Date()
            let last = LeagueIndex(rows: rows, stats: s, season: .last, positionKeys: keys)
            let current = LeagueIndex(rows: rows, stats: s, season: .current, positionKeys: keys)
            let previous = LeagueIndex(rows: rows, stats: s, season: .previous, positionKeys: keys)
            _ = last.output(0)            // warm the output scores off the main thread
            Perf.log("league indexes", since: started, detail: "\(last.entries.count) players with last-season minutes")
            await MainActor.run {
                self.leagueLast = last
                self.leagueCurrent = current
                self.leaguePrevious = previous
                ScoutContext.lastSeason = last
                self.refreshBidContext()
                self.refilter()
            }
        }
    }

    func refreshEffectiveness() {
        var team: [String: Double]?
        if let s = saveStats {
            let key = s.exportedAt ?? s.file
            if teamPercentiles?.key != key {
                teamPercentiles = (key, Effectiveness.teamPercentiles(leagueAnalysis ?? LeagueAnalysis(stats: s)))
            }
            team = teamPercentiles?.value
        }
        presetEffect = Effectiveness.rate(presetFits, team: team)
    }

    /// A new save import: learn names, add second nationalities, rebuild the league tables.
    func saveStatsChanged() {
        learnSaveNames()
        leagueAnalysis = saveStats.map { s in Perf.measure("index league results") { LeagueAnalysis(stats: s) } }
        refreshEffectiveness()
        if lastFile != nil { rebuildRows() } else { rebuildLeague() }
    }
}
