import PitchsideCore
import SwiftUI

/// Your first team's played matches from the imported save, each with both teams' numbers and your
/// players' ratings.
struct MatchesView: View {
    @Environment(Store.self) private var store
    @State private var chosen: String?
    @State private var selection: UInt32?

    var body: some View {
        Group {
            if let s = store.saveStats {
                let played = s.fixtures.filter { $0.result != nil }.reversed()
                if played.isEmpty {
                    empty("No played matches in the save yet.")
                } else {
                    HSplitView {
                        List(Array(played), selection: $chosen) { f in
                            HStack(spacing: 8) {
                                ResultChip(result: f.result ?? "")
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(f.opponent).lineLimit(1)
                                    Text("\(DateText.dayMonth(f.date)) \(f.date.prefix(4)) · \(f.home ? "home" : "away")")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(f.goalsFor ?? 0)–\(f.goalsAgainst ?? 0)").monospacedDigit()
                            }
                            .tag(f.id)
                        }
                        .frame(minWidth: 240, idealWidth: 280, maxWidth: 360)
                        ScrollView {
                            if let f = played.first(where: { $0.id == (chosen ?? played.first?.id) }) {
                                MatchReportView(fixture: f, stats: s, selection: $selection).padding(16)
                            }
                        }
                        .frame(minWidth: 520)
                    }
                }
            } else {
                empty("Import your save (Home or Performance) to see match reports.")
            }
        }
        .navigationTitle("Matches")
        .profileInspector($selection)
    }

    private func empty(_ t: String) -> some View {
        Text(t).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One match: score, team numbers side by side, a verdict on the xG, and the line-up.
struct MatchReportView: View {
    @Environment(Store.self) private var store
    let fixture: SaveStats.Fixture
    let stats: SaveStats
    @Binding var selection: UInt32?

    var body: some View {
        let report = stats.reports.first { $0.date == fixture.date && $0.opponent == fixture.opponent }
        let lineup = lineup()
        VStack(alignment: .leading, spacing: 14) {
            header
            if let r = report {
                verdict(r)
                teamStats(r)
            } else {
                Text("The save no longer keeps the team numbers for this match.").foregroundStyle(.secondary)
            }
            if !lineup.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your players").font(.headline)
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                        GridRow {
                            ForEach(["Player", "Min", "Goals", "Assists", "Passes", "Rating"], id: \.self) {
                                Text($0).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        let best = lineup.map(\.match.rating).max() ?? 0
                        ForEach(lineup, id: \.uid) { l in
                            GridRow {
                                Button { selection = l.uid } label: {
                                    HStack(spacing: 4) {
                                        Text(l.name).lineLimit(1)
                                        if l.match.rating == best && best > 0 { Image(systemName: "star.fill").foregroundStyle(Theme.warn).font(.caption) }
                                    }
                                }
                                .buttonStyle(.plain)
                                Text("\(l.match.minutes)′").monospacedDigit().foregroundStyle(.secondary)
                                Text(l.match.goals > 0 ? "\(l.match.goals)" : "").monospacedDigit()
                                Text(l.match.assists > 0 ? "\(l.match.assists)" : "").monospacedDigit()
                                Text(l.match.passes > 0 ? "\(l.match.passesCompleted)/\(l.match.passes)" : "—").monospacedDigit()
                                    .foregroundStyle(.secondary)
                                RatingText(rating: l.match.rating)
                            }
                            .font(.callout)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fmCard()
            } else {
                Text("No player ratings kept for this match (the save keeps each player's last ~20 matches).")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var header: some View {
        let us = stats.club ?? store.myClub, them = fixture.opponent
        let (left, right) = fixture.home ? (us, them) : (them, us)
        let (lg, rg) = fixture.home ? (fixture.goalsFor ?? 0, fixture.goalsAgainst ?? 0) : (fixture.goalsAgainst ?? 0, fixture.goalsFor ?? 0)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(left).font(.title2.weight(.semibold))
                Text("\(lg) – \(rg)").font(.title.weight(.bold)).monospacedDigit()
                Text(right).font(.title2.weight(.semibold))
                ResultChip(result: fixture.result ?? "")
            }
            Text([Ages.date(fixture.date).map { $0.formatted(.dateTime.weekday(.wide).day().month(.wide).year()) },
                  fixture.competition.isEmpty ? nil : fixture.competition].compactMap { $0 }.joined(separator: " · "))
                .foregroundStyle(.secondary)
        }
    }

    private func verdict(_ r: SaveStats.Report) -> some View {
        let them = r.them?.xg ?? 0, diff = r.us.xg - them
        let gf = fixture.goalsFor ?? 0, ga = fixture.goalsAgainst ?? 0
        let text: String
        switch (fixture.result ?? "", diff) {
        case ("W", let d) where d >= 0.5: text = "Deserved win: you created the better chances."
        case ("W", let d) where d <= -0.5: text = "Lucky win: they created the better chances."
        case ("L", let d) where d >= 0.5: text = "Unlucky: you created the better chances but lost."
        case ("L", let d) where d <= -0.5: text = "Deserved defeat: they created the better chances."
        case ("D", let d) where abs(d) >= 0.7: text = d > 0 ? "Should have won: much the better chances." : "Got away with a draw."
        default: text = "Even on chances."
        }
        return Label("\(text) xG \(String(format: "%.2f", r.us.xg))–\(String(format: "%.2f", them)), goals \(gf)–\(ga).",
                     systemImage: "scope")
            .foregroundStyle(text.hasPrefix("Deserved win") || text.hasPrefix("Unlucky") || text.hasPrefix("Should") ? Theme.good
                             : text.hasPrefix("Lucky") || text.hasPrefix("Deserved defeat") || text.hasPrefix("Got away") ? Theme.warn : Theme.ink)
    }

    private func teamStats(_ r: SaveStats.Report) -> some View {
        let t = r.them
        func pct(_ a: Int, _ b: Int) -> Double { b > 0 ? Double(a) / Double(b) * 100 : 0 }
        let rows: [(String, Double, Double?, Int)] = [
            ("Possession %", Double(r.us.possession), t.map { Double($0.possession) }, 0),
            ("Shots", Double(r.us.shots), t.map { Double($0.shots) }, 0),
            ("On target", Double(r.us.onTarget), t.map { Double($0.onTarget) }, 0),
            ("xG", r.us.xg, t?.xg, 2),
            ("Clear-cut chances", Double(r.us.chances), t.map { Double($0.chances) }, 0),
            ("Pass completion %", pct(r.us.passesCompleted, r.us.passes), t.map { pct($0.passesCompleted, $0.passes) }, 0),
            ("Corners", Double(r.us.corners), t.map { Double($0.corners) }, 0),
            ("Tackles won", Double(r.us.tacklesWon), t.map { Double($0.tacklesWon) }, 0),
            ("Crosses completed", Double(r.us.crossesCompleted), t.map { Double($0.crossesCompleted) }, 0),
            ("Fouls", Double(r.us.fouls), t.map { Double($0.fouls) }, 0),
            ("Yellow cards", Double(r.us.yellow), t.map { Double($0.yellow) }, 0),
            ("Distance (km)", r.us.km, t?.km, 1),
        ]
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(stats.club ?? "Us").font(.caption.weight(.semibold)).foregroundStyle(Theme.info)
                Spacer()
                Text(fixture.opponent).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            ForEach(rows, id: \.0) { row in
                CompareBar(title: row.0, us: row.1, them: row.2, digits: row.3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fmCard()
    }

    private struct Line { let uid: UInt32; let name: String; let match: SaveStats.Match }

    private func lineup() -> [Line] {
        var out: [Line] = []
        for (uid, ms) in stats.matches {
            if let m = ms.first(where: { $0.date == fixture.date && $0.opponent == fixture.opponent }), m.minutes > 0 {
                out.append(Line(uid: uid, name: "", match: m))
            }
        }
        let ids = Set(out.map(\.uid))
        let names = Dictionary(store.allPlayers.filter { ids.contains($0.id) }.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        return out.map { Line(uid: $0.uid, name: names[$0.uid] ?? "Player \($0.uid)", match: $0.match) }
            .sorted { ($0.match.minutes, $0.match.rating) > ($1.match.minutes, $1.match.rating) }
    }
}

/// Two teams' values for one stat, as a split bar.
struct CompareBar: View {
    let title: String
    let us: Double
    let them: Double?
    let digits: Int

    var body: some View {
        let t = them ?? 0
        let share = us + t > 0 ? us / (us + t) : 0.5
        VStack(spacing: 2) {
            HStack {
                Text(String(format: "%.\(digits)f", us)).monospacedDigit().fontWeight(us > t ? .semibold : .regular)
                Spacer()
                Text(title).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(them.map { String(format: "%.\(digits)f", $0) } ?? "—").monospacedDigit().fontWeight(t > us ? .semibold : .regular)
            }
            .font(.callout)
            GeometryReader { g in
                HStack(spacing: 2) {
                    Capsule().fill(Theme.info).frame(width: max(2, (g.size.width - 2) * share))
                    Capsule().fill(Color.secondary.opacity(0.35))
                }
            }
            .frame(height: 5)
        }
    }
}
