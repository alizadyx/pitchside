import PitchsideCore
import SwiftUI

/// One squad player's match stats, flattened so every column can sort.
struct PerfRow: Identifiable, Hashable {
    let id: UInt32
    let name: String
    let positions: String
    let apps: Int
    let goals: Int
    let assists: Int
    let xg: Double
    let xa: Double
    let shots: Int
    let onTarget: Int
    let passPct: Double      // -1 = none
    let km: Double           // per match, -1 = none
    let rating: Double       // 0 = none
    let condition: Int       // -1 = unknown

    init(_ r: PlayerRow) {
        let p = r.person
        id = r.id; name = r.name; positions = r.positions
        apps = p.apps ?? 0; goals = p.gls ?? 0; assists = p.ast ?? 0
        xg = p.xg ?? 0; xa = p.xa ?? 0; shots = p.sht ?? 0; onTarget = p.sot ?? 0
        passPct = Performance.passPct(p) ?? -1
        km = Performance.kmPerMatch(p) ?? -1
        rating = p.rat ?? 0
        condition = p.cond ?? -1
    }
}

/// Where the Performance numbers come from.
enum PerfSource: String, CaseIterable, Identifiable {
    case thisSeason = "This season", lastSeason = "Last season", career = "Career", memory = "Recent (live)"
    var id: String { rawValue }
}

/// Your squad's stats, from an imported save (season, career) or from FM's memory (recent matches),
/// with notes on who stands out.
struct PerformanceView: View {
    @Environment(Store.self) private var store
    @State private var sort: [KeyPathComparator<PerfRow>] = [KeyPathComparator(\PerfRow.apps, order: .reverse)]
    @State private var selection: UInt32?
    @AppStorage("perfSource") private var sourceRaw = PerfSource.thisSeason.rawValue

    var body: some View {
        let source = PerfSource(rawValue: sourceRaw) ?? .thisSeason
        VStack(spacing: 0) {
            SaveImportBar(source: $sourceRaw)
            Divider()
            if store.myClub.isEmpty {
                empty("Set your club in Tactics & squad first.")
            } else if source == .memory && (store.meta?.matchStats ?? 0) == 0 {
                empty("No live match stats in this scan. They come from the native reader and only cover matches played since the save was loaded. Season and career stats come from an imported save.")
            } else if source != .memory && store.saveStats == nil {
                empty("Import your save to see this season's and career stats. Pitchside reads them from the .fm file; the save isn't changed.")
            } else {
                content(rows(source), source: source)
            }
        }
        .navigationTitle("Performance")
        .profileInspector($selection)
    }

    /// The squad with the chosen stats in the match-stat fields.
    private func rows(_ source: PerfSource) -> [PlayerRow] {
        let squad = store.squadRows
        guard source != .memory, let s = store.saveStats else { return squad }
        return squad.map { r in
            var p = r.person
            p.apps = nil; p.gls = nil; p.ast = nil; p.sht = nil; p.sot = nil; p.pas = nil; p.pcm = nil
            p.xg = nil; p.xa = nil; p.dst = nil; p.rat = nil
            let line: SaveStats.Line?
            switch source {
            case .thisSeason: line = s.current[r.id]?.line
            case .lastSeason: line = s.lastSeasonYear.flatMap { s.season(r.id, year: $0) }
            case .career: line = s.careerTotal(r.id)
            case .memory: line = nil
            }
            if let line { p = line.applied(to: p) }
            var x = r
            x.person = p
            return x
        }
    }

    private func content(_ squad: [PlayerRow], source: PerfSource) -> some View {
        let rows = squad.map(PerfRow.init).sorted(using: sort)
        let notes = Performance.notes(squad)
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
            table(rows)
            Text(footnote(source))
                .font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.vertical, 6)
        }
    }

    private func footnote(_ source: PerfSource) -> String {
        let save = store.saveStats.map { "save \($0.file)" + ($0.gameDate.map { ", game date \(DateText.dayMonth($0)) \($0.prefix(4))" } ?? "") } ?? ""
        switch source {
        case .thisSeason: return "All competitions this season, from the \(save). Import again after playing to update."
        case .lastSeason:
            let y = store.saveStats?.lastSeasonYear.map { String(format: "%d/%02d", $0, ($0 + 1) % 100) } ?? ""
            return "League, cup and continental matches in \(y), at any club, from the \(save)."
        case .career: return "League, cup and continental matches since your save began (FM keeps no stats from before it), from the \(save)."
        case .memory: return "Matches FM holds in memory for \(store.myClub), as of the last scan: only those played since the save was loaded."
        }
    }

    private func table(_ rows: [PerfRow]) -> some View {
        Table(rows, selection: $selection, sortOrder: $sort) {
            Group {
                TableColumn("Name", value: \PerfRow.name) { r in Text(r.name).lineLimit(1) }
                    .width(min: 140, ideal: 180)
                TableColumn("Position", value: \PerfRow.positions) { r in
                    Text(r.positions).foregroundStyle(.secondary).lineLimit(1)
                }
                .width(min: 60, ideal: 90)
                TableColumn("Matches", value: \PerfRow.apps) { r in num(r.apps) }.width(min: 52, ideal: 60)
                TableColumn("Goals", value: \PerfRow.goals) { r in num(r.goals, show: r.apps > 0) }.width(min: 44, ideal: 50)
                TableColumn("Assists", value: \PerfRow.assists) { r in num(r.assists, show: r.apps > 0) }.width(min: 48, ideal: 54)
                TableColumn("xG", value: \PerfRow.xg) { r in dec(r.xg, show: r.apps > 0) }.width(min: 44, ideal: 50)
                TableColumn("xA", value: \PerfRow.xa) { r in dec(r.xa, show: r.apps > 0) }.width(min: 44, ideal: 50)
            }
            Group {
                TableColumn("Shots", value: \PerfRow.shots) { r in
                    Text(r.apps > 0 ? "\(r.shots) (\(r.onTarget))" : "—").monospacedDigit()
                        .help("Shots (on target)")
                }
                .width(min: 56, ideal: 66)
                TableColumn("Pass %", value: \PerfRow.passPct) { r in
                    Text(r.passPct >= 0 ? "\(Int(r.passPct.rounded()))%" : "—").monospacedDigit()
                }
                .width(min: 50, ideal: 56)
                TableColumn("Km/match", value: \PerfRow.km) { r in
                    Text(r.km >= 0 ? String(format: "%.1f", r.km) : "—").monospacedDigit()
                }
                .width(min: 60, ideal: 66)
                TableColumn("Av rating", value: \PerfRow.rating) { r in RatingText(rating: r.rating) }
                    .width(min: 60, ideal: 70)
                TableColumn("Condition", value: \PerfRow.condition) { r in
                    Text(r.condition >= 0 ? "\(r.condition)%" : "—").monospacedDigit()
                        .foregroundStyle(r.condition >= 0 ? FitnessColor.color(Fitness.conditionLevel(r.condition)) : Color.secondary)
                }
                .width(min: 64, ideal: 70)
            }
        }
    }

    private func num(_ v: Int, show: Bool = true) -> some View {
        Text(show ? "\(v)" : "—").monospacedDigit().foregroundStyle(show ? Theme.ink : Color.secondary)
    }

    private func dec(_ v: Double, show: Bool) -> some View {
        Text(show ? String(format: "%.2f", v) : "—").monospacedDigit().foregroundStyle(show ? Theme.ink : Color.secondary)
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

/// Source picker plus the save import button and its progress.
struct SaveImportBar: View {
    @Environment(Store.self) private var store
    @Binding var source: String

    var body: some View {
        HStack(spacing: 10) {
            Picker("", selection: $source) {
                ForEach(PerfSource.allCases) { Text($0.rawValue).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 420)
            Spacer(minLength: 8)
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
                Button(store.saveStats == nil ? "Import save…" : "Re-import…") { store.importSave() }
                    .help("Read season and career stats from an FM save (.fm). Save in FM first so the file is current.")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}
