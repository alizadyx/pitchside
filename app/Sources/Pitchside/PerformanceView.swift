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

/// Your squad's match stats from the matches FM keeps in memory, with notes on who stands out.
struct PerformanceView: View {
    @Environment(Store.self) private var store
    @State private var sort: [KeyPathComparator<PerfRow>] = [KeyPathComparator(\PerfRow.apps, order: .reverse)]
    @State private var selection: UInt32?

    var body: some View {
        let squad = store.squadRows
        Group {
            if store.myClub.isEmpty {
                empty("Set your club in Tactics & squad first.")
            } else if (store.meta?.matchStats ?? 0) == 0 {
                empty("No match stats in this scan. They come from the native reader: start FM with Pitchside's launch option, load your save and scan again.")
            } else {
                content(squad)
            }
        }
        .navigationTitle("Performance")
        .profileInspector($selection)
    }

    private func content(_ squad: [PlayerRow]) -> some View {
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
            Text("Totals over the matches FM keeps in memory for \(store.myClub), as of the last scan. Usually this season's recent games, not a full career.")
                .font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.vertical, 6)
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
