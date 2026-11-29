import PitchsideCore
import SwiftUI

/// A player's club career by season, and his latest matches, from the imported save.
struct CareerCard: View {
    let uid: UInt32
    let stats: SaveStats
    @State private var showAll = false

    var body: some View {
        let seasons = (stats.career[uid] ?? []).filter { $0.group == "club" }.sorted { ($0.year, $0.club) > ($1.year, $1.club) }
        let current = stats.current[uid]
        let recent = stats.matches[uid] ?? []
        if !seasons.isEmpty || current != nil || !recent.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Career").font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                    GridRow {
                        ForEach(["Season", "Club", "Apps", "Gls", "Ast", "Rating"], id: \.self) {
                            Text($0).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if let current, current.line.apps > 0 {
                        row("This season", current.club, current.line)
                    }
                    ForEach(showAll ? seasons : Array(seasons.prefix(6))) { s in row(s.label, s.club, s.line) }
                    if let total = stats.careerTotal(uid), seasons.count > 1 {
                        Divider().gridCellColumns(6)
                        row("Career", "", total).fontWeight(.semibold)
                    }
                }
                if seasons.count > 6 {
                    Button(showAll ? "Show fewer" : "All \(seasons.count) seasons") { showAll.toggle() }
                        .buttonStyle(.link).font(.caption)
                }
                if !recent.isEmpty {
                    Text("Latest matches").font(.subheadline.weight(.semibold)).padding(.top, 4)
                    ForEach(recent.prefix(5)) { m in
                        HStack(spacing: 8) {
                            Text(m.date.map(DateText.dayMonth) ?? "—").monospacedDigit().foregroundStyle(.secondary)
                                .frame(width: 48, alignment: .leading)
                            Text(m.opponent).lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(m.minutes)′").monospacedDigit().foregroundStyle(.secondary)
                            if m.goals > 0 { Text("⚽︎\(m.goals > 1 ? "×\(m.goals)" : "")") }
                            if m.assists > 0 { Text("A\(m.assists > 1 ? "×\(m.assists)" : "")").foregroundStyle(.secondary) }
                            RatingText(rating: m.rating).frame(width: 36, alignment: .trailing)
                        }
                        .font(.callout)
                    }
                }
                Text("League, cup and continental matches, from the imported save \(stats.file).")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fmCard()
        }
    }

    @ViewBuilder
    private func row(_ season: String, _ club: String, _ l: SaveStats.Line) -> some View {
        GridRow {
            Text(season).monospacedDigit()
            Text(club).lineLimit(1)
            Text(l.subs > 0 ? "\(l.starts) (\(l.subs))" : "\(l.starts)").monospacedDigit()
            Text("\(l.goals)").monospacedDigit()
            Text("\(l.assists)").monospacedDigit()
            RatingText(rating: l.rated > 0 ? l.rating : 0)
        }
        .font(.callout)
    }
}
