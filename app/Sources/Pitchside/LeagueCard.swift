import Charts
import PitchsideCore
import SwiftUI

/// Where a player's stats rank in his league and position, his recent form, and players who produce
/// like him. Needs an imported save.
struct LeagueCard: View {
    @Environment(Store.self) private var store
    let uid: UInt32
    @State private var useCurrent = false

    var body: some View {
        let last = store.leagueLast, current = store.leagueCurrent
        let hasCurrent = current.map { ($0.byUid[uid]?.line.minutes ?? 0) >= $0.minMinutes } ?? false
        let hasLast = last?.byUid[uid] != nil
        let idx = (useCurrent && hasCurrent) || !hasLast ? current : last
        let entry = idx?.byUid[uid]
        let ranks = idx?.profile(uid) ?? []
        let matches = store.saveStats?.matches[uid] ?? []
        if entry != nil || matches.count >= 3 {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Against his league").font(.headline)
                    Spacer()
                    if hasCurrent && hasLast {
                        Picker("", selection: $useCurrent) {
                            Text("Last season").tag(false)
                            Text("This season").tag(true)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                }
                if let idx, let e = entry {
                    let n = idx.cohort(division: e.division, group: e.group).count
                    if e.line.minutes < idx.minMinutes {
                        Text("\(e.line.minutes) minutes \(idx.season == .last ? "last season" : "so far"): fewer than the \(idx.minMinutes) needed to rank him.")
                            .font(.callout).foregroundStyle(.secondary)
                    } else if ranks.isEmpty {
                        Text("Not enough \(e.group.rawValue.lowercased()) in \(e.division) to compare.")
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Percentile among \(n) \(e.group.rawValue.lowercased()) now in \(e.division) with \(idx.minMinutes)+ minutes")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            if let o = idx.output(uid) {
                                Text("Output \(Int(o.rounded()))").font(.callout.weight(.semibold))
                                    .foregroundStyle(PercentileColor.color(o))
                                    .help("Average percentile of his position's stats (rating left out). 50 is typical for his league.")
                            }
                        }
                        VStack(spacing: 5) {
                            ForEach(ranks) { r in PercentileBar(rank: r) }
                        }
                    }
                }
                if matches.count >= 3 { FormChart(matches: matches) }
                if let last, last.byUid[uid].map({ $0.line.minutes >= last.minMinutes }) == true {
                    SimilarList(uid: uid, index: last)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fmCard()
        }
    }
}

enum PercentileColor {
    static func color(_ p: Double) -> Color {
        p >= 80 ? Theme.good : p >= 60 ? Theme.fair : p >= 40 ? Theme.info : p >= 20 ? Theme.warn : Theme.bad
    }
}

/// One stat: its value, and a bar to its percentile.
struct PercentileBar: View {
    let rank: LeagueIndex.Rank

    var body: some View {
        HStack(spacing: 8) {
            Text(rank.metric.title).font(.callout).lineLimit(1).frame(width: 150, alignment: .leading)
            Text(rank.metric.format(rank.value)).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 46, alignment: .trailing)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.12))
                    Capsule().fill(PercentileColor.color(rank.percentile))
                        .frame(width: max(4, g.size.width * rank.percentile / 100))
                }
            }
            .frame(height: 8)
            Text("\(Int(rank.percentile.rounded()))").font(.callout.weight(.semibold)).monospacedDigit()
                .foregroundStyle(PercentileColor.color(rank.percentile))
                .frame(width: 28, alignment: .trailing)
        }
        .help("\(rank.metric.title): \(rank.metric.format(rank.value)), better than \(Int(rank.percentile.rounded()))% of \(rank.cohort) players"
              + (rank.metric.higherIsBetter ? "" : " (lower is better)"))
    }
}

/// Match ratings over his latest matches (the save keeps about twenty).
struct FormChart: View {
    let matches: [SaveStats.Match]

    var body: some View {
        let points = matches.compactMap { m -> (Date, Double, String)? in
            guard let d = m.date.flatMap(Ages.date), m.rating > 0 else { return nil }
            return (d, m.rating, m.opponent)
        }
        .sorted { $0.0 < $1.0 }
        let avg = points.isEmpty ? 0 : points.map(\.1).reduce(0, +) / Double(points.count)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Form").font(.subheadline.weight(.semibold))
                Spacer()
                Text(String(format: "average %.2f over %d matches", avg, points.count)).font(.caption).foregroundStyle(.secondary)
            }
            Chart {
                RuleMark(y: .value("Average", avg)).foregroundStyle(Color.secondary.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                ForEach(points.indices, id: \.self) { i in
                    LineMark(x: .value("Date", points[i].0), y: .value("Rating", points[i].1))
                        .foregroundStyle(Theme.info)
                    PointMark(x: .value("Date", points[i].0), y: .value("Rating", points[i].1))
                        .foregroundStyle(FitnessColor.color(Performance.ratingLevel(points[i].1)))
                        .symbolSize(28)
                }
            }
            .chartYScale(domain: 5...9)
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
            .frame(height: 110)
        }
    }
}

/// Players with the closest per-90 profile in the same position group, in any league.
struct SimilarList: View {
    let uid: UInt32
    let index: LeagueIndex

    var body: some View {
        let list = index.similar(uid, limit: 8)
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Plays like").font(.subheadline.weight(.semibold))
                ForEach(list) { item in
                    let e = item.entry
                    HStack(spacing: 6) {
                        Text(e.name).lineLimit(1)
                        Text(e.club).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(e.division).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                        RatingText(rating: e.line.rated > 0 ? e.line.rating : 0).frame(width: 36, alignment: .trailing)
                        Text("CA \(e.ca)").font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 46, alignment: .trailing)
                    }
                    .font(.callout)
                    .help("\(e.line.minutes) minutes last season. League strength differs: check his division.")
                }
                Text("Last season's per-90 numbers, any league. A similar profile in a weaker league is not the same level.")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }
}
