import AppKit
import PitchsideCore
import SwiftUI

// MARK: - Players screen

struct PlayersView: View {
    let shortlistOnly: Bool
    @Environment(Store.self) private var store
    @State private var selection: Set<UInt32> = []
    @AppStorage("showFilters") private var showFilters = true
    @State private var showImport = false
    @State private var confirmClear = false

    var body: some View {
        @Bindable var store = store
        let chips = store.filter.chips(currency: store.currency.symbol, roleName: roleName)
        VStack(spacing: 0) {
            // Header: filters toggle, searches, count, last-column picker
            HStack(spacing: 10) {
                if !shortlistOnly {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) { showFilters.toggle() }
                    } label: {
                        Label(chips.isEmpty ? "Filters" : "Filters (\(chips.count))", systemImage: "line.3.horizontal.decrease")
                    }
                    .buttonStyle(.bordered)
                    .tint(chips.isEmpty ? nil : Theme.accent)
                    .help("Show or hide the filter panel")
                    PresetsMenu()
                }
                Text(store.players.count == store.allPlayers.count
                     ? "\(store.players.count.formatted()) players"
                     : "\(store.players.count.formatted()) of \(store.allPlayers.count.formatted()) shown")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                    .help("Players matching the Men/Women switch and your filters, out of everyone in the scan")
                Spacer(minLength: 8)
                ColumnsMenu(table: "players")
                if shortlistOnly {
                    Picker("Shortlist", selection: $store.shortlistFromFM) {
                        Text("My stars (\(store.shortlist.count))").tag(false)
                        Text("From FM (\(store.fmShortlist.count))").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .help("Your own stars, or FM's shortlist imported from screenshots")
                    Button { showImport = true } label: { Label("Import from FM…", systemImage: "photo.on.rectangle") }
                        .help("Read FM's shortlist from screenshots of it")
                    Button("Clear list") { confirmClear = true }
                        .help("Remove every player from this list")
                        .confirmationDialog(store.shortlistFromFM ? "Clear the FM shortlist?" : "Remove all your stars?",
                                            isPresented: $confirmClear) {
                            Button("Clear", role: .destructive) { store.clearShortlist(fm: store.shortlistFromFM) }
                        }
                    Button("Copy as CSV") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(store.exportShortlistCSV(), forType: .string)
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)

            // Active filters as removable chips
            if !chips.isEmpty && !shortlistOnly {
                FlowLayout(spacing: 6) {
                    ForEach(chips) { c in
                        Chip(label: c.label) { store.filter.clear(c.id) }
                    }
                    Button("Clear all") { store.filter.clearAll() }
                        .buttonStyle(.link)
                        .font(.callout)
                        .padding(.vertical, 4)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()
            HStack(spacing: 0) {
                if showFilters && !shortlistOnly {
                    PlayerFilterPanel()
                        .frame(width: 290)
                        .transition(.move(edge: .leading))
                    Divider()
                }
                PlayersTable(selection: $selection, onShortlistScreen: shortlistOnly)
            }
        }
        .background(Theme.bg)
        .inspector(isPresented: Binding(get: { selection.count == 1 }, set: { if !$0 { selection = [] } })) {
            Group {
                if selection.count == 1, let id = selection.first, let row = store.playerRow(id) {
                    PlayerDetail(row: row) { selection = [] }
                } else {
                    Text("Select a player").foregroundStyle(.secondary)
                }
            }
            .inspectorColumnWidth(min: 360, ideal: 440, max: 720)
        }
        .onAppear {
            if store.filter.shortlistOnly != shortlistOnly { store.filter.shortlistOnly = shortlistOnly }
        }
        .sheet(isPresented: $showImport) { ShortlistImportSheet() }
        .onChange(of: store.filter) { store.refilter() }
        .onChange(of: store.filter.roleCode) { _, code in
            // Picking a role means "who's best at it", so rank by it.
            if !code.isEmpty { store.playerSort = [KeyPathComparator(\PlayerRow.selectedRoleScore, order: .reverse)] }
        }
        .onChange(of: store.playerSort) { store.resort() }
        .onChange(of: selection) { store.selectionCount = selection.count }
        .onDisappear { store.selectionCount = 0 }
        .onChange(of: store.rate) { store.refilter() }
    }

    private func roleName(_ code: String) -> String { Roles.role(code)?.label ?? code }
}

struct PlayersTable: View {
    @Binding var selection: Set<UInt32>
    /// On the Shortlist screen Delete takes the selected players off the list.
    var onShortlistScreen = false
    @Environment(Store.self) private var store
    /// Column order, visibility and widths; drag headers to reorder, right-click a header to hide.
    @State private var columnLayout: TableColumnCustomization<PlayerRow> = ColumnLayouts.load("players")

    var body: some View {
        @Bindable var store = store
        let roleTitle = store.filter.roleCode.isEmpty ? "Best role" : store.filter.roleCode
        Table(store.players, selection: $selection, sortOrder: $store.playerSort, columnCustomization: $columnLayout) {
            TableColumn("★", value: \.shortlistKey) { r in
                Button { store.toggleShortlist(r.id) } label: {
                    Image(systemName: r.shortlisted ? "star.fill" : "star")
                        .foregroundStyle(r.shortlisted ? Theme.gold : Color.secondary.opacity(0.6))
                }
                .buttonStyle(.plain)
            }
            .width(20).customizationID("star").disabledCustomizationBehavior([.reorder, .visibility])
            TableColumn("Name", value: \.name) { r in
                HStack(spacing: 5) {
                    Text(r.name).fontWeight(.medium).lineLimit(1)
                    if r.isNew {
                        Text("NEW").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Theme.new, in: RoundedRectangle(cornerRadius: 3))
                    }
                    if store.compareIds.contains(r.id) {
                        Image(systemName: "rectangle.split.3x1.fill").font(.caption2).foregroundStyle(Theme.accent)
                    }
                }
            }
            .width(min: 80, ideal: ColumnFit.width(store.players.prefix(600).map(\.name), header: "Name", max: 320,
                                                   extra: store.players.prefix(600).contains(where: \.isNew) ? 36 : 0, medium: true)).customizationID("name").disabledCustomizationBehavior([.reorder, .visibility])
            TableColumn("Age", value: \.age) { r in Text("\(r.age)").monospacedDigit() }
                .width(min: 30, ideal: 34, max: 40).customizationID("age")
            TableColumn("Position", value: \.positions) { r in
                Text(r.positions).foregroundStyle(.secondary).lineLimit(1)
            }
            .width(min: 40, ideal: ColumnFit.width(store.players.prefix(600).map(\.positions), header: "Position", max: 180), max: 260).customizationID("position")
            TableColumn("Club", value: \.club) { r in
                HStack(spacing: 4) {
                    Text(r.club.isEmpty ? "Free agent" : r.club).lineLimit(1)
                        .foregroundStyle(r.club.isEmpty ? Color.secondary : Color.primary)
                    if let own = r.person.own {
                        Text("loan").font(.caption2.weight(.semibold)).foregroundStyle(Theme.warn)
                            .help("On loan from \(own)")
                    }
                }
            }
            .width(min: 60, ideal: ColumnFit.width(store.players.prefix(600).map { $0.club.isEmpty ? "Free agent" : $0.club }, header: "Club", max: 260,
                                                   extra: store.players.prefix(600).contains { $0.person.own != nil } ? 30 : 0), max: 320).customizationID("club")
            TableColumn("CA", value: \.ca) { r in AbilityText(value: r.ca) }
                .width(min: 32, ideal: 38, max: 44).customizationID("ca")
            TableColumn("PA", value: \.pa) { r in AbilityText(value: r.pa) }
                .width(min: 32, ideal: 38, max: 44).customizationID("pa")
            TableColumn("Meta", value: \.meta) { r in
                Text(String(format: "%.1f", r.meta)).monospacedDigit().fontWeight(.semibold)
                    .foregroundStyle(AttrColor.color(Int(r.meta.rounded())))
                    .help("Meta \(String(format: "%.1f", r.meta)): better than \(r.metaRating)% of \(store.metaDivision.map { "first-team players in your division (\($0))" } ?? "players in his division"), \(r.metaRatingAll)% of everyone scanned")
            }
            .width(min: 36, ideal: 42, max: 50).customizationID("meta")
            TableColumn(roleTitle, value: \.selectedRoleScore) { r in
                HStack(spacing: 4) {
                    if store.filter.roleCode.isEmpty {
                        Text(Roles.role(r.bestRole)?.short ?? r.bestRole).foregroundStyle(.secondary).lineLimit(1)
                            .help(Roles.role(r.bestRole)?.name ?? r.bestRole)
                    }
                    Text(String(format: "%.1f", r.selectedRoleScore)).monospacedDigit()
                        .foregroundStyle(AttrColor.color(Int(r.selectedRoleScore.rounded())))
                }
                .help(store.roleWhy(store.filter.roleCode.isEmpty ? r.bestRole : store.filter.roleCode, r))
            }
            .width(min: 40, ideal: store.filter.roleCode.isEmpty
                   ? ColumnFit.width(store.players.prefix(600).map { Roles.role($0.bestRole)?.short ?? $0.bestRole }, header: roleTitle, max: 240, extra: 34)
                   : ColumnFit.width(["00.0"], header: roleTitle, max: 120), max: 280).customizationID("role")
            TableColumnForEach(store.columns(for: "players")) { c in
                TableColumn(c.shortTitle, value: \PlayerRow[extra: c.id]) { r in StatCell(column: c, row: r, store: store) }
                    .width(min: c.minWidth, ideal: c.idealWidth, max: c.maxWidth).customizationID(c.id)
            }
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .persistsColumns($columnLayout, table: "players", store: store)
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .contextMenu(forSelectionType: UInt32.self) { ids in
            PlayerContextItems(ids: ids, store: store, onOpen: { selection = [$0] })
        } primaryAction: { ids in
            if let id = ids.first { selection = [id] }
        }
        .onDeleteCommand {
            guard onShortlistScreen, !selection.isEmpty else { return }
            store.removeFromShownShortlist(selection)
            selection = []
        }
    }
}

struct AbilityText: View {
    let value: Int
    var body: some View {
        Text(value > 0 ? "\(value)" : "—")
            .monospacedDigit()
            .fontWeight(value >= 150 ? .bold : .medium)
            .foregroundStyle(value >= 170 ? Theme.gold : value >= 140 ? Theme.good
                             : value >= 110 ? Color.primary : Color.secondary)
    }
}

// MARK: - Filter panel

struct PlayerFilterPanel: View {
    @Environment(Store.self) private var store

    var body: some View {
        @Bindable var store = store
        let active = store.filter.activeGroups
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                FilterGroup(title: "Search", active: active.contains("search")) {
                    VStack(spacing: 6) {
                        SuggestionField(placeholder: "Name or club", text: $store.filter.text, options: store.clubs)
                        SuggestionField(placeholder: "Nationality", text: $store.filter.nation, options: store.nations)
                        SuggestionField(placeholder: "Division", text: $store.filter.division, options: store.divisions)
                    }
                    .textFieldStyle(.roundedBorder)
                }

                FilterGroup(title: "Ability & age", active: active.contains("ability")) {
                    Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                        GridRow {
                            Text("Age")
                            HStack(spacing: 4) {
                                NumberField(value: $store.filter.minAge, width: 44)
                                Text("–")
                                NumberField(value: $store.filter.maxAge, width: 44)
                            }
                        }
                        GridRow {
                            Text("Min CA")
                            HStack(spacing: 4) {
                                NumberField(value: $store.filter.minCA, width: 44, zeroIsAny: true)
                                Text("PA")
                                NumberField(value: $store.filter.minPA, width: 44, zeroIsAny: true)
                            }
                        }
                    }
                }

                FilterGroup(title: "Positions", active: active.contains("positions")) {
                    PositionPicker(selected: $store.filter.positions, keys: store.meta?.positionKeys ?? [])
                        .frame(height: 230)
                }

                FilterGroup(title: "Role", active: active.contains("role")) {
                    VStack(alignment: .leading, spacing: 6) {
                        Picker("Role", selection: $store.filter.roleCode) {
                            Text("Best role (any)").tag("")
                            SwiftUI.Section("In possession") {
                                ForEach(Roles.inPossession) { r in Text("\(r.name) (\(r.code))").tag(r.code) }
                            }
                            SwiftUI.Section("Out of possession") {
                                ForEach(Roles.outOfPossession) { r in Text("\(r.name) (\(r.code))").tag(r.code) }
                            }
                        }
                        .labelsHidden()
                        if !store.filter.roleCode.isEmpty {
                            HStack {
                                Text("Min")
                                Slider(value: $store.filter.minRoleScore, in: 0...20, step: 0.5)
                                Text(String(format: "%.1f", store.filter.minRoleScore)).monospacedDigit().frame(width: 32)
                            }
                            Toggle("Include players who don't play there", isOn: $store.filter.roleAnyPosition)
                                .font(.callout)
                                .help("Off: only players who are natural in one of this role's positions (or the positions you picked)")
                        }
                    }
                }

                FilterGroup(title: "Meta & development", active: active.contains("meta")) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Min meta")
                            Slider(value: $store.filter.minMeta, in: 0...20, step: 0.5)
                            Text(String(format: "%.1f", store.filter.minMeta)).monospacedDigit().frame(width: 32)
                        }
                        HStack {
                            Text("Min CA growth")
                            NumberField(value: $store.filter.minGrowth, width: 44, zeroIsAny: true)
                        }
                        Toggle("New regens only", isOn: $store.filter.onlyNew)
                        Toggle("Free agents only", isOn: $store.filter.freeAgentsOnly)
                    }
                }

                FilterGroup(title: "Last season stats", active: active.contains("stats")) {
                    if store.leagueLast == nil {
                        Text("Import your save (Home or Performance) to filter by last season's stats.")
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Min minutes")
                                NumberField(value: $store.filter.minLastMinutes, width: 60, zeroIsAny: true)
                            }
                            HStack {
                                Text("Output")
                                Slider(value: Binding(get: { Double(store.filter.minOutput) }, set: { store.filter.minOutput = Int($0) }),
                                       in: 0...95, step: 5)
                                Text(store.filter.minOutput > 0 ? "≥ \(store.filter.minOutput)" : "any").monospacedDigit().frame(width: 36)
                            }
                            .help("Average percentile of his position's stats among players now in his league (900+ minutes). 50 is typical, 75 is top quarter.")
                            HStack {
                                Text("Rating")
                                Slider(value: $store.filter.minLastRating, in: 0...8, step: 0.1)
                                Text(store.filter.minLastRating > 0 ? String(format: "≥ %.1f", store.filter.minLastRating) : "any")
                                    .monospacedDigit().frame(width: 44)
                            }
                            Text("Tip: combine with a low max CA to find players doing better than their attributes.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }

                FilterGroup(title: "Contract & money (\(store.currency.symbol))", active: active.contains("money")) {
                    VStack(alignment: .leading, spacing: 6) {
                        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                            GridRow { Text("Max value"); NumberField(value: $store.filter.maxValue, width: 120, zeroIsAny: true) }
                            GridRow { Text("Max wage/wk"); NumberField(value: $store.filter.maxWage, width: 120, zeroIsAny: true) }
                            GridRow { Text("Expires by"); NumberField(value: $store.filter.expiringBy, width: 120, grouping: false, zeroIsAny: true) }
                        }
                        Toggle("Transfer listed only", isOn: $store.filter.listedOnly)
                        Toggle("Hide not for sale", isOn: $store.filter.hideNotForSale)
                        Toggle("Worth a bid now", isOn: $store.filter.bidOnly)
                            .help("Free agents, contracts ending within a year, transfer listed, asking below value, release clauses, or barely playing")
                        Toggle("Hide players I can't sign", isOn: $store.filter.hideBlocked)
                            .help("At a British club: foreign players under 18 can't be signed until they turn 18")
                    }
                }

                FilterGroup(title: "Attributes", active: active.contains("attributes")) {
                    AttributeRulesEditor(rules: $store.filter.rules, keys: attributeKeys(store.meta))
                }

                Button("Reset all filters") { store.filter.clearAll() }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .padding(10)
        }
        .background(Theme.bg)
    }

    private func attributeKeys(_ meta: ExportMeta?) -> [String] {
        guard let meta else { return [] }
        let visible = meta.playerAttrKeys.filter { $0 != "LeftFoot" && $0 != "RightFoot" }.sorted()
        return store.hideHidden ? visible : visible + meta.hiddenKeys + meta.personalityKeys
    }
}

/// Position toggles laid out on a pitch; selected positions light up.
struct PositionPicker: View {
    @Binding var selected: Set<String>
    let keys: [String]

    /// The pitch layout, with centre-back, sweeper and keeper spread out so the small buttons don't overlap.
    static func point(_ k: String) -> PitchPoint? {
        switch k {
        case "DC": return PitchPoint(x: 0.5, y: 0.745)
        case "SW": return PitchPoint(x: 0.5, y: 0.845)
        case "GK": return PitchPoint(x: 0.5, y: 0.94)
        default: return PitchLayout.point(k)
        }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                PitchBackground()
                ForEach(keys, id: \.self) { k in
                    if let pt = Self.point(k) {
                        let on = selected.contains(k)
                        Button {
                            if on { selected.remove(k) } else { selected.insert(k) }
                        } label: {
                            Text(k)
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(on ? Color.white : Color.white.opacity(0.85))
                                .frame(width: 40, height: 22)
                                .background(on ? Theme.accent : Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(on ? Color.white : Color.white.opacity(0.25),
                                                                                 lineWidth: on ? 1.5 : 1))
                        }
                        .buttonStyle(.plain)
                        .position(x: pt.x * geo.size.width, y: pt.y * geo.size.height)
                    }
                }
            }
        }
    }
}

struct NumberField: View {
    @Binding var value: Int
    var width: CGFloat = 52
    var grouping = true
    /// For limits where 0 means "no limit": show an empty box reading "Any" instead of 0.
    var zeroIsAny = false
    var body: some View {
        Group {
            if zeroIsAny {
                TextField("Any", text: Binding(
                    get: { value == 0 ? "" : (grouping ? value.formatted() : String(value)) },
                    set: { value = Int($0.filter(\.isNumber)) ?? 0 }))
            } else {
                TextField("", value: $value, format: grouping ? .number : .number.grouping(.never))
            }
        }
        .textFieldStyle(.roundedBorder)
        .multilineTextAlignment(.trailing)
        .frame(width: width)
    }
}

struct AttributeRulesEditor: View {
    @Binding var rules: [AttributeRule]
    let keys: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach($rules) { $rule in
                HStack(spacing: 6) {
                    Picker("", selection: $rule.key) {
                        ForEach(keys, id: \.self) { Text(AttributeGroups.label($0)).tag($0) }
                    }
                    .labelsHidden()
                    Text("≥")
                    Stepper(value: $rule.min, in: 1...20) { AttrBox(value: rule.min) }
                    Button { rules.removeAll { $0.id == rule.id } } label: { Image(systemName: "minus.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
            }
            Button {
                rules.append(AttributeRule(key: keys.first(where: { $0 == "Pace" }) ?? keys.first ?? "Pace", min: 15))
            } label: {
                Label("Add attribute rule", systemImage: "plus.circle")
            }
            .disabled(keys.isEmpty)
        }
    }
}

// MARK: - Player profile

struct PlayerDetail: View {
    let row: PlayerRow
    var onClose: (() -> Void)? = nil
    @Environment(Store.self) private var store

    var body: some View {
        let p = row.person
        let meta = store.meta
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header(p)
                abilityTiles(p)
                if p.cond != nil || p.injr != nil { fitnessCard(p) }
                if let apps = p.apps, apps > 0 { statsCard(p, apps) }
                if let save = store.saveStats {
                    LeagueCard(uid: p.id)
                    CareerCard(uid: p.id, stats: save)
                }
                if let ctx = ScoutContext.bid, p.club != store.myClub { BidCard(row: row, context: ctx) }
                if let a = store.interest(for: row) { interestCard(a) }
                if let meta { insightsCard(meta) }
                if let meta { positionsAndRoles(p, meta) }
                if let attrs = p.a, let meta { attributeCards(attrs, meta) }
                if !store.hideHidden, let meta { hiddenCards(p, meta) }
            }
            .padding(12)
        }
        .background(Theme.bg)
        // Actions live in the panel's part of the window toolbar: buttons placed at the top of the
        // panel's scrolling content were hit-tested a toolbar-height off (clicking ✕ hit Compare).
        .toolbar {
            ToolbarItemGroup {
                Button { store.copyText([p.n]) } label: { Label("Copy Name", systemImage: "doc.on.doc") }
                    .help("Copy the name for FM's search")
                Button { store.toggleCompare(row.id) } label: {
                    Label("Compare", systemImage: store.compareIds.contains(row.id) ? "rectangle.split.3x1.fill" : "rectangle.split.3x1")
                }
                .help("Add to or remove from the comparison")
                Button { store.toggleShortlist(row.id) } label: {
                    Label("Shortlist", systemImage: store.shortlist.contains(row.id) ? "star.fill" : "star")
                }
                .help("Add to or remove from your shortlist")
                if let onClose {
                    Button(action: onClose) { Label("Close", systemImage: "xmark") }
                        .keyboardShortcut(.cancelAction)
                        .help("Close (Esc)")
                }
            }
        }
    }

    /// Red and green flags, plus how much of his potential a young player is likely to reach.
    @ViewBuilder private func insightsCard(_ meta: ExportMeta) -> some View {
        let flags = Flags.of(row.person, meta: meta, includeHidden: !store.hideHidden)
        let dev = Development.outlook(row, meta: meta)
        if !flags.isEmpty || dev != nil {
            VStack(alignment: .leading, spacing: 8) {
                if let dev {
                    HStack(spacing: 8) {
                        Text("Development outlook").font(.callout).foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        Text(dev.label)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(devColor(dev).opacity(0.18), in: Capsule())
                            .foregroundStyle(devColor(dev))
                    }
                    Text("Likely to reach about **\(dev.likelyPeak)** ability (potential \(row.pa), now \(row.ca))")
                        .font(.callout)
                    if !dev.reasons.isEmpty {
                        Text(dev.reasons.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if !flags.isEmpty {
                    if dev != nil { Divider() }
                    FlowLayout(spacing: 6) {
                        ForEach(flags) { f in FlagChip(flag: f) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fmCard()
        }
    }

    private func devColor(_ d: DevelopmentOutlook) -> Color {
        d.realisation >= 0.75 ? Theme.good : d.realisation >= 0.55 ? Theme.fair
            : d.realisation >= 0.4 ? Theme.warn : Theme.bad
    }

    /// Condition, sharpness and any injury, from the last scan.
    private func fitnessCard(_ p: Person) -> some View {
        let out = Fitness.daysOut(p, today: store.meta?.gameDate)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                fitnessValue("Condition", p.cond, p.cond.map(Fitness.conditionLevel))
                fitnessValue("Sharpness", p.shp, p.shp.map(Fitness.sharpnessLevel))
                Spacer(minLength: 0)
            }
            if let out {
                let back = p.injr.map(DateText.dayMonth) ?? "?"
                let from = p.inje.flatMap { $0 != p.injr ? DateText.dayMonth($0) : nil }
                Text("Injured, out about \(out) days. Back " + (from.map { "between \($0) and \(back)" } ?? "by \(back)") + ".")
                    .font(.callout.weight(.medium)).foregroundStyle(Theme.bad)
            }
            Text("As of the last scan. Scan again after matches for fresh values.")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fmCard()
    }

    /// Totals over the matches FM keeps in memory.
    private func statsCard(_ p: Person, _ apps: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                statValue("Matches", "\(apps)")
                statValue("Goals", "\(p.gls ?? 0)")
                statValue("Assists", "\(p.ast ?? 0)")
                statValue("xG", String(format: "%.1f", p.xg ?? 0))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Av rating").font(.caption).foregroundStyle(.secondary)
                    RatingText(rating: p.rat ?? 0).font(.title3.weight(.semibold))
                }
                Spacer(minLength: 0)
            }
            let extra = [Performance.passPct(p).map { "\(Int($0.rounded()))% passes completed" },
                         Performance.kmPerMatch(p).map { String(format: "%.1f km a match", $0) },
                         p.sht.map { "\($0) shots, \(p.sot ?? 0) on target" }].compactMap { $0 }
            if !extra.isEmpty { Text(extra.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
            Text("Over the matches FM keeps in memory, as of the last scan.")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fmCard()
    }

    private func statValue(_ title: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(v).font(.title3.weight(.semibold)).monospacedDigit()
        }
    }

    private func fitnessValue(_ title: String, _ v: Int?, _ level: Fitness.Level?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(v.map { "\($0)%" } ?? "—").font(.title3.weight(.semibold)).monospacedDigit()
                .foregroundStyle(level.map(FitnessColor.color) ?? Color.secondary)
        }
    }

    private func interestCard(_ a: InterestAssessment) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Interest in joining \(store.myClub)").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 4)
                InterestBadge(a: a)
            }
            if !a.reasons.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(a.reasons, id: \.self) { Chip(label: $0) }
                }
            }
            Text("Estimate. FM works this out live and doesn't store it.")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .fmCard()
    }

    // Name, club, age, nationality and actions
    private func header(_ p: Person) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(p.n).font(.title2.bold()).lineLimit(2).minimumScaleFactor(0.7)
                        .contextMenu {
                            Button("Copy Name") { store.copyText([p.n]) }
                        }
                        .help("Right-click to copy the name for FM's search")
                    if row.isNew { Tag(text: "NEW", color: Theme.new) }
                }
                Text(p.club ?? "Free agent").font(.headline)
                if let own = p.own {
                    Text("On loan from \(own)").font(.callout.weight(.medium)).foregroundStyle(Theme.warn)
                }
                if let d = p.div { Text(d).font(.callout).foregroundStyle(.secondary) }
                Text(subtitle(p)).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
        }
        .fmCard()
    }

    private func abilityTiles(_ p: Person) -> some View {
        let sym = store.currency.symbol, rate = store.rate
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
            StarTile(title: "Current ability", value: p.ca)
            StarTile(title: "Potential", value: p.pa)
            Stat(title: "Meta score", value: String(format: "%.1f", row.meta), color: AttrColor.color(Int(row.meta.rounded())))
            if row.growth != PlayerRow.noGrowth {
                Stat(title: "CA growth", value: row.growth > 0 ? "+\(row.growth)" : "\(row.growth)",
                     color: row.growth > 0 ? Theme.good : row.growth < 0 ? Theme.bad : .secondary)
            }
            Stat(title: "Value", value: Money.format(p.val, symbol: sym, perGbp: rate))
            Stat(title: "Wage / week", value: Money.format(p.wage, symbol: sym, perGbp: rate))
            Stat(title: "Contract", value: p.exp.map { DateText.monthYear($0) } ?? "—")
            if p.lst == true { Stat(title: "Status", value: "Listed", color: Theme.warn) }
            if p.nfs == true { Stat(title: "Status", value: "Not for sale", color: Theme.bad) }
        }
    }

    private func roleLine(_ i: Int, _ meta: ExportMeta) -> some View {
        let r = Roles.all[i]
        let natural = !row.positionSet.isDisjoint(with: Set(r.positions.compactMap { meta.positionKeys.firstIndex(of: $0) }))
        return HStack(spacing: 6) {
            Text(r.name).font(.callout).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(natural ? Color.primary : Color.secondary)
            Spacer(minLength: 4)
            ProgressView(value: min(row.roleScores[i], 20), total: 20)
                .tint(AttrColor.color(Int(row.roleScores[i].rounded())))
                .frame(width: 60)
            Text(String(format: "%.1f", row.roleScores[i])).font(.callout.bold()).monospacedDigit()
                .frame(width: 32, alignment: .trailing)
        }
    }

    private func positionsAndRoles(_ p: Person, _ meta: ExportMeta) -> some View {
        let posIdx = { (r: Role) in Set(r.positions.compactMap { meta.positionKeys.firstIndex(of: $0) }) }
        func best(_ phase: Phase, _ n: Int) -> [Int] {
            let all = Roles.all.indices.filter { Roles.all[$0].phase == phase }
                .sorted { row.roleScores[$0] > row.roleScores[$1] }
            let natural = all.filter { !row.positionSet.isDisjoint(with: posIdx(Roles.all[$0])) }
            return Array((natural.count >= 3 ? natural : natural + all.filter { !natural.contains($0) }).prefix(n))
        }
        let ipTop = best(.inPossession, 5), oopTop = best(.outOfPossession, 3)
        let pitch = PositionPitch(familiarity: p.pos ?? [], keys: meta.positionKeys).frame(width: 118)
        let roles = VStack(alignment: .leading, spacing: 5) {
            Text("IN POSSESSION").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(ipTop, id: \.self) { roleLine($0, meta) }
            Text("OUT OF POSSESSION").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
            ForEach(oopTop, id: \.self) { roleLine($0, meta) }
        }
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 14) { pitch; roles.frame(minWidth: 220) }
            VStack(alignment: .leading, spacing: 12) { pitch; roles }
        }
        .fmCard()
    }

    private func attributeCards(_ attrs: [UInt8], _ meta: ExportMeta) -> some View {
        let values = zipValues(meta.playerAttrKeys, attrs)
        var groups: [(String, [String])] = []
        if row.isGoalkeeper { groups.append(("Goalkeeping", AttributeGroups.goalkeeping)) }
        groups.append(("Technical", AttributeGroups.technical))
        groups.append(("Mental", AttributeGroups.mental))
        groups.append(("Physical", AttributeGroups.physical))
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 10, alignment: .top)], alignment: .leading, spacing: 10) {
            ForEach(groups, id: \.0) { g in
                AttrGroupCard(title: g.0, keys: g.1, values: values)
            }
        }
    }

    private func hiddenCards(_ p: Person, _ meta: ExportMeta) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 10, alignment: .top)], alignment: .leading, spacing: 10) {
            AttrGroupCard(title: "Hidden", keys: meta.hiddenKeys, values: zipValues(meta.hiddenKeys, p.h))
            AttrGroupCard(title: "Personality", keys: meta.personalityKeys, values: zipValues(meta.personalityKeys, p.p))
        }
    }

    private func subtitle(_ p: Person) -> String {
        var parts = ["\(row.age) years", p.nat ?? "—"]
        if let h = p.ht { parts.append("\(h) cm") }
        switch p.ft {
        case "L": parts.append("left foot")
        case "R": parts.append("right foot")
        case "B": parts.append("both feet")
        default: break
        }
        if !row.positions.isEmpty { parts.append(row.positions) }
        return parts.joined(separator: " · ")
    }

    private func zipValues(_ keys: [String], _ vals: [UInt8]?) -> [String: Int] {
        guard let vals else { return [:] }
        var d: [String: Int] = [:]
        for (i, k) in keys.enumerated() where i < vals.count { d[k] = Int(vals[i]) }
        return d
    }
}

struct AttrGroupCard: View {
    let title: String
    let keys: [String]
    let values: [String: Int]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 3)
            ForEach(keys, id: \.self) { k in
                HStack(spacing: 6) {
                    Text(AttributeGroups.label(k)).font(.callout).lineLimit(1).minimumScaleFactor(0.75)
                    Spacer(minLength: 4)
                    AttrBox(value: values[k] ?? 0)
                }
            }
        }
        .fmCard(padding: 10)
    }
}

struct StarTile: View {
    let title: String
    let value: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            HStack(spacing: 6) {
                Text(value > 0 ? "\(value)" : "—").font(.title3.bold()).monospacedDigit()
                StarsView(value: Stars.value(value), size: 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.stroke))
    }
}

struct Stat: View {
    let title: String
    let value: String
    var color: Color = .primary
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.title3.bold()).monospacedDigit().foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.stroke))
    }
}

struct Tag: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.caption.bold()).foregroundStyle(color).padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }
}

// MARK: - Searches menu

struct PresetsMenu: View {
    @Environment(Store.self) private var store
    @State private var naming = false
    @State private var newName = ""

    var body: some View {
        Menu {
            SwiftUI.Section("Ready-made") {
                ForEach(store.builtInPresets) { p in
                    Button(p.name) { store.applyPreset(p) }
                }
            }
            if !store.savedPresets.isEmpty {
                SwiftUI.Section("Saved") {
                    ForEach(store.savedPresets) { p in
                        Button(p.name) { store.applyPreset(p) }
                    }
                }
                Menu("Delete saved search") {
                    ForEach(store.savedPresets) { p in
                        Button(p.name, role: .destructive) { store.deletePreset(p) }
                    }
                }
            }
            Divider()
            Button("Save current filters…") { newName = ""; naming = true }
        } label: {
            Label("Searches", systemImage: "bookmark")
        }
        .fixedSize()
        .alert("Save search", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Save") { store.saveCurrentFilter(as: newName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves all current filters under this name.")
        }
    }
}

/// A green or red flag with the attribute behind it as a tooltip.
struct FlagChip: View {
    let flag: PlayerFlag
    var body: some View {
        Label(flag.text, systemImage: flag.good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .font(.callout)
            .lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background((flag.good ? Theme.good : Theme.bad).opacity(0.10), in: Capsule())
            .foregroundStyle(flag.good ? Theme.good : Theme.bad)
            .help(flag.detail)
    }
}

/// When to bid for a player, and why.
struct BidCard: View {
    let row: PlayerRow
    let context: BidContext

    var body: some View {
        let signals = BidSignals.of(row, context)
        if !signals.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("When to bid").font(.headline)
                    Spacer()
                    if let a = BidSignals.advice(signals) {
                        Text(a.text).font(.callout.weight(.semibold)).foregroundStyle(BidColor.color(a.kind))
                    }
                }
                ForEach(signals) { s in
                    Label {
                        Text(s.text).font(.callout)
                    } icon: {
                        Image(systemName: s.kind == .opportunity ? "checkmark.circle" : s.kind == .blocked ? "xmark.octagon" : "exclamationmark.triangle")
                            .foregroundStyle(BidColor.color(s.kind))
                    }
                }
                if let n2 = row.person.nat2, !n2.isEmpty {
                    Text("Also holds: " + n2.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fmCard()
        }
    }
}
