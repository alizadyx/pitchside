import PitchsideCore
import SwiftUI

/// The start page: next match, recent form, squad fitness, who's playing well, shortlist alerts and how
/// fresh the data is.
struct HomeView: View {
    @Environment(Store.self) private var store
    @State private var selection: UInt32?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if store.myClub.isEmpty {
                    card("Get started", icon: "flag") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Scan your game (⌘R), then set your club in Tactics & squad. Import your save for season stats and fixtures.")
                                .foregroundStyle(.secondary)
                            Text("Game not running, or the reader not working after an FM update? Load everything from a save instead.")
                                .foregroundStyle(.secondary)
                            Button("Load everything from a save…") { store.importSave(everything: true) }
                                .disabled(store.saveImport != nil)
                        }
                    }
                } else {
                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 14) {
                            nextMatch
                            form
                        }
                        .frame(maxWidth: .infinity)
                        VStack(alignment: .leading, spacing: 14) {
                            fitness
                        }
                        .frame(maxWidth: .infinity)
                    }
                    HStack(alignment: .top, spacing: 14) {
                        standouts.frame(maxWidth: .infinity)
                        shortlistWatch.frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: 1100, alignment: .leading)
        }
        .navigationTitle("Home")
        .profileInspector($selection)
    }

    // MARK: header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.myClub.isEmpty ? "Pitchside" : store.myClub).font(.largeTitle.weight(.semibold))
                Text(freshness).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            SaveImportControl()
            Button { store.scan() } label: { Label("Scan", systemImage: "arrow.clockwise") }
                .disabled(store.isBusy)
                .help("Read the game again (⌘R)")
        }
    }

    private var freshness: String {
        var parts: [String] = []
        if let g = store.currentGameDate, let d = Ages.date(g) {
            parts.append(d.formatted(.dateTime.day().month(.wide).year()))
        }
        if let t = store.lastScanDate {
            parts.append("scanned " + t.formatted(.relative(presentation: .named)))
        }
        if let s = store.saveStats, let g = s.gameDate {
            let behind = store.meta?.gameDate.map { $0 > g } ?? false
            parts.append("save from \(DateText.dayMonth(g))" + (behind ? " (older than the scan: re-import)" : ""))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: next match and form

    private var nextMatch: some View {
        card("Next match", icon: "sportscourt") {
            if let s = store.saveStats, let f = store.nextFixture {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(f.opponent).font(.title2.weight(.semibold))
                        Text(f.home ? "home" : "away").foregroundStyle(.secondary)
                    }
                    Text([dateLine(f), f.competition.isEmpty ? nil : f.competition].compactMap { $0 }.joined(separator: " · "))
                        .foregroundStyle(.secondary)
                    let after = s.fixtures.filter { !$0.played && $0.date > f.date }.prefix(3)
                    if !after.isEmpty {
                        Divider().padding(.vertical, 2)
                        ForEach(Array(after)) { g in
                            HStack {
                                Text(DateText.dayMonth(g.date)).monospacedDigit().foregroundStyle(.secondary)
                                    .frame(width: 52, alignment: .leading)
                                Text(g.opponent).lineLimit(1)
                                Spacer()
                                Text(g.home ? "H" : "A").foregroundStyle(.secondary)
                            }
                            .font(.callout)
                        }
                    }
                }
            } else {
                Text(store.saveStats == nil ? "Import your save to see your fixtures." : "No fixtures ahead in the save.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func dateLine(_ f: SaveStats.Fixture) -> String {
        guard let d = Ages.date(f.date) else { return f.date }
        var s = d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        if let t = f.time { s += " \(t)" }
        if let today = store.currentGameDate.flatMap(Ages.date) {
            let days = Int((d.timeIntervalSince(today) / 86_400).rounded())
            s += days <= 0 ? " · today" : days == 1 ? " · tomorrow" : " · in \(days) days"
        }
        return s
    }

    private var form: some View {
        card("Recent results", icon: "list.number") {
            let results = store.saveStats?.recentResults(6) ?? []
            if results.isEmpty {
                Text(store.saveStats == nil ? "Import your save to see results." : "No results in the save yet.")
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        ForEach(results) { f in ResultChip(result: f.result ?? "") }
                    }
                    ForEach(results.reversed()) { f in
                        HStack {
                            Text(DateText.dayMonth(f.date)).monospacedDigit().foregroundStyle(.secondary)
                                .frame(width: 52, alignment: .leading)
                            Text(f.opponent).lineLimit(1)
                            Text(f.home ? "H" : "A").foregroundStyle(.secondary)
                            Spacer()
                            Text("\(f.goalsFor ?? 0)–\(f.goalsAgainst ?? 0)").monospacedDigit()
                        }
                        .font(.callout)
                    }
                }
            }
        }
    }

    // MARK: fitness

    private var fitness: some View {
        let squad = store.squadRows
        let today = store.meta?.gameDate
        let injured = squad.filter { Fitness.isInjured($0.person, today: today) }
            .sorted { (Fitness.daysOut($0.person, today: today) ?? 0) > (Fitness.daysOut($1.person, today: today) ?? 0) }
        let tired = squad.filter { !Fitness.isInjured($0.person, today: today) && ($0.person.cond ?? 100) < 80 }
            .sorted { ($0.person.cond ?? 0) < ($1.person.cond ?? 0) }
        let rusty = squad.filter { ($0.person.shp ?? 100) < 50 && $0.ca >= (squad.map(\.ca).sorted(by: >).dropFirst(10).first ?? 0) }
            .sorted { ($0.person.shp ?? 0) < ($1.person.shp ?? 0) }
        return card("Squad fitness", icon: "heart.text.square") {
            if store.meta?.fitness != true {
                Text("Condition and injuries come from the native reader: start FM with Pitchside's launch option and scan.")
                    .foregroundStyle(.secondary)
            } else if injured.isEmpty && tired.isEmpty && rusty.isEmpty {
                Label("Everyone is fit and sharp.", systemImage: "checkmark.circle").foregroundStyle(Theme.good)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    if !injured.isEmpty {
                        group("Injured", injured.prefix(6).map { r in
                            (r, "back by " + (r.person.injr.map(DateText.dayMonth) ?? "?"), Theme.bad)
                        })
                    }
                    if !tired.isEmpty {
                        group("Low condition", tired.prefix(6).map { r in (r, "\(r.person.cond ?? 0)%", Theme.warn) })
                    }
                    if !rusty.isEmpty {
                        group("Short of sharpness (top 11 by ability)", rusty.prefix(6).map { r in
                            (r, "\(r.person.shp ?? 0)% sharp", Theme.fair)
                        })
                    }
                }
            }
        }
    }

    private func group(_ title: String, _ tuples: [(PlayerRow, String, Color)]) -> some View {
        let items = tuples.map { HomeItem(row: $0.0, detail: $0.1, color: $0.2) }
        return VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(items) { item in
                Button { selection = item.row.id } label: {
                    HStack {
                        Text(item.row.name).lineLimit(1)
                        Text(item.row.positions).foregroundStyle(.tertiary).lineLimit(1)
                        Spacer()
                        Text(item.detail).foregroundStyle(item.color).monospacedDigit()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(.callout)
            }
        }
    }

    // MARK: standouts

    private var standouts: some View {
        let s = store.saveStats
        let current = store.squadRows.map { r in Performance.Entry(row: r, line: s?.current[r.id]?.line ?? SaveStats.Line()) }
        let useCurrent = current.contains { $0.line.apps >= 3 }
        let entries = useCurrent ? current : store.squadRows.map { r in
            Performance.Entry(row: r, line: s?.lastSeasonYear.flatMap { s?.season(r.id, year: $0) } ?? SaveStats.Line())
        }
        let notes = Array(Performance.notes(.overview, entries).prefix(5))
        return card(useCurrent ? "Standouts this season" : "Standouts last season", icon: "star") {
            if s == nil {
                Text("Import your save to see who's playing well.").foregroundStyle(.secondary)
            } else if notes.isEmpty {
                Text("Not enough matches yet.").foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(notes) { n in
                        Button { selection = n.player } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Circle().fill(n.tone == .bad ? Theme.bad : n.tone == .good ? Theme.good : Theme.info)
                                    .frame(width: 7, height: 7)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(n.name).font(.callout.weight(.semibold))
                                    Text(n.text).font(.callout).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: shortlist

    private var shortlistWatch: some View {
        let today = store.currentGameDate
        let soon = today.flatMap(Ages.date).map { Calendar.current.date(byAdding: .month, value: 6, to: $0)! }
        let alerts: [(PlayerRow, String, Color)] = store.shortlist.compactMap { store.playerById[$0] }.sorted { $0.name < $1.name }.compactMap { r in
            let p = r.person
            if (p.club ?? "").isEmpty { return (r, "free agent", Theme.good) }
            if p.lst == true { return (r, "transfer listed", Theme.good) }
            if let e = p.exp, let d = Ages.date(e), let soon, d <= soon { return (r, "contract ends \(DateText.dayMonth(e))", Theme.info) }
            if let d = Fitness.daysOut(p, today: store.meta?.gameDate) { return (r, "injured, \(d) days", Theme.bad) }
            return nil
        }
        return card("Shortlist watch", icon: "binoculars") {
            if store.shortlist.isEmpty {
                Text("Star players in any list to follow them here.").foregroundStyle(.secondary)
            } else if alerts.isEmpty {
                Text("Nothing new on your \(store.shortlist.count) shortlisted players.").foregroundStyle(.secondary)
            } else {
                group("Worth a look", Array(alerts.prefix(10)))
            }
        }
    }

    // MARK: card

    private func card<Content: View>(_ title: String, icon: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.headline)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fmCard()
    }
}

/// A W / D / L square.
struct ResultChip: View {
    let result: String
    var body: some View {
        Text(result)
            .font(.caption.weight(.bold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(RoundedRectangle(cornerRadius: 5).fill(result == "W" ? Theme.good : result == "L" ? Theme.bad : Color.gray))
    }
}

/// One player line on Home: who, what, in which colour.
struct HomeItem: Identifiable {
    var id: UInt32 { row.id }
    let row: PlayerRow
    let detail: String
    let color: Color
}
