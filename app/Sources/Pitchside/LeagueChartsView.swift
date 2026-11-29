import Charts
import PitchsideCore
import SwiftUI

/// A pair of stats to plot against each other, for some position groups.
struct ScatterPreset: Identifiable, Hashable {
    let id: String
    let title: String
    let x: Metric
    let y: Metric
    let groups: [PositionGroup]

    static func == (a: ScatterPreset, b: ScatterPreset) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    static let all: [ScatterPreset] = [
        ScatterPreset(id: "finishing", title: "Finishing: xG vs goals", x: Metrics.xg, y: Metrics.goals, groups: [.st, .am]),
        ScatterPreset(id: "creating", title: "Creating: key passes vs xA", x: Metrics.keyPasses, y: Metrics.xa, groups: [.am, .cm, .fb]),
        ScatterPreset(id: "winning", title: "Winning the ball: tackles vs interceptions", x: Metrics.tackles, y: Metrics.interceptions,
                      groups: [.cb, .fb, .cm]),
        ScatterPreset(id: "aerial", title: "In the air: headers won vs win %", x: Metrics.headers, y: Metrics.headerPct, groups: [.cb, .st]),
        ScatterPreset(id: "passing", title: "Passing: progressive passes vs completion", x: Metrics.progressive, y: Metrics.passPct,
                      groups: [.cm, .cb, .fb]),
        ScatterPreset(id: "goalkeeping", title: "Goalkeeping: xG prevented vs save %", x: Metrics.xgPrevented, y: Metrics.savePct, groups: [.gk]),
        ScatterPreset(id: "involvement", title: "Involvement: xG+xA vs rating", x: Metrics.xgi, y: Metrics.rating,
                      groups: [.st, .am, .cm, .fb, .cb]),
    ]
}

/// League scatter plots (your squad and shortlist highlighted) and your team against the league.
struct LeagueChartsView: View {
    @Environment(Store.self) private var store
    let season: LeagueIndex.Season
    @Binding var selection: UInt32?
    @AppStorage("leaguePreset") private var presetID = "finishing"
    @AppStorage("leagueGroup") private var groupRaw = PositionGroup.st.rawValue
    @State private var division = ""
    @State private var hovered: UInt32?

    var body: some View {
        let index = season == .last ? store.leagueLast : store.leagueCurrent
        let myDivision = store.squadRows.first { !$0.division.isEmpty }?.division ?? ""
        let div = division.isEmpty ? myDivision : division
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let index {
                    scatterCard(index, division: div)
                    teamCard(division: div)
                } else {
                    Text("Building league tables…").foregroundStyle(.secondary)
                }
            }
            .padding(14)
        }
    }

    // MARK: scatter

    private func scatterCard(_ index: LeagueIndex, division: String) -> some View {
        let preset = ScatterPreset.all.first { $0.id == presetID } ?? ScatterPreset.all[0]
        let group = PositionGroup(rawValue: groupRaw).flatMap { preset.groups.contains($0) ? $0 : nil } ?? preset.groups[0]
        let mine = Set(store.squadRows.map(\.id))
        let points: [ScatterPoint] = index.cohort(division: division, group: group).compactMap { e in
            guard let x = preset.x.value(e.line), let y = preset.y.value(e.line) else { return nil }
            let kind: ScatterPoint.Kind = mine.contains(e.uid) ? .squad : store.shortlist.contains(e.uid) ? .shortlist : .other
            return ScatterPoint(uid: e.uid, name: e.name, club: e.club, x: x, y: y, kind: kind)
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Picker("", selection: $presetID) {
                    ForEach(ScatterPreset.all) { Text($0.title).tag($0.id) }
                }
                .labelsHidden().fixedSize()
                Picker("", selection: Binding(get: { group.rawValue }, set: { groupRaw = $0 })) {
                    ForEach(preset.groups) { Text($0.rawValue).tag($0.rawValue) }
                }
                .labelsHidden().fixedSize()
                Picker("", selection: Binding(get: { division }, set: { self.division = $0 })) {
                    ForEach(store.divisions, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden().frame(maxWidth: 220)
                Spacer()
                legend
            }
            if points.count < 5 {
                Text("Not enough \(group.rawValue.lowercased()) in \(division) with \(index.minMinutes)+ minutes.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 200)
            } else {
                ScatterChart(points: points, xTitle: preset.x.title, yTitle: preset.y.title, hovered: $hovered) { selection = $0 }
                    .frame(height: 380)
                Text("\(points.count) \(group.rawValue.lowercased()) now in \(division) with \(index.minMinutes)+ minutes, \(season.rawValue.lowercased()). Dashed lines are the league averages. Click a dot to open the player.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .fmCard()
    }

    private var legend: some View {
        HStack(spacing: 10) {
            ForEach([ScatterPoint.Kind.squad, .shortlist, .other], id: \.self) { k in
                HStack(spacing: 4) {
                    Circle().fill(k.color).frame(width: 8, height: 8)
                    Text(k.label).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: team vs league

    private func teamCard(division: String) -> some View {
        let teams = store.saveStats.map { LeagueIndex.teams(in: division, rows: store.allPlayers, stats: $0, season: season) } ?? []
        let mine = teams.first { $0.club == store.myClub }
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(store.myClub) against \(division)").font(.headline)
            if let mine, teams.count >= 4 {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                    GridRow {
                        Text("Per match").font(.caption).foregroundStyle(.secondary)
                        Text(store.myClub).font(.caption).foregroundStyle(.secondary)
                        Text("League avg").font(.caption).foregroundStyle(.secondary)
                        Text("Rank").font(.caption).foregroundStyle(.secondary)
                        Text("").gridCellUnsizedAxes(.horizontal)
                    }
                    ForEach(LeagueIndex.teamMetrics) { m in
                        if let v = mine.values[m.id] {
                            let others = teams.compactMap { $0.values[m.id] }
                            let avg = others.reduce(0, +) / Double(max(others.count, 1))
                            let better = others.filter { m.higherIsBetter ? $0 > v : $0 < v }.count
                            let rank = better + 1
                            let pct = Double(others.count - rank) / Double(max(others.count - 1, 1)) * 100
                            GridRow {
                                Text(m.title)
                                Text(fmt(v, m.digits, m.title)).monospacedDigit().fontWeight(.semibold)
                                Text(fmt(avg, m.digits, m.title)).monospacedDigit().foregroundStyle(.secondary)
                                Text("\(rank) of \(others.count)").monospacedDigit().foregroundStyle(PercentileColor.color(pct))
                                Capsule().fill(PercentileColor.color(pct))
                                    .frame(width: max(4, 120 * pct / 100), height: 6)
                                    .frame(width: 120, alignment: .leading)
                            }
                            .font(.callout)
                        }
                    }
                }
                Text("Clubs now in \(division); \(season == .last ? "last season's numbers, wherever they played" : "this season so far"). Per match = totals over minutes played ÷ 990.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Not enough matches for \(store.myClub) and the league yet.").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fmCard()
    }

    private func fmt(_ v: Double, _ d: Int, _ title: String) -> String {
        title.hasSuffix("%") ? "\(Int(v.rounded()))%" : String(format: "%.\(d)f", v)
    }
}

struct ScatterPoint: Identifiable {
    enum Kind: Hashable {
        case squad, shortlist, other
        var color: Color { self == .squad ? Theme.info : self == .shortlist ? Theme.warn : Color.secondary.opacity(0.35) }
        var label: String { self == .squad ? "Your squad" : self == .shortlist ? "Shortlist" : "Others" }
    }
    var id: UInt32 { uid }
    let uid: UInt32
    let name: String
    let club: String
    let x: Double
    let y: Double
    let kind: Kind
}

/// Scatter plot with average lines, hover labels and click-to-open.
struct ScatterChart: View {
    let points: [ScatterPoint]
    let xTitle: String
    let yTitle: String
    @Binding var hovered: UInt32?
    let open: (UInt32) -> Void

    var body: some View {
        let ax = points.map(\.x).reduce(0, +) / Double(points.count)
        let ay = points.map(\.y).reduce(0, +) / Double(points.count)
        let ordered = points.filter { $0.kind == .other } + points.filter { $0.kind != .other }
        Chart {
            RuleMark(x: .value(xTitle, ax)).foregroundStyle(Color.secondary.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            RuleMark(y: .value(yTitle, ay)).foregroundStyle(Color.secondary.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            ForEach(ordered) { p in
                PointMark(x: .value(xTitle, p.x), y: .value(yTitle, p.y))
                    .foregroundStyle(p.kind.color)
                    .symbolSize(p.kind == .other ? 30 : 70)
                    .annotation(position: .top, spacing: 2) {
                        if p.kind != .other || hovered == p.uid {
                            Text(p.kind == .other ? "\(p.name) · \(p.club)" : p.name)
                                .font(.caption2).foregroundStyle(p.kind == .other ? Theme.ink : p.kind.color)
                                .padding(.horizontal, 3)
                                .background(hovered == p.uid ? Color(nsColor: .windowBackgroundColor).opacity(0.9) : .clear,
                                            in: RoundedRectangle(cornerRadius: 3))
                        }
                    }
            }
        }
        .chartXAxisLabel(xTitle)
        .chartYAxisLabel(yTitle)
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let loc): hovered = nearest(loc, proxy, geo)
                        case .ended: hovered = nil
                        }
                    }
                    .onTapGesture { loc in if let id = nearest(loc, proxy, geo) { open(id) } }
            }
        }
    }

    /// The point closest to the pointer, within 14 points on screen.
    private func nearest(_ loc: CGPoint, _ proxy: ChartProxy, _ geo: GeometryProxy) -> UInt32? {
        guard let frame = proxy.plotFrame.map({ geo[$0] }) else { return nil }
        var best: (UInt32, CGFloat)?
        for p in points {
            guard let px = proxy.position(forX: p.x), let py = proxy.position(forY: p.y) else { continue }
            let dx = px + frame.origin.x - loc.x, dy = py + frame.origin.y - loc.y
            let d = (dx * dx + dy * dy).squareRoot()
            if d < 14, d < (best?.1 ?? .infinity) { best = (p.uid, d) }
        }
        return best?.0
    }
}
