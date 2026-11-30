import PitchsideCore
import SwiftUI

/// Where the Performance numbers come from.
enum PerfSource: String, CaseIterable, Identifiable {
    case thisSeason = "This season", lastSeason = "Last season", career = "Career", memory = "Recent (live)"
    var id: String { rawValue }
}

/// One squad player's stats, flattened so every column can sort. Missing values are -1 and show as "—".
struct PerfRow: Identifiable, Hashable {
    let id: UInt32
    let name: String
    let positions: String
    let line: SaveStats.Line
    let condition: Int

    init(_ e: Performance.Entry) {
        id = e.row.id; name = e.row.name; positions = e.row.positions; line = e.line
        condition = e.row.person.cond ?? -1
    }

    static func == (a: PerfRow, b: PerfRow) -> Bool { a.id == b.id && a.line == b.line }
    func hash(into h: inout Hasher) { h.combine(id) }

    private func o(_ v: Double?) -> Double { v ?? -1 }
    private func p90(_ x: Double) -> Double { o(line.per90(x)) }

    // Overview
    var apps: Int { line.apps }
    var minutes: Int { line.minutes }
    var goals: Int { line.goals }
    var assists: Int { line.assists }
    var xgi: Double { line.apps > 0 ? line.xgi : -1 }
    var rating: Double { line.rated > 0 ? line.rating : -1 }
    var pom: Int { line.pom }
    // Attacking
    var g90: Double { p90(Double(line.goals)) }
    var xg: Double { line.apps > 0 ? line.xg : -1 }
    var xg90: Double { p90(line.xg) }
    var gMinusXg: Double { line.apps > 0 ? line.goalsMinusXg : -99 }
    var shots90: Double { p90(Double(line.shots)) }
    var shotAcc: Double { o(line.shotAccuracy) }
    var conversion: Double { o(line.conversion) }
    var minPerGoal: Double { o(line.minutesPerGoal) }
    // Creating
    var a90: Double { p90(Double(line.assists)) }
    var xa: Double { line.apps > 0 ? line.xa : -1 }
    var xa90: Double { p90(line.xa) }
    var xgi90: Double { p90(line.xgi) }
    var kp90: Double { p90(Double(line.keyPasses)) }
    var ccc: Int { line.cccCreated }
    var crossPct: Double { o(line.crossPct) }
    var drib90: Double { p90(Double(line.dribbles)) }
    var passPct: Double { o(line.passPct) }
    // Defending
    var tkl90: Double { p90(Double(line.tacklesWon)) }
    var tklPct: Double { o(line.tacklePct) }
    var int90: Double { p90(Double(line.interceptions)) }
    var hdrPct: Double { o(line.headerPct) }
    var clr90: Double { p90(Double(line.clearances)) }
    var blk90: Double { p90(Double(line.blocks)) }
    var won90: Double { p90(Double(line.possessionWon)) }
    var mistakes: Int { line.mistakes }
    // Goalkeeping
    var cleanSheets: Int { line.cleanSheets }
    var conceded90: Double { p90(Double(line.goalsAllowed)) }
    var savePct: Double { o(line.savePct) }
    var xgPrevented: Double { line.apps > 0 ? line.xgPrevented : -99 }
}

/// Your squad's stats, from an imported save (season, career) or from FM's memory (recent matches),
/// in five views, each with notes on who stands out.
struct PerformanceView: View {
    @Environment(Store.self) private var store
    @State private var sort: [KeyPathComparator<PerfRow>] = [KeyPathComparator(\PerfRow.minutes, order: .reverse)]
    @State private var selection: UInt32?
    @AppStorage("perfSource") private var sourceRaw = PerfSource.thisSeason.rawValue
    @AppStorage("perfTab") private var tabRaw = Performance.Tab.overview.rawValue

    var body: some View {
        let source = PerfSource(rawValue: sourceRaw) ?? .thisSeason
        let tab = Performance.Tab(rawValue: tabRaw) ?? .overview
        VStack(spacing: 0) {
            SaveImportBar(source: $sourceRaw, tab: $tabRaw)
            Divider()
            if store.myClub.isEmpty {
                empty("Set your club in Tactics & squad first.")
            } else if source == .memory && (store.meta?.matchStats ?? 0) == 0 {
                empty("No live match stats in this scan. They come from the native reader and only cover matches played since the save was loaded. Season and career stats come from an imported save.")
            } else if source != .memory && store.saveStats == nil {
                empty("Import your save to see this season's and career stats. Pitchside reads them from the .fm file; the save isn't changed.")
            } else if tab == .league {
                if source == .memory {
                    empty("League comparisons use season stats from the imported save: pick This season or Last season.")
                } else {
                    LeagueChartsView(season: source == .thisSeason ? .current : .last, selection: $selection)
                }
            } else {
                content(entries(source), source: source, tab: tab)
            }
        }
        .navigationTitle("Performance")
        .profileInspector($selection)
    }

    private func entries(_ source: PerfSource) -> [Performance.Entry] {
        let s = store.saveStats
        return store.squadRows.map { r in
            let line: SaveStats.Line?
            switch source {
            case .thisSeason: line = s?.current[r.id]?.line
            case .lastSeason: line = s?.lastSeasonYear.flatMap { s?.season(r.id, year: $0) }
            case .career: line = s?.careerTotal(r.id)
            case .memory: line = SaveStats.Line.from(r.person)
            }
            return Performance.Entry(row: r, line: line ?? SaveStats.Line())
        }
    }

    private func content(_ entries: [Performance.Entry], source: PerfSource, tab: Performance.Tab) -> some View {
        let shown = tab == .goalkeeping ? entries.filter { $0.row.isGoalkeeper } : entries
        let rows = shown.map(PerfRow.init).sorted(using: sort)
        let notes = Performance.notes(tab, shown)
        return VStack(alignment: .leading, spacing: 0) {
            if !notes.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(notes) { n in NoteCard(note: n) { selection = n.player } }
                    }
                    .padding(12)
                }
                Divider()
            }
            switch tab {
            case .overview: overview(rows)
            case .attacking: attacking(rows)
            case .creating: creating(rows)
            case .defending: defending(rows)
            case .goalkeeping: goalkeeping(rows)
            case .league: EmptyView()
            }
            Text(footnote(source, tab: tab))
                .font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.vertical, 6)
        }
    }

    // MARK: tables

    private func overview(_ rows: [PerfRow]) -> some View {
        Table(rows, selection: $selection, sortOrder: $sort) {
            Group {
                TableColumn("Name", value: \PerfRow.name) { r in Text(r.name).lineLimit(1) }.width(min: 140, ideal: 180)
                TableColumn("Position", value: \PerfRow.positions) { r in
                    Text(r.positions).foregroundStyle(.secondary).lineLimit(1)
                }
                .width(min: 60, ideal: 90)
                TableColumn("Matches", value: \PerfRow.apps) { r in
                    Text(r.line.subs > 0 ? "\(r.line.starts) (\(r.line.subs))" : "\(r.apps)").monospacedDigit()
                        .help("Starts (sub appearances)")
                }
                .width(min: 56, ideal: 64)
                TableColumn("Min", value: \PerfRow.minutes) { r in int(r.minutes, show: r.minutes > 0) }.width(min: 44, ideal: 52)
                TableColumn("Goals", value: \PerfRow.goals) { r in int(r.goals, show: r.apps > 0) }.width(min: 44, ideal: 50)
                TableColumn("Assists", value: \PerfRow.assists) { r in int(r.assists, show: r.apps > 0) }.width(min: 48, ideal: 54)
            }
            Group {
                TableColumn("xG+xA", value: \PerfRow.xgi) { r in num(r.xgi, 2) }.width(min: 50, ideal: 56)
                TableColumn("Av rating", value: \PerfRow.rating) { r in RatingText(rating: max(r.rating, 0)) }.width(min: 60, ideal: 68)
                TableColumn("PoM", value: \PerfRow.pom) { r in int(r.pom, show: r.apps > 0) }.width(min: 36, ideal: 42)
                TableColumn("Condition", value: \PerfRow.condition) { r in
                    Text(r.condition >= 0 ? "\(r.condition)%" : "—").monospacedDigit()
                        .foregroundStyle(r.condition >= 0 ? FitnessColor.color(Fitness.conditionLevel(r.condition)) : Color.secondary)
                }
                .width(min: 64, ideal: 70)
            }
        }
    }

    private func attacking(_ rows: [PerfRow]) -> some View {
        Table(rows, selection: $selection, sortOrder: $sort) {
            Group {
                TableColumn("Name", value: \PerfRow.name) { r in Text(r.name).lineLimit(1) }.width(min: 140, ideal: 180)
                TableColumn("Min", value: \PerfRow.minutes) { r in int(r.minutes, show: r.minutes > 0) }.width(min: 44, ideal: 52)
                TableColumn("Goals", value: \PerfRow.goals) { r in int(r.goals, show: r.apps > 0) }.width(min: 44, ideal: 50)
                TableColumn("Goals/90", value: \PerfRow.g90) { r in num(r.g90, 2) }.width(min: 56, ideal: 62)
                TableColumn("xG", value: \PerfRow.xg) { r in num(r.xg, 2) }.width(min: 44, ideal: 50)
                TableColumn("xG/90", value: \PerfRow.xg90) { r in num(r.xg90, 2) }.width(min: 48, ideal: 54)
            }
            Group {
                TableColumn("G − xG", value: \PerfRow.gMinusXg) { r in signed(r.gMinusXg, help: "Goals minus expected goals: above 0 is finishing better than his chances") }
                    .width(min: 52, ideal: 58)
                TableColumn("Shots/90", value: \PerfRow.shots90) { r in num(r.shots90, 1) }.width(min: 56, ideal: 62)
                TableColumn("On target", value: \PerfRow.shotAcc) { r in pct(r.shotAcc) }.width(min: 60, ideal: 66)
                TableColumn("Conversion", value: \PerfRow.conversion) { r in pct(r.conversion) }.width(min: 68, ideal: 74)
                TableColumn("Min/goal", value: \PerfRow.minPerGoal) { r in num(r.minPerGoal, 0) }.width(min: 56, ideal: 62)
            }
        }
    }

    private func creating(_ rows: [PerfRow]) -> some View {
        Table(rows, selection: $selection, sortOrder: $sort) {
            Group {
                TableColumn("Name", value: \PerfRow.name) { r in Text(r.name).lineLimit(1) }.width(min: 140, ideal: 180)
                TableColumn("Min", value: \PerfRow.minutes) { r in int(r.minutes, show: r.minutes > 0) }.width(min: 44, ideal: 52)
                TableColumn("Assists", value: \PerfRow.assists) { r in int(r.assists, show: r.apps > 0) }.width(min: 48, ideal: 54)
                TableColumn("Assists/90", value: \PerfRow.a90) { r in num(r.a90, 2) }.width(min: 64, ideal: 70)
                TableColumn("xA", value: \PerfRow.xa) { r in num(r.xa, 2) }.width(min: 44, ideal: 50)
                TableColumn("xA/90", value: \PerfRow.xa90) { r in num(r.xa90, 2) }.width(min: 48, ideal: 54)
            }
            Group {
                TableColumn("xG+xA/90", value: \PerfRow.xgi90) { r in num(r.xgi90, 2) }.width(min: 62, ideal: 68)
                TableColumn("Key passes/90", value: \PerfRow.kp90) { r in num(r.kp90, 1) }.width(min: 80, ideal: 88)
                TableColumn("Chances created", value: \PerfRow.ccc) { r in int(r.ccc, show: r.apps > 0) }.width(min: 90, ideal: 100)
                TableColumn("Cross %", value: \PerfRow.crossPct) { r in pct(r.crossPct) }.width(min: 54, ideal: 60)
                TableColumn("Dribbles/90", value: \PerfRow.drib90) { r in num(r.drib90, 1) }.width(min: 70, ideal: 76)
                TableColumn("Pass %", value: \PerfRow.passPct) { r in pct(r.passPct) }.width(min: 50, ideal: 56)
            }
        }
    }

    private func defending(_ rows: [PerfRow]) -> some View {
        Table(rows, selection: $selection, sortOrder: $sort) {
            Group {
                TableColumn("Name", value: \PerfRow.name) { r in Text(r.name).lineLimit(1) }.width(min: 140, ideal: 180)
                TableColumn("Position", value: \PerfRow.positions) { r in
                    Text(r.positions).foregroundStyle(.secondary).lineLimit(1)
                }
                .width(min: 60, ideal: 90)
                TableColumn("Min", value: \PerfRow.minutes) { r in int(r.minutes, show: r.minutes > 0) }.width(min: 44, ideal: 52)
                TableColumn("Tackles won/90", value: \PerfRow.tkl90) { r in num(r.tkl90, 1) }.width(min: 86, ideal: 94)
                TableColumn("Tackle %", value: \PerfRow.tklPct) { r in pct(r.tklPct) }.width(min: 58, ideal: 64)
                TableColumn("Interceptions/90", value: \PerfRow.int90) { r in num(r.int90, 1) }.width(min: 96, ideal: 104)
            }
            Group {
                TableColumn("Headers won", value: \PerfRow.hdrPct) { r in pct(r.hdrPct) }.width(min: 76, ideal: 82)
                TableColumn("Clearances/90", value: \PerfRow.clr90) { r in num(r.clr90, 1) }.width(min: 84, ideal: 90)
                TableColumn("Blocks/90", value: \PerfRow.blk90) { r in num(r.blk90, 1) }.width(min: 62, ideal: 68)
                TableColumn("Ball won/90", value: \PerfRow.won90) { r in num(r.won90, 1) }.width(min: 70, ideal: 76)
                TableColumn("Mistakes", value: \PerfRow.mistakes) { r in
                    Text(r.apps > 0 ? "\(r.mistakes)" : "—").monospacedDigit()
                        .foregroundStyle(r.mistakes >= 2 ? Theme.bad : r.apps > 0 ? Theme.ink : Color.secondary)
                        .help("Mistakes leading to a goal")
                }
                .width(min: 56, ideal: 62)
            }
        }
    }

    private func goalkeeping(_ rows: [PerfRow]) -> some View {
        Table(rows, selection: $selection, sortOrder: $sort) {
            Group {
                TableColumn("Name", value: \PerfRow.name) { r in Text(r.name).lineLimit(1) }.width(min: 140, ideal: 180)
                TableColumn("Matches", value: \PerfRow.apps) { r in int(r.apps, show: true) }.width(min: 56, ideal: 64)
                TableColumn("Min", value: \PerfRow.minutes) { r in int(r.minutes, show: r.minutes > 0) }.width(min: 44, ideal: 52)
                TableColumn("Clean sheets", value: \PerfRow.cleanSheets) { r in int(r.cleanSheets, show: r.apps > 0) }
                    .width(min: 76, ideal: 82)
                TableColumn("Conceded/90", value: \PerfRow.conceded90) { r in num(r.conceded90, 2) }.width(min: 76, ideal: 82)
            }
            Group {
                TableColumn("Save %", value: \PerfRow.savePct) { r in pct(r.savePct) }.width(min: 54, ideal: 60)
                TableColumn("xG prevented", value: \PerfRow.xgPrevented) { r in signed(r.xgPrevented, help: "Goals he stopped beyond what the shots he faced were expected to produce") }
                    .width(min: 76, ideal: 84)
                TableColumn("Mistakes", value: \PerfRow.mistakes) { r in int(r.mistakes, show: r.apps > 0) }.width(min: 56, ideal: 62)
                TableColumn("Pass %", value: \PerfRow.passPct) { r in pct(r.passPct) }.width(min: 50, ideal: 56)
                TableColumn("Av rating", value: \PerfRow.rating) { r in RatingText(rating: max(r.rating, 0)) }.width(min: 60, ideal: 68)
            }
        }
    }

    // MARK: cells

    private func int(_ v: Int, show: Bool) -> some View {
        Text(show ? "\(v)" : "—").monospacedDigit().foregroundStyle(show ? Theme.ink : Color.secondary)
    }

    private func num(_ v: Double, _ digits: Int) -> some View {
        Text(v >= 0 ? String(format: "%.\(digits)f", v) : "—").monospacedDigit()
            .foregroundStyle(v >= 0 ? Theme.ink : Color.secondary)
    }

    private func pct(_ v: Double) -> some View {
        Text(v >= 0 ? "\(Int(v.rounded()))%" : "—").monospacedDigit().foregroundStyle(v >= 0 ? Theme.ink : Color.secondary)
    }

    /// A +/- figure; -99 means none.
    private func signed(_ v: Double, help: String) -> some View {
        let show = v > -99
        return Text(show ? String(format: "%+.1f", v) : "—").monospacedDigit()
            .foregroundStyle(!show ? Color.secondary : v >= 1 ? Theme.good : v <= -1 ? Theme.bad : Theme.ink)
            .help(help)
    }

    private func footnote(_ source: PerfSource, tab: Performance.Tab) -> String {
        let save = store.saveStats.map { "save \($0.file)" } ?? ""
        let base: String
        switch source {
        case .thisSeason: base = "All competitions this season, from the \(save). Import again after playing to update."
        case .lastSeason:
            let y = store.saveStats?.lastSeasonYear.map { String(format: "%d/%02d", $0, ($0 + 1) % 100) } ?? ""
            base = "League, cup and continental matches in \(y), at any club, from the \(save)."
        case .career: base = "League, cup and continental matches since your save began (FM keeps no stats from before it), from the \(save)."
        case .memory: base = "Matches FM holds in memory for \(store.myClub), as of the last scan: only those played since the save was loaded. No minutes, so no per-90 figures."
        }
        return tab == .overview || source == .memory ? base : base + " Per-90 leaders need 450 minutes."
    }

    private func empty(_ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.bar.doc.horizontal").font(.largeTitle).foregroundStyle(.tertiary)
            Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct RatingText: View {
    let rating: Double
    var body: some View {
        if rating > 0 {
            Text(String(format: "%.2f", rating)).monospacedDigit()
                .foregroundStyle(FitnessColor.color(Performance.ratingLevel(rating)))
        } else {
            Text("—").foregroundStyle(.tertiary)
        }
    }
}

/// A short note about one player; click to open his profile.
struct NoteCard: View {
    let note: Performance.Note
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 7, height: 7)
                    Text(note.name).font(.callout.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                }
                Text(note.text).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
            .frame(width: 220, alignment: .leading)
            .fmCard(padding: 10)
        }
        .buttonStyle(.plain)
    }

    private var color: Color {
        switch note.tone {
        case .good: Theme.good
        case .bad: Theme.bad
        case .info: Theme.info
        }
    }
}

/// Source and view pickers, plus the save import button and its progress.
struct SaveImportBar: View {
    @Environment(Store.self) private var store
    @Binding var source: String
    @Binding var tab: String

    var body: some View {
        HStack(spacing: 10) {
            Picker("", selection: $source) {
                ForEach(PerfSource.allCases) { Text($0.rawValue).tag($0.rawValue) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Picker("", selection: $tab) {
                ForEach(Performance.Tab.allCases) { Text($0.rawValue).tag($0.rawValue) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Spacer(minLength: 8)
            SaveImportControl()
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

/// The save import button, its progress, and which save is loaded. Used on Performance and Home.
struct SaveImportControl: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 8) {
            if let job = store.saveImport {
                ProgressView(value: job.progress).frame(width: 120)
                Text(job.message).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            } else {
                if let e = store.saveImportError {
                    Label(e, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.bad)
                        .lineLimit(2).help(e)
                } else if let s = store.saveStats {
                    Text("Save: \(s.file)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        .help("Imported \(s.exportedAt ?? "") · FM build \(s.build)")
                }
                Menu(store.saveStats == nil ? "Import save…" : "Re-import…") {
                    Button("Import stats from a save…") { store.importSave() }
                    Button("Re-import anyway…") { store.importSave(force: true) }
                    Button("Load everything from a save (no game needed)…") { store.importSave(everything: true) }
                        .help("Replaces the scan with the save's players and staff. No live fitness, injuries or hidden values from memory.")
                } primaryAction: {
                    store.importSave()
                }
                .fixedSize()
                .help("Read season and career stats from an FM save (.fm). Save in FM first so the file is current.")
            }
        }
    }
}
