import PitchsideCore
import SwiftUI

/// The next match: who it's against, how they've been doing, and the XI and bench to pick given
/// ability in your formation, condition, sharpness and recent form.
struct NextMatchView: View {
    @Environment(Store.self) private var store
    @State private var selection: UInt32?
    /// Worked out in the background when its inputs change, not on every redraw.
    @State private var computed: Plan?

    private var planKey: String {
        let squad = store.squadReport?.squad.map(\.id).sorted().map(String.init).joined(separator: ",") ?? ""
        return [squad, store.formation.name, "\(store.formation.slots.map { $0.role + $0.position })",
                store.meta?.scannedAt ?? "", store.saveStats?.exportedAt ?? "",
                store.rotationUnavailable.sorted().map(String.init).joined(separator: ",")].joined(separator: "|")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                opponentCard
                if let plan = computed {
                    xiCard(plan)
                } else if store.squadReport != nil {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Text("Scan your game and set your club and formation in Tactics & squad to get a suggested XI.")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .frame(maxWidth: 1000, alignment: .leading)
        }
        .navigationTitle("Next match")
        .profileInspector($selection)
        .task(id: planKey) { computed = plan() }
    }

    // MARK: opponent

    private var opponentCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let s = store.saveStats, let f = store.nextFixture {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(f.opponent).font(.title.weight(.semibold))
                    Text(f.home ? "at home" : "away").foregroundStyle(.secondary)
                    Spacer()
                    if let d = Ages.date(f.date) {
                        Text(d.formatted(.dateTime.weekday(.wide).day().month(.wide)) + (f.time.map { " · \($0)" } ?? ""))
                            .foregroundStyle(.secondary)
                    }
                }
                let form = s.form[f.opponent] ?? []
                if !form.isEmpty {
                    HStack(spacing: 6) {
                        Text("Their last \(form.count):").foregroundStyle(.secondary)
                        ForEach(form) { r in
                            ResultChip(result: r.letter)
                                .help("\(DateText.dayMonth(r.date)) \(r.home ? "v" : "at") \(r.opponent): \(r.goalsFor)–\(r.goalsAgainst)")
                        }
                        let gf = form.map(\.goalsFor).reduce(0, +), ga = form.map(\.goalsAgainst).reduce(0, +)
                        Text("· scored \(gf), conceded \(ga)").foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }
                if let theirs = s.clubs.values.first(where: { $0.name == f.opponent }),
                   let ours = s.clubUid.flatMap({ s.clubs[$0] }) {
                    let ratio = Double(theirs.reputation) / Double(max(ours.reputation, 1))
                    Text(ratio > 1.25 ? "A bigger club than you (reputation \(theirs.reputation) v \(ours.reputation))."
                         : ratio < 0.8 ? "A smaller club than you (reputation \(theirs.reputation) v \(ours.reputation))."
                         : "A club of similar standing (reputation \(theirs.reputation) v \(ours.reputation)).")
                        .font(.callout).foregroundStyle(.secondary)
                }
            } else {
                Text("Import your save to see the next fixture and the opponent's form.").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fmCard()
    }

    // MARK: XI

    struct Plan {
        let xi: Rotation.XI
        let readiness: [UInt32: Readiness.Factors]
        let bench: [PlayerRow]
        let rested: [(PlayerRow, String)]
        let injured: [PlayerRow]
    }

    private func plan() -> Plan? {
        guard let meta = store.meta, let report = store.squadReport else { return nil }
        let squad = report.squad
        let today = meta.gameDate
        let injured = squad.filter { Fitness.isInjured($0.person, today: today) }
        var factors: [UInt32: Readiness.Factors] = [:]
        for r in squad { factors[r.id] = Readiness.factors(r.person, recent: store.saveStats?.matches[r.id] ?? []) }
        let out = store.rotationUnavailable.union(injured.map(\.id))
        var settings = Rotation.Settings(matches: 1, unavailable: out, locked: [])
        settings.readiness = factors.mapValues(\.total)
        guard let xi = Rotation.plan(formation: store.formation, squad: squad, meta: meta, settings: settings).xis.first else { return nil }
        // The same XI on ability alone: who drops out because of fitness or form?
        let plain = Rotation.plan(formation: store.formation, squad: squad, meta: meta,
                                  settings: Rotation.Settings(matches: 1, unavailable: out, locked: [])).xis.first
        let picked = Set(xi.picks.compactMap { $0.player?.id })
        let rested: [(PlayerRow, String)] = (plain?.picks.compactMap(\.player) ?? []).filter { !picked.contains($0.id) }.map { r in
            let f = factors[r.id]
            var why: [String] = []
            if let c = r.person.cond, (f?.condition ?? 1) < 1 { why.append("condition \(c)%") }
            if let s = r.person.shp, (f?.sharpness ?? 1) < 1 { why.append("sharpness \(s)%") }
            if let fr = f?.formRating, (f?.form ?? 1) < 1 { why.append(String(format: "form %.1f", fr)) }
            return (r, why.isEmpty ? "edged out on the day" : why.joined(separator: ", "))
        }
        // Bench: the best of the rest at any position in the formation, with a goalkeeper if there is one.
        let posIndex = Dictionary(uniqueKeysWithValues: meta.positionKeys.enumerated().map { ($1, $0) })
        func best(_ r: PlayerRow) -> Double {
            store.formation.slots.map { slot in
                SquadBuilder.familiarity(r, posIndex[slot.position]) >= SquadBuilder.minFamiliarity ? SquadBuilder.slotScore(r, slot) : 0
            }.max() ?? 0
        }
        let rest = squad.filter { !picked.contains($0.id) && !out.contains($0.id) }
            .sorted { best($0) * (factors[$0.id]?.total ?? 1) > best($1) * (factors[$1.id]?.total ?? 1) }
        var bench = Array(rest.filter { !$0.isGoalkeeper }.prefix(6))
        if let gk = rest.first(where: \.isGoalkeeper) { bench.insert(gk, at: 0) } else { bench = Array(rest.prefix(7)) }
        return Plan(xi: xi, readiness: factors, bench: bench, rested: rested, injured: injured)
    }

    private func xiCard(_ p: Plan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Suggested XI").font(.headline)
                Text(store.formation.name).foregroundStyle(.secondary)
                Spacer()
                Text("Ability in your roles × condition × sharpness × recent form").font(.caption).foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                GridRow {
                    ForEach(["Position", "Player", "Score", "Condition", "Sharpness", "Form"], id: \.self) {
                        Text($0).font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(p.xi.picks) { pick in
                    GridRow {
                        Text(pick.slot.label).foregroundStyle(.secondary)
                        if let r = pick.player {
                            Button { selection = r.id } label: {
                                HStack(spacing: 4) {
                                    Text(r.name).lineLimit(1)
                                    if !pick.natural { Text("out of position").font(.caption).foregroundStyle(Theme.warn) }
                                }
                            }
                            .buttonStyle(.plain)
                            Text(String(format: "%.1f", pick.score)).monospacedDigit()
                            Text(r.person.cond.map { "\($0)%" } ?? "—").monospacedDigit()
                                .foregroundStyle(r.person.cond.map { FitnessColor.color(Fitness.conditionLevel($0)) } ?? Color.secondary)
                            Text(r.person.shp.map { "\($0)%" } ?? "—").monospacedDigit()
                                .foregroundStyle(r.person.shp.map { FitnessColor.color(Fitness.sharpnessLevel($0)) } ?? Color.secondary)
                            RatingText(rating: p.readiness[r.id]?.formRating ?? 0)
                        } else {
                            Text("nobody fit to play here").foregroundStyle(Theme.bad)
                            Text(""); Text(""); Text(""); Text("")
                        }
                    }
                    .font(.callout)
                }
            }
            if !p.bench.isEmpty {
                Divider()
                Text("Bench").font(.subheadline.weight(.semibold))
                Text(p.bench.map { "\($0.name) (\($0.positions))" }.joined(separator: " · "))
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !p.rested.isEmpty {
                Divider()
                Text("Left out for this match").font(.subheadline.weight(.semibold))
                ForEach(p.rested, id: \.0.id) { item in
                    Text("\(item.0.name): \(item.1)").font(.callout).foregroundStyle(Theme.warn)
                }
            }
            if !p.injured.isEmpty {
                Text("Injured: " + p.injured.map { $0.name + ($0.person.injr.map { " (back by \(DateText.dayMonth($0)))" } ?? "") }
                    .joined(separator: ", "))
                    .font(.callout).foregroundStyle(Theme.bad)
            }
            Text("Players you marked unavailable in Rotation are left out too. Condition and sharpness are from the last scan; form from the save's latest matches.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fmCard()
    }
}
