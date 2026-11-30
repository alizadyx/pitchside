import Charts
import PitchsideCore
import SwiftUI

/// League analysis: the table on expected goals, your team against the league, style, squad gaps,
/// fixture difficulty and the players who would close the gaps. Everything comes from the imported save.
struct LeagueAnalysisView: View {
    @Environment(Store.self) private var store
    @AppStorage("analysisTab") private var tab = "Table"
    @State private var leagueKey = ""
    @State private var selection: UInt32?

    static let tabs = ["Table", "Team", "Style", "Squad", "Fixtures", "Scouting"]

    var body: some View {
        VStack(spacing: 0) {
            if let s = store.saveStats, let me = s.clubUid {
                let a = LeagueAnalysis(stats: s)
                let leagues = a.myLeagues()
                let chosen = chosenLeague(leagues, a: a, me: me)
                HStack(spacing: 10) {
                    Picker("", selection: $tab) { ForEach(Self.tabs, id: \.self) { Text($0).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer()
                    if ["Table", "Team", "Style"].contains(tab), !leagues.isEmpty {
                        Picker("", selection: Binding(get: { chosen.map { "\($0.season)|\($0.competition)" } ?? "" },
                                                      set: { leagueKey = $0 })) {
                            ForEach(leagues, id: \.season) { l in
                                Text("\(seasonLabel(l.season)) · \(competitionName(l.competition))").tag("\(l.season)|\(l.competition)")
                            }
                        }
                        .labelsHidden().fixedSize()
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch tab {
                        case "Team": if let c = chosen { TeamTab(a: a, me: me, season: c.season, competition: c.competition) }
                        case "Style": if let c = chosen { StyleTab(a: a, me: me, season: c.season, competition: c.competition) }
                        case "Squad": SquadTab(selection: $selection)
                        case "Fixtures": FixturesTab(a: a, me: me)
                        case "Scouting": ScoutingTab(selection: $selection)
                        default: if let c = chosen { TableTab(a: a, me: me, season: c.season, competition: c.competition) }
                        }
                    }
                    .padding(14)
                }
            } else {
                Text("Import your save (Home or Performance) to analyse your league.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("League analysis")
        .profileInspector($selection)
    }

    /// The league picked, else this season's once five rounds are played, else last season's.
    private func chosenLeague(_ leagues: [(season: Int, competition: Int)], a: LeagueAnalysis, me: Int) -> (season: Int, competition: Int)? {
        if let l = leagues.first(where: { "\($0.season)|\($0.competition)" == leagueKey }) { return l }
        if let cur = leagues.first, a.table(competition: cur.competition, season: cur.season).first(where: { $0.club == me })
            .map({ $0.all.played >= 5 }) == true { return cur }
        return leagues.dropFirst().first ?? leagues.first
    }

    private func seasonLabel(_ y: Int) -> String { String(format: "%d/%02d", y, (y + 1) % 100) }

    private func competitionName(_ c: Int) -> String {
        if let n = store.saveNames.competitions[c] { return n }
        if c == store.saveStats?.clubUid.flatMap({ store.saveStats?.clubs[$0]?.competition }),
           let d = store.squadRows.first(where: { !$0.division.isEmpty })?.division { return d }
        return "Competition \(c)"
    }
}

// MARK: - Table

private struct TableTab: View {
    @Environment(Store.self) private var store
    let a: LeagueAnalysis
    let me: Int
    let season: Int
    let competition: Int

    var body: some View {
        let rows = a.table(competition: competition, season: season)
        VStack(alignment: .leading, spacing: 10) {
            Text("League table and expected points").font(.headline)
            Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 4) {
                GridRow {
                    ForEach(["#", "Club", "P", "W", "D", "L", "GD", "Pts", "xG for", "xG agst", "xPts/g", "Pts/g", "Luck", "Home", "Away"], id: \.self) { h in
                        Text(h).font(.caption).foregroundStyle(.secondary).gridColumnAlignment(h == "Club" ? .leading : .trailing)
                    }
                }
                ForEach(Array(rows.enumerated()), id: \.element.club) { i, r in
                    let mine = r.club == me
                    GridRow {
                        Text("\(i + 1)").monospacedDigit().foregroundStyle(.secondary)
                        Text(r.name).lineLimit(1).fontWeight(mine ? .bold : .regular).foregroundStyle(mine ? Theme.info : Theme.ink)
                        Text("\(r.all.played)").monospacedDigit()
                        Text("\(r.all.won)").monospacedDigit()
                        Text("\(r.all.drawn)").monospacedDigit()
                        Text("\(r.all.lost)").monospacedDigit()
                        Text(String(format: "%+d", r.all.goalsFor - r.all.goalsAgainst)).monospacedDigit()
                        Text("\(r.all.points)").monospacedDigit().fontWeight(.semibold)
                        Text(r.statMatches > 0 ? String(format: "%.2f", r.xgFor / Double(r.statMatches)) : "—").monospacedDigit()
                        Text(r.statMatches > 0 ? String(format: "%.2f", r.xgAgainst / Double(r.statMatches)) : "—").monospacedDigit()
                        Text(r.statMatches > 0 ? String(format: "%.2f", r.xPPG) : "—").monospacedDigit()
                        Text(r.statMatches > 0 ? String(format: "%.2f", r.ppgInStatMatches) : "—").monospacedDigit()
                        Text(r.statMatches > 0 ? String(format: "%+.2f", r.luck) : "—").monospacedDigit()
                            .foregroundStyle(r.luck >= 0.2 ? Theme.warn : r.luck <= -0.2 ? Theme.info : Theme.ink)
                        Text(String(format: "%.2f", r.home.ppg)).monospacedDigit().foregroundStyle(.secondary)
                        Text(String(format: "%.2f", r.away.ppg)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }
            }
            Text("xG figures are per match, over the matches the save kept team stats for. xPts/g: points a game the chances deserved (each match's xG turned into win/draw odds). Luck: points a game above (orange) or below (blue) that. Big luck tends to even out, so treat it as a warning.")
                .font(.caption).foregroundStyle(.secondary)
            if let mine = rows.first(where: { $0.club == me }), mine.statMatches > 0 {
                let byX = rows.filter { $0.statMatches > 0 }.sorted { $0.xPPG > $1.xPPG }
                let xRank = (byX.firstIndex { $0.club == me } ?? 0) + 1
                let rank = (rows.firstIndex { $0.club == me } ?? 0) + 1
                Label("\(mine.name) finished \(ordinal(rank)); on chances created and conceded they'd have been \(ordinal(xRank)).",
                      systemImage: "scope").foregroundStyle(Theme.ink)
            }
        }
        .fmCard()
    }
}

func ordinal(_ n: Int) -> String {
    let s = (n % 100 >= 11 && n % 100 <= 13) ? "th" : [1: "st", 2: "nd", 3: "rd"][n % 10] ?? "th"
    return "\(n)\(s)"
}

// MARK: - Team

private struct TeamTab: View {
    let a: LeagueAnalysis
    let me: Int
    let season: Int
    let competition: Int

    var body: some View {
        let profiles = a.profiles(competition: competition, season: season)
        let ranks = LeagueAnalysis.percentiles(me, in: profiles)
        let table = a.table(competition: competition, season: season)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Against the league (per match)").font(.headline)
                if ranks.isEmpty {
                    Text("Not enough matches with team stats yet.").foregroundStyle(.secondary)
                } else {
                    ForEach(ranks, id: \.0.id) { m, v, p in
                        let avg = profiles.values.compactMap { $0[m.id] }.reduce(0, +) / Double(max(profiles.count, 1))
                        HStack(spacing: 8) {
                            Text(m.title).font(.callout).frame(width: 190, alignment: .leading)
                            Text(m.percent ? "\(Int(v.rounded()))%" : String(format: "%.2f", v)).monospacedDigit().frame(width: 52, alignment: .trailing)
                            Text(m.percent ? "avg \(Int(avg.rounded()))%" : String(format: "avg %.2f", avg)).font(.caption).monospacedDigit()
                                .foregroundStyle(.secondary).frame(width: 70, alignment: .trailing)
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.secondary.opacity(0.12))
                                    Capsule().fill(PercentileColor.color(p)).frame(width: max(4, g.size.width * p / 100))
                                }
                            }
                            .frame(height: 8)
                            Text("\(Int(p.rounded()))").monospacedDigit().foregroundStyle(PercentileColor.color(p)).frame(width: 28, alignment: .trailing)
                        }
                    }
                    Text("Bars: better than this share of the league (fewer is better for conceded, fouls, cards and long shots).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .fmCard()

            RollingForm(points: a.form(me, last: 12),
                        leagueXg: profiles.values.compactMap { $0["xgFor"] }.reduce(0, +) / Double(max(profiles.count, 1)))

            if let r = table.first(where: { $0.club == me }) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Home and away").font(.headline)
                    Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 4) {
                        GridRow {
                            ForEach(["", "P", "W", "D", "L", "GF", "GA", "Pts/g", "xG for", "xG agst"], id: \.self) {
                                Text($0).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        split("Home", r.home, r.homeXgFor, r.homeXgAgainst, r.homeStat)
                        split("Away", r.away, r.awayXgFor, r.awayXgAgainst, r.awayStat)
                    }
                    let lh = table.map(\.home.ppg).reduce(0, +) / Double(max(table.count, 1))
                    let la = table.map(\.away.ppg).reduce(0, +) / Double(max(table.count, 1))
                    Text(String(format: "League average: %.2f points a game at home, %.2f away.", lh, la)).font(.caption).foregroundStyle(.secondary)
                }
                .fmCard()
            }
        }
    }

    private func split(_ t: String, _ s: LeagueAnalysis.Split, _ xf: Double, _ xa: Double, _ n: Int) -> some View {
        GridRow {
            Text(t).gridColumnAlignment(.leading)
            Text("\(s.played)"); Text("\(s.won)"); Text("\(s.drawn)"); Text("\(s.lost)")
            Text("\(s.goalsFor)"); Text("\(s.goalsAgainst)")
            Text(String(format: "%.2f", s.ppg)).fontWeight(.semibold)
            Text(n > 0 ? String(format: "%.2f", xf / Double(n)) : "—")
            Text(n > 0 ? String(format: "%.2f", xa / Double(n)) : "—")
        }
        .monospacedDigit().font(.callout)
    }
}

/// xG for and against over the last matches, with a five-match average and the league's average.
struct RollingForm: View {
    let points: [LeagueAnalysis.FormPoint]
    let leagueXg: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Recent form on chances").font(.headline)
            if points.count < 3 {
                Text("Not enough matches with team stats yet.").foregroundStyle(.secondary)
            } else {
                let roll: (Int, KeyPath<LeagueAnalysis.FormPoint, Double>) -> Double = { i, k in
                    let s = points[max(0, i - 4)...i]
                    return s.map { $0[keyPath: k] }.reduce(0, +) / Double(s.count)
                }
                Chart {
                    RuleMark(y: .value("League average", leagueXg)).foregroundStyle(Color.secondary.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    ForEach(Array(points.enumerated()), id: \.offset) { i, p in
                        BarMark(x: .value("Match", i), y: .value("xG", p.xgFor), width: 6)
                            .foregroundStyle(Theme.info.opacity(0.35)).offset(x: -4)
                        BarMark(x: .value("Match", i), y: .value("xG", p.xgAgainst), width: 6)
                            .foregroundStyle(Theme.bad.opacity(0.3)).offset(x: 4)
                        LineMark(x: .value("Match", i), y: .value("xG", roll(i, \.xgFor)), series: .value("Line", "For"))
                            .foregroundStyle(Theme.info)
                        LineMark(x: .value("Match", i), y: .value("xG", roll(i, \.xgAgainst)), series: .value("Line", "Against"))
                            .foregroundStyle(Theme.bad)
                    }
                }
                .chartXAxis {
                    AxisMarks(values: Array(points.indices)) { v in
                        if let i = v.as(Int.self), i < points.count {
                            AxisValueLabel { Text(points[i].opponent.prefix(10) + "\n\(points[i].goalsFor)–\(points[i].goalsAgainst)").font(.caption2) }
                        }
                    }
                }
                .frame(height: 200)
                Text("Bars: xG for (blue) and against (red) each match. Lines: five-match averages. Dashed: the league's average xG.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .fmCard()
    }
}

// MARK: - Style

private struct StyleTab: View {
    let a: LeagueAnalysis
    let me: Int
    let season: Int
    let competition: Int
    @State private var hovered: UInt32?

    var body: some View {
        let profiles = a.profiles(competition: competition, season: season)
        let table = Dictionary(a.table(competition: competition, season: season).map { ($0.club, $0) }, uniquingKeysWith: { x, _ in x })
        let points: [ScatterPoint] = profiles.compactMap { club, v in
            guard let pos = v["possession"], let shots = v["shotsFor"] else { return nil }
            return ScatterPoint(uid: UInt32(truncatingIfNeeded: club), name: a.name(club),
                                club: String(format: "%.2f pts/g", table[club]?.all.ppg ?? 0),
                                x: pos, y: shots / max(pos, 1) * 50, kind: club == me ? .squad : .other)
        }
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Style map").font(.headline)
                if points.count < 5 {
                    Text("Not enough matches with team stats yet.").foregroundStyle(.secondary)
                } else {
                    ScatterChart(points: points, xTitle: "Possession %", yTitle: "Shots per 50% possession", hovered: $hovered) { _ in }
                        .frame(height: 340)
                    Text("Right: more of the ball. Up: more direct, more shots for the possession they have. Hover a dot for the club and its points a game.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .fmCard()
            if let mine = profiles[me] {
                let avg: (String) -> Double = { k in profiles.values.compactMap { $0[k] }.reduce(0, +) / Double(max(profiles.count, 1)) }
                VStack(alignment: .leading, spacing: 6) {
                    Text("How your chances come").font(.headline)
                    ForEach([("Crosses completed per match", "crosses", false), ("Corners per match", "corners", false),
                             ("Clear-cut chances per match", "cccFor", false), ("Shots from outside the box", "outside", true),
                             ("Possession", "possession", true)], id: \.1) { t, k, pct in
                        CompareBar(title: t + (pct ? " %" : ""), us: mine[k] ?? 0, them: avg(k), digits: pct ? 0 : 2)
                    }
                    Text("Left: yours. Right: the league average.").font(.caption).foregroundStyle(.secondary)
                }
                .fmCard()
            }
        }
    }
}

// MARK: - Squad

private struct SquadTab: View {
    @Environment(Store.self) private var store
    @Binding var selection: UInt32?

    var body: some View {
        let idx = store.leagueLast
        let division = store.squadRows.first { !$0.division.isEmpty }?.division ?? ""
        VStack(alignment: .leading, spacing: 14) {
            if let idx {
                let gaps = SquadAnalysis.gaps(club: store.myClub, division: division, index: idx)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Position by position, against \(division)").font(.headline)
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                        GridRow {
                            ForEach(["Position", "Your most-used", "Minutes", "Output", "", "CA", "League starter CA"], id: \.self) {
                                Text($0).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        ForEach(gaps) { g in
                            GridRow {
                                Text(g.group.rawValue)
                                if let s = g.starter {
                                    Button(s.name) { selection = s.uid }.buttonStyle(.plain).lineLimit(1)
                                    Text("\(s.line.minutes)").monospacedDigit().foregroundStyle(.secondary)
                                } else { Text("—").foregroundStyle(.tertiary); Text("") }
                                Text(g.output.map { "\(Int($0.rounded()))" } ?? "—").monospacedDigit().fontWeight(.semibold)
                                    .foregroundStyle(g.output.map(PercentileColor.color) ?? Color.secondary)
                                Capsule().fill(g.output.map(PercentileColor.color) ?? Color.clear)
                                    .frame(width: max(4, 120 * (g.output ?? 0) / 100), height: 6).frame(width: 120, alignment: .leading)
                                Text(g.starterCA.map(String.init) ?? "—").monospacedDigit()
                                Text(g.leagueStarterCA.map(String.init) ?? "—").monospacedDigit().foregroundStyle(.secondary)
                            }
                            .font(.callout)
                        }
                    }
                    if let worst = gaps.filter({ $0.output != nil }).min(by: { $0.output! < $1.output! }) {
                        Label("Weakest area: \(worst.group.rawValue.lowercased()) (output \(Int(worst.output!.rounded()))). See Scouting for upgrades.",
                              systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warn)
                    }
                    Text("Last season's numbers for players now in \(division). Output: average percentile of the position's stats; 50 is a typical player in the league.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .fmCard()

                if let r = SquadAnalysis.reliance(club: store.myClub, division: division, index: idx), let top = r.topScorer {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Reliance on one player").font(.headline)
                        Text(String(format: "%@ scored %.0f%% of your goals (%.0f%% of your xG). The typical club's top scorer: %.0f%%.",
                                    top.name, r.goalShare, r.xgShare, r.leagueGoalShare))
                        if r.goalShare >= r.leagueGoalShare + 10 {
                            Label("Above the league: a long injury to him would hurt more than usual.", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(Theme.warn)
                        }
                    }
                    .fmCard()
                }

                let ages = Dictionary(store.allPlayers.map { ($0.id, $0.age) }, uniquingKeysWith: { a, _ in a })
                let profiles = SquadAnalysis.profiles(division: division, index: idx, ages: ages)
                if profiles.count >= 4 {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Age and ability of each club's regulars").font(.headline)
                        Chart(profiles) { p in
                            PointMark(x: .value("Average age", p.age), y: .value("Average CA", p.ca))
                                .foregroundStyle(p.club == store.myClub ? Theme.info : Color.secondary.opacity(0.45))
                                .symbolSize(p.club == store.myClub ? 90 : 40)
                                .annotation(position: .top) {
                                    if p.club == store.myClub { Text(p.club).font(.caption2).foregroundStyle(Theme.info) }
                                }
                        }
                        .chartXScale(domain: .automatic(includesZero: false))
                        .chartYScale(domain: .automatic(includesZero: false))
                        .chartXAxisLabel("Average age of the 11 most-used players")
                        .chartYAxisLabel("Average CA")
                        .frame(height: 260)
                        if let i = profiles.firstIndex(where: { $0.club == store.myClub }) {
                            let p = profiles[i]
                            Text(String(format: "%@: %@ of %d clubs on ability (CA %.0f), average age %.1f.", p.club, ordinal(i + 1), profiles.count, p.ca, p.age))
                                .font(.callout)
                        }
                    }
                    .fmCard()
                }
            } else {
                Text("Building league tables…").foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Fixtures

private struct FixturesTab: View {
    @Environment(Store.self) private var store
    let a: LeagueAnalysis
    let me: Int

    var body: some View {
        let upcoming = Array(store.saveStats?.fixtures.filter { !$0.played && $0.date >= (store.currentGameDate ?? "") }.prefix(10) ?? [])
        VStack(alignment: .leading, spacing: 8) {
            Text("Fixture difficulty").font(.headline)
            if upcoming.isEmpty {
                Text("No fixtures ahead in the save.").foregroundStyle(.secondary)
            } else {
                HStack(spacing: 6) {
                    ForEach(upcoming) { f in
                        let d = a.clubId(named: f.opponent).flatMap { a.difficulty(opponent: $0, mine: me, home: f.home) }
                        VStack(spacing: 3) {
                            Text(DateText.dayMonth(f.date)).font(.caption2).foregroundStyle(.secondary)
                            Text(f.opponent.prefix(12)).font(.caption).lineLimit(1)
                            Text(f.home ? "H" : "A").font(.caption2).foregroundStyle(.secondary)
                            Text(d.map(String.init) ?? "?").font(.headline).foregroundStyle(.white)
                                .frame(width: 30, height: 24)
                                .background(RoundedRectangle(cornerRadius: 5).fill(difficultyColor(d)))
                        }
                        .frame(width: 86)
                    }
                }
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                    ForEach(upcoming) { f in
                        let oid = a.clubId(named: f.opponent)
                        let d = oid.flatMap { a.difficulty(opponent: $0, mine: me, home: f.home) }
                        let st = oid.flatMap { a.strength($0) }
                        GridRow {
                            Text(DateText.dayMonth(f.date)).monospacedDigit().foregroundStyle(.secondary)
                            Text(f.opponent)
                            Text(f.home ? "home" : "away").foregroundStyle(.secondary)
                            Text(d.map { ["", "easy", "fairly easy", "even", "hard", "very hard"][$0] } ?? "unknown").foregroundStyle(difficultyColor(d))
                            Text(st.map { String(format: "%.2f pts/g, xG diff %+.2f (last 10)", $0.ppg, $0.xgDiff) } ?? "").font(.caption).foregroundStyle(.secondary)
                            Text(oid.flatMap { store.saveStats?.clubs[$0]?.reputation }.map { "rep \($0)" } ?? "").font(.caption).foregroundStyle(.secondary)
                        }
                        .font(.callout)
                    }
                }
                if let easy = upcoming.first(where: { f in
                    a.clubId(named: f.opponent).flatMap { a.difficulty(opponent: $0, mine: me, home: f.home) }.map { $0 <= 2 } ?? false
                }) {
                    Label("Rotation tip: \(easy.opponent) on \(DateText.dayMonth(easy.date)) is a good game to rest tired regulars.", systemImage: "arrow.triangle.2.circlepath")
                        .foregroundStyle(Theme.good)
                }
                Text("1 easy … 5 very hard: the opponent's reputation against yours, their recent points and xG difference (counted fully only within the same league), and home advantage.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .fmCard()
    }

    private func difficultyColor(_ d: Int?) -> Color {
        switch d {
        case 1: Theme.good
        case 2: Theme.fair
        case 3: Color.gray
        case 4: Theme.warn
        case 5: Theme.bad
        default: Color.secondary.opacity(0.4)
        }
    }
}

// MARK: - Scouting

private struct ScoutingTab: View {
    @Environment(Store.self) private var store
    @Binding var selection: UInt32?
    @AppStorage("upgradeGroup") private var groupRaw = ""

    var body: some View {
        let division = store.squadRows.first { !$0.division.isEmpty }?.division ?? ""
        VStack(alignment: .leading, spacing: 14) {
            if let idx = store.leagueLast {
                let gaps = SquadAnalysis.gaps(club: store.myClub, division: division, index: idx)
                let weakest = gaps.filter { $0.output != nil }.min { $0.output! < $1.output! } ?? gaps.first!
                let gap = gaps.first { $0.group.rawValue == groupRaw } ?? weakest
                let budget = Int(Double(store.transferBudget) / max(store.rate, 0.0001))
                let ups = SquadAnalysis.upgrades(for: gap, myClub: store.myClub, myDivision: division, index: idx, rows: store.allPlayers,
                                                 maxValue: store.transferBudget > 0 ? budget : 0, bid: ScoutContext.bid)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Upgrade finder").font(.headline)
                        Picker("", selection: Binding(get: { gap.group.rawValue }, set: { groupRaw = $0 })) {
                            ForEach(gaps) { g in
                                Text(g.group.rawValue + (g.output.map { " (yours: \(Int($0.rounded())))" } ?? "")).tag(g.group.rawValue)
                            }
                        }
                        .labelsHidden().fixedSize()
                        Spacer()
                    }
                    Text("Clearly better output than your \(gap.starter?.name ?? "current option") in leagues at least about as strong as \(division), age 31 or under, signable"
                         + (store.transferBudget > 0 ? ", within your transfer budget." : ". Set a transfer budget in Tactics & squad to filter by value."))
                        .font(.caption).foregroundStyle(.secondary)
                    if ups.isEmpty {
                        Text("Nobody fits. Try another position or a bigger budget.").foregroundStyle(.secondary)
                    } else {
                        playerList(ups.map { ($0.0, "Output \(Int($0.1.rounded()))") })
                    }
                }
                .fmCard()

                if let prev = store.leaguePrevious {
                    let strength = SquadAnalysis.divisionStrength(rows: store.allPlayers)
                    let mine = strength[division] ?? 0
                    let divisions = Set(strength.filter { $0.value >= mine * 0.75 }.map(\.key))
                    let b = SquadAnalysis.breakouts(newer: idx, older: prev, rows: store.allPlayers, divisions: divisions)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Breakout watch").font(.headline)
                        Text("Players aged 23 or under whose output jumped last season, in leagues at least about as strong as yours.")
                            .font(.caption).foregroundStyle(.secondary)
                        if b.isEmpty {
                            Text("No breakouts found.").foregroundStyle(.secondary)
                        } else {
                            playerList(b.map { ($0.0, $0.1 < 0 ? "new: output \(Int($0.2.rounded()))" : "output \(Int($0.1.rounded())) → \(Int($0.2.rounded()))") })
                        }
                    }
                    .fmCard()
                }
            } else {
                Text("Building league tables…").foregroundStyle(.secondary)
            }
        }
    }

    private func playerList(_ items: [(PlayerRow, String)]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            GridRow {
                ForEach(["Player", "Age", "Club", "Division", "CA", "Value", "", "When to bid"], id: \.self) {
                    Text($0).font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(items, id: \.0.id) { r, note in
                GridRow {
                    Button(r.name) { selection = r.id }.buttonStyle(.plain).lineLimit(1)
                    Text("\(r.age)").monospacedDigit()
                    Text(r.club).lineLimit(1).foregroundStyle(.secondary)
                    Text(r.division).lineLimit(1).font(.caption).foregroundStyle(.tertiary)
                    Text("\(r.ca)").monospacedDigit()
                    Text(store.money(r.person.val)).monospacedDigit()
                    Text(note).fontWeight(.semibold).foregroundStyle(Theme.good)
                    BidSignalCell(row: r)
                }
                .font(.callout)
            }
        }
    }
}
