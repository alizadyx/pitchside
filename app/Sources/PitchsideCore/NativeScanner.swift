import Foundation

/// Reads every player and staff member from FM's memory through a `MemorySource` (the in-game agent)
/// and builds the same export the BepInEx plugin writes. A port of the plugin's Dumper.cs: the class
/// census finds person objects by C++ class and sub-object offset, then their fields are read in bulk.
public final class NativeScanner {
    public struct Result: Sendable {
        public let export: ExportFile
        public let diagnostics: String
        public let players: Int
        public let staff: Int
        /// The class map, to reuse on the next scan of the same game process.
        public let census: Census
    }

    public typealias Progress = @Sendable (Double, String) -> Void

    let mem: MemorySource
    let cfg: ScanOffsets
    let version: String

    public init(memory: MemorySource, offsets: ScanOffsets, readerVersion: String) {
        mem = memory; cfg = offsets; version = readerVersion
    }

    // One person being read.
    final class Rec {
        var uid: UInt32 = 0
        var isPlayer = true
        var name: String?, surname: String?, nation: String?, club: String?, division: String?, dob: String?, expires: String?, foot: String?
        var ca = 0, pa = 0, height = 0, job = 0, female = false, curRep = 0, worldRep = 0, statusFlags = 0, teamRep = 0, teamAge = 0
        var ownerClub: String?
        var condRaw: Int?, shpRaw: Int?, jadRaw: Int?, injHolder: UInt64 = 0, injCount = 0
        var injBack: String?, injEarliest: String?
        var dbIndex: UInt32 = 0
        var apps = 0, gls = 0, ast = 0, sht = 0, sot = 0, pas = 0, pcm = 0
        var xg = 0.0, xa = 0.0, dst = 0.0, ratSum = 0.0
        var value: Int64 = -1, asking: Int64 = -1, wage: Int64 = -1
        var person: UInt64 = 0, objStart: UInt64 = 0, teamAddr: UInt64 = 0
        var attrs: [UInt8]?, hidden: [UInt8]?, personality: [UInt8]?, positions: [UInt8]?, staffAttrs: [UInt8]?
        // pointers still to resolve
        var first: UInt64 = 0, second: UInt64 = 0, common: UInt64 = 0, nationPtr: UInt64 = 0, contract: UInt64 = 0
    }

    struct TeamInfo { var club: String?; var div: String?; var rep: Int; var age: Int }

    /// database: 0 men, 1 women, 2 both.
    /// `reuse`: the class map from an earlier scan of the same game process. Classes don't move while the
    /// game runs, so the full memory pass that finds them can be skipped.
    public func scan(database: Int = 0, club myClub: String? = nil, reuse: Census? = nil, progress: Progress? = nil) throws -> Result {
        let started = Date()
        progress?(0.02, reuse == nil ? "Mapping memory…" : "Finding players…")
        let census = try reuse ?? Perf.measure("scan: class census") { try mem.census(engineFilter: cfg.engineImage) }
        let byVT = Dictionary(census.classes.map { ($0.vtable, $0) }, uniquingKeysWith: { a, _ in a })

        // Which classes are people (and which sub-object is the person), and which are teams.
        var playerSet = Set(cfg.playerOffsets), staffSet = Set(cfg.staffOffsets)
        let playerTypes = Set(cfg.playerTypes), staffTypes = Set(cfg.staffTypes)
        if playerTypes.isEmpty { playerSet.remove(0) }
        if staffTypes.isEmpty { staffSet.remove(0) }
        enum Kind { case player, staff, team, stats }
        var wanted: [UInt64] = [], kinds: [Kind] = [], subs: [Int] = []
        for c in census.classes {
            let sub = c.subObject
            if sub == 0, let t = cfg.club.teamType, c.name == t {
                wanted.append(c.vtable); kinds.append(.team); subs.append(0); continue
            }
            if sub == 0, c.name == cfg.matchStats.type {
                wanted.append(c.vtable); kinds.append(.stats); subs.append(0); continue
            }
            let isPlayer: Bool
            if let n = c.name, let pinned = cfg.playerTypeOffsets[n] { isPlayer = sub == pinned }
            else { isPlayer = playerSet.contains(sub) && (playerTypes.isEmpty || (c.name.map(playerTypes.contains) ?? false)) }
            let isStaff = !isPlayer && staffSet.contains(sub) && (staffTypes.isEmpty || (c.name.map(staffTypes.contains) ?? false))
            if isPlayer || isStaff { wanted.append(c.vtable); kinds.append(isPlayer ? .player : .staff); subs.append(sub) }
        }
        guard kinds.contains(.player) || kinds.contains(.staff) else {
            let named = census.classes.filter { $0.name != nil }
            let db = named.filter { $0.name!.hasPrefix("N2db") }
            let top = db.sorted { $0.count > $1.count }.prefix(6).map { "\($0.name!) ×\($0.count) @0x\(String($0.subObject, radix: 16))" }
            throw AgentError.agent("No player classes found in memory (\(census.classes.count) classes in '\(cfg.engineImage)', "
                + "\(named.count) named, \(db.count) database classes\(top.isEmpty ? "" : ": " + top.joined(separator: ", "))). "
                + "Load a save in FM first; if one is loaded, send this message.")
        }
        progress?(0.25, "Finding players and staff…")
        let hits = try mem.find(wanted)

        let p = cfg.player, s = cfg.staff, pe = cfg.person
        let personSpan = ([pe.firstName, pe.secondName, pe.commonName, pe.nation, pe.dob, pe.contract, pe.club, pe.gender, cfg.objUid]
                          + pe.personality.map(\.1)).max()! + 16
        let playerSpan = [p.ca, p.pa, p.currentRep, p.worldRep, p.height, p.positions + p.positionKeys.count, p.value, p.askingPrice,
                          p.condition, p.sharpness, p.jadedness, p.injuries + 6,
                          p.attributes + (p.attributeMap.map(\.1) + p.hiddenMap.map(\.1)).max()!].max()! + 16
        let staffSpan = [s.ca, s.pa, s.currentRep, s.worldRep, s.attributes + (s.attributeMap.map(\.1).max() ?? 0)].max()! + 16

        var teamObjs: [UInt64] = [], statObjs: [UInt64] = []
        var personHits: [(addr: UInt64, sub: Int, player: Bool)] = []
        for h in hits {
            switch kinds[h.index] {
            case .team: teamObjs.append(h.address)
            case .stats: statObjs.append(h.address)
            case .player: personHits.append((h.address, subs[h.index], true))
            case .staff: personHits.append((h.address, subs[h.index], false))
            }
        }

        // Blocks.
        progress?(0.35, "Reading \(personHits.count.formatted()) people…")
        var players: [UInt32: Rec] = [:], staff: [UInt32: Rec] = [:]
        var skippedGender = 0, rejected = 0
        var rejects: [String] = []
        var order: [Rec] = []
        // In slices, so only a slice of raw objects is held at a time.
        var blocks: [[UInt8]?] = [], sliceStart = 0
        let slice = 20_000
        for (k, h) in personHits.enumerated() {
            if k == sliceStart + blocks.count || k == 0 {
                sliceStart = k
                blocks = try mem.gather(personHits[k..<min(k + slice, personHits.count)].map { h in
                    (h.addr - UInt64(h.sub), max(h.sub + personSpan, h.player ? playerSpan : staffSpan))
                })
                progress?(0.35 + 0.2 * Double(k) / Double(max(personHits.count, 1)), "Reading \(personHits.count.formatted()) people…")
            }
            guard let b = blocks[k - sliceStart] else { continue }
            let sub = h.sub
            let uid = u32(b, sub + cfg.objUid)
            if uid == 0 || uid == .max { continue }
            if h.player ? players[uid] != nil : staff[uid] != nil { continue }
            let female = (Int(b[safe: sub + pe.gender]) & pe.genderFemaleBit) != 0
            if female ? database == 0 : database == 1 { skippedGender += 1; continue }
            guard let r = h.player ? readPlayer(b) : readStaff(b) else {
                rejected += 1
                if rejects.count < 3000 {
                    rejects.append("\(h.player ? "player" : "staff") uid \(uid): ability out of range (CA \(u16(b, h.player ? p.ca : s.ca)), PA \(u16(b, h.player ? p.pa : s.pa))) @ \(hex(h.addr - UInt64(sub)))")
                }
                continue
            }
            r.uid = uid; r.person = h.addr; r.objStart = h.addr - UInt64(sub); r.female = female
            r.first = ptr(u64(b, sub + pe.firstName)); r.second = ptr(u64(b, sub + pe.secondName))
            r.common = ptr(u64(b, sub + pe.commonName)); r.nationPtr = ptr(u64(b, sub + pe.nation))
            r.contract = ptr(u64(b, sub + pe.contract))
            r.dbIndex = u32(b, sub + cfg.matchStats.personDbIndex)
            r.dob = FMDate.iso(u32(b, sub + pe.dob))
            r.personality = pe.personality.map { let x = b[safe: sub + $0.1]; return (1...20).contains(x) ? x : 0 }
            if h.player { players[uid] = r } else { staff[uid] = r }
            order.append(r)
        }

        // Names: [field] -> outer, [outer] -> inner, text at inner + TextOffset (nested strings).
        progress?(0.55, "Reading names…")
        let fields = order.flatMap { [$0.common, $0.first, $0.second] }
        let names = try strings(at: fields, nested: cfg.stringsNested, max: 160)
        for (i, r) in order.enumerated() {
            let common = names[i * 3], first = names[i * 3 + 1], second = names[i * 3 + 2]
            var display = common
            if !plausible(display) {
                display = [first, second].compactMap { $0 }.filter(plausible).joined(separator: " ")
                if plausible(first), plausible(second) { r.surname = second }
            }
            r.name = plausible(display) ? display : nil
        }
        var kept: [Rec] = []
        for r in order {
            if r.name == nil {
                rejected += 1
                if r.isPlayer { players[r.uid] = nil } else { staff[r.uid] = nil }
                if rejects.count < 3000 { rejects.append("\(r.isPlayer ? "player" : "staff") uid \(r.uid): no usable name CA \(r.ca) @ \(hex(r.objStart))") }
            } else { kept.append(r) }
        }
        for uid in players.keys { staff[uid] = nil }                // player-coaches: keep as player
        kept = kept.filter { $0.isPlayer || players[$0.uid] == nil }

        // Nations (few hundred, cached).
        progress?(0.65, "Reading nations and contracts…")
        let nationPtrs = Array(Set(kept.map(\.nationPtr).filter { $0 != 0 }))
        let shortNames = try strings(at: nationPtrs.map { $0 + UInt64(pe.nationShortName) }, nested: false, max: 160, fieldsAreAddresses: true)
        let longNames = try strings(at: nationPtrs.map { $0 + UInt64(pe.nationName) }, nested: false, max: 160, fieldsAreAddresses: true)
        var nationName: [UInt64: String] = [:]
        for (i, n) in nationPtrs.enumerated() { if let x = shortNames[i] ?? longNames[i] { nationName[n] = x } }
        for r in kept { r.nation = nationName[r.nationPtr] }

        // Contracts.
        let c = cfg.contract
        let conSpan = [c.team + 8, c.weeklyWage + 4, c.expiry + 4, c.job + 1, c.statusFlags + 1, c.signed + 4].max()!
        let withContract = kept.filter { $0.contract != 0 }
        let cons = try mem.gather(withContract.map { ($0.contract, conSpan) })
        var signedVotes: [UInt32: Int] = [:]
        var dateVotes: [UInt32: Int] = [:]
        for (i, r) in withContract.enumerated() {
            guard let b = cons[i] else { continue }
            r.wage = money(u32(b, c.weeklyWage))
            r.expires = FMDate.iso(u32(b, c.expiry))
            if let e = r.expires, e < "2000" { r.expires = nil }
            r.statusFlags = Int(b[safe: c.statusFlags])
            if c.signed > 0 {
                let sd = u32(b, c.signed)
                if (2020...2080).contains(FMDate.year(sd)) { signedVotes[sd, default: 0] += 1 }
            }
            if !r.isPlayer { r.job = Int(b[safe: c.job]) }
            r.teamAddr = ptr(u64(b, c.team))
        }

        // Teams: names, league, reputation, age limit, squad lists.
        progress?(0.75, "Reading clubs and squads…")
        let teamAddrs = Array(Set(kept.map(\.teamAddr).filter { $0 != 0 } + teamObjs))
        let teams = try resolveTeams(teamAddrs, votes: &dateVotes)
        for r in kept where r.teamAddr != 0 {
            if let t = teams.info[r.teamAddr] { r.club = t.club; r.division = t.div; r.teamRep = t.rep; r.teamAge = t.age }
        }
        let squadSummary = try assignSquads(teamObjs: teamObjs, players: kept.filter(\.isPlayer), teams: teams, census: byVT)

        // In-game date: the latest contract signing seen at least twice, else the most common team date.
        var gameDate: String?
        if let d = signedVotes.filter({ $0.value >= 2 }).keys.max() { gameDate = FMDate.iso(d) }
        if gameDate == nil, let top = dateVotes.max(by: { $0.value < $1.value }), top.value >= 3 { gameDate = FMDate.iso(top.key) }

        // Injuries still running on the game date.
        progress?(0.88, "Reading injuries…")
        let injured = try readInjuries(kept.filter(\.isPlayer), gameDate: gameDate)
        progress?(0.9, "Reading match stats…")
        let stats = try readMatchStats(statObjs, players: kept.filter(\.isPlayer))

        // Your club's next fixture: its top senior team's schedule.
        var nextMatch: String?
        if let myClub, !myClub.isEmpty {
            let mine = teams.info.filter { $0.value.club == myClub && ($0.value.age == 0 || $0.value.age >= 100) }
            if let top = mine.max(by: { $0.value.rep < $1.value.rep }), let d = teams.nextMatch[top.key] { nextMatch = FMDate.iso(d) }
        }

        // Export.
        progress?(0.92, "Writing export…")
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        var warnings: [String] = []
        let unreadFrac = census.heapBytes == 0 ? 0 : Double(census.unreadBytes) / Double(census.heapBytes)
        if unreadFrac > 0.05 { warnings.append("\(Int(unreadFrac * 100))% of memory could not be read during the scan.") }
        if !cfg.verified { warnings.append("Offsets are not verified for this game version — compare a few players with the game.") }
        let pCount = kept.filter(\.isPlayer).count, sCount = kept.count - pCount
        if pCount < 100 { warnings.append("Very few players found — offsets are probably wrong.") }
        if gameDate == nil { warnings.append("In-game date not found — set the season year in the app's settings for correct ages.") }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let meta = ExportMeta(scannedAt: fmt.string(from: Date()), gameDate: gameDate, offsetsVersion: cfg.version,
                              offsetsVerified: cfg.verified, plugin: version, scanMs: ms,
                              playerAttrKeys: p.attributeMap.map(\.0), hiddenKeys: p.hiddenMap.map(\.0),
                              personalityKeys: pe.personality.map(\.0), positionKeys: p.positionKeys,
                              staffAttrKeys: s.attributeMap.map(\.0), warnings: warnings, nextMatch: nextMatch,
                              fitness: p.condition > 0 ? true : nil, matchStats: stats.records > 0 ? stats.records : nil)
        let export = ExportFile(meta: meta, players: kept.filter(\.isPlayer).map(person), staff: kept.filter { !$0.isPlayer }.map(person))
        var diag = diagnostics(census: census, players: pCount, staff: sCount, skippedGender: skippedGender, rejected: rejected,
                               ms: ms, squads: squadSummary, rejects: rejects)
        diag += "\nMatch stats: \(stats.summary)\n"
        diag += fitnessSample(kept.filter { $0.isPlayer && $0.club != nil && $0.club == myClub }, injured: injured)
        progress?(1, "Scan finished")
        return Result(export: export, diagnostics: diag, players: pCount, staff: sCount, census: census)
    }

    // MARK: records

    func readPlayer(_ b: [UInt8]) -> Rec? {
        let p = cfg.player
        let ca = u16(b, p.ca)
        var pa = u16(b, p.pa)
        guard (1...200).contains(ca) else { return nil }
        if !(1...200).contains(pa) { pa = 0 }
        let r = Rec()
        r.isPlayer = true; r.ca = ca; r.pa = pa
        r.attrs = p.attributeMap.map { scaled(b[safe: p.attributes + $0.1], p.attributeScale) }
        r.hidden = p.hiddenMap.map { scaled(b[safe: p.attributes + $0.1], p.attributeScale) }
        r.positions = (0..<p.positionKeys.count).map { min(b[safe: p.positions + $0], 20) }
        let h = u16(b, p.height)
        r.height = (140...220).contains(h) ? h : 0
        r.value = money(u32(b, p.value))
        r.asking = money(u32(b, p.askingPrice))
        r.curRep = u16(b, p.currentRep); r.worldRep = u16(b, p.worldRep)
        if p.condition > 0 { r.condRaw = i16(b, p.condition) }
        if p.sharpness > 0 { r.shpRaw = i16(b, p.sharpness) }
        if p.jadedness > 0 { r.jadRaw = i16(b, p.jadedness) }
        if p.injuries > 0 { r.injHolder = ptr(u64(b, p.injuries)) }
        if let lf = p.attributeMap.first(where: { $0.0 == "LeftFoot" }), let rf = p.attributeMap.first(where: { $0.0 == "RightFoot" }) {
            let l = Int(scaled(b[safe: p.attributes + lf.1], p.attributeScale)), rr = Int(scaled(b[safe: p.attributes + rf.1], p.attributeScale))
            r.foot = l >= 14 && rr >= 14 ? "B" : rr >= l ? "R" : "L"
        }
        return r
    }

    func readStaff(_ b: [UInt8]) -> Rec? {
        let s = cfg.staff
        var ca = u16(b, s.ca), pa = u16(b, s.pa)
        if !(1...200).contains(ca) { ca = 0 }
        if !(1...200).contains(pa) { pa = 0 }
        let r = Rec()
        r.isPlayer = false; r.ca = ca; r.pa = pa
        r.curRep = u16(b, s.currentRep); r.worldRep = u16(b, s.worldRep)
        let raw = Set(s.rawKeys)
        r.staffAttrs = s.attributeMap.map { scaled(b[safe: s.attributes + $0.1], raw.contains($0.0) ? 1 : s.attributeScale) }
        return r
    }

    static let jobs: [Int: String] = [
        1: "Player", 2: "Coach", 3: "Player/Coach", 4: "Chairman", 6: "Director", 8: "Managing Director", 10: "Director of Football",
        12: "Physio", 14: "Scout", 16: "Manager", 17: "Player/Manager", 20: "Assistant Manager", 21: "Player/Assistant Manager",
        22: "Set Piece Coach", 24: "General Manager", 26: "Fitness Coach", 27: "Player/Fitness Coach", 34: "Goalkeeping Coach",
        35: "Player/GK Coach", 36: "Head of Performance Analysis", 38: "Club Doctor", 40: "Head of Sports Science", 42: "Data Analyst",
        44: "Chief Scout", 45: "Player/Chief Scout", 46: "Doctor", 48: "Sports Scientist", 49: "Player/Youth Coach", 50: "Head Physio",
        52: "U19 Manager", 54: "First-Team Coach", 64: "Head of Youth Development", 65: "Player/Head of Youth", 66: "Owner",
        70: "President", 86: "Loan Manager", 88: "Technical Director", 144: "Caretaker Manager",
        // FM27's analysts (identified from their attributes: Analysing Data is their best by far).
        58: "Head of Data Analysis", 60: "Data Analyst", 62: "Data Analyst",
    ]

    /// Injury lists: holder -> std::vector of injury pointers -> start date and min/max days out.
    /// Keeps, per player, the injury that runs latest past the game date. Returns how many are injured.
    func readInjuries(_ players: [Rec], gameDate: String?) throws -> Int {
        let p = cfg.player
        guard p.injuries > 0, let today = gameDate else { return 0 }
        let withHolder = players.filter { $0.injHolder != 0 }
        let holders = try mem.gather(withHolder.map { ($0.injHolder, 16) })
        var lists: [(r: Rec, begin: UInt64, len: Int)] = []
        for (i, r) in withHolder.enumerated() {
            guard let b = holders[i] else { continue }
            let s = ptr(u64(b, 0)), e = ptr(u64(b, 8))
            if s != 0, e > s, (e - s) % 8 == 0, e - s <= 8 * 64 { lists.append((r, s, Int(e - s))) }
        }
        let arrays = try mem.gather(lists.map { ($0.begin, $0.len) })
        var items: [(r: Rec, addr: UInt64)] = []
        for (i, l) in lists.enumerated() {
            guard let b = arrays[i] else { continue }
            for off in stride(from: 0, to: b.count - 7, by: 8) {
                let q = ptr(u64(b, off))
                if q != 0 { items.append((l.r, q)); l.r.injCount += 1 }
            }
        }
        let span = max(p.injuryStart + 4, p.injuryMaxDays + 2, p.injuryMinDays + 2)
        let recs = try mem.gather(items.map { ($0.addr, span) })
        var injured = Set<ObjectIdentifier>()
        for (i, it) in items.enumerated() {
            guard let b = recs[i] else { continue }
            let maxDays = u16(b, p.injuryMaxDays), minDays = u16(b, p.injuryMinDays)
            guard (1...1000).contains(maxDays), minDays <= maxDays,
                  let back = FMDate.adding(u32(b, p.injuryStart), days: maxDays), back > today else { continue }
            if it.r.injBack == nil || back > it.r.injBack! {
                it.r.injBack = back
                it.r.injEarliest = FMDate.adding(u32(b, p.injuryStart), days: minDays)
            }
            injured.insert(ObjectIdentifier(it.r))
        }
        return injured.count
    }

    /// Match stat records: each points at a person by database index. The field block is checked at
    /// several shifts and the one where most records are plausible wins (the Mac layout may differ from
    /// the Windows map). Duplicate copies of one record are counted once.
    func readMatchStats(_ objs: [UInt64], players: [Rec]) throws -> (records: Int, summary: String) {
        guard !objs.isEmpty else { return (0, "no \(cfg.matchStats.type) objects in memory") }
        let m = cfg.matchStats
        // Which field of a person holds the number the records point at? Look for the offset whose values
        // are the records' person numbers (Windows keeps it at person+0x8; the Mac build doesn't).
        // First place the block by the rating and shirt number alone, to know where the person number is.
        let shifts0 = Array(stride(from: -0x10, through: 0x40, by: 4))
        let peek = try mem.gather(objs.prefix(2000).map { ($0, 0x100 + 0x40) }).compactMap { $0 }
        let pre = shifts0.max { a, b in
            func ok(_ sh: Int) -> Int {
                peek.filter { m.personIndex + sh >= 0 && u32($0, m.personIndex + sh) != 0 && (100...1000).contains(i16($0, m.rating + sh))
                    && (0...99).contains(Int($0[safe: m.shirt + sh])) }.count
            }
            let x = ok(a), y = ok(b)
            return x != y ? x < y : abs(a) > abs(b)
        } ?? 0
        let idxRaw = try mem.gather(objs.map { ($0 + UInt64(m.personIndex + pre), 4) })
        let wanted = Set(idxRaw.compactMap { $0.map { u32($0, 0) } }.filter { $0 != 0 && $0 != .max })
        var indexNote = "person index at person+0x\(String(m.personDbIndex, radix: 16)) (configured)"
        var report = ""
        if let rel = try findPersonIndex(wanted, players: players, report: &report) {
            let vals = try mem.gather(players.map { (UInt64(Int64($0.person) + Int64(rel)), 4) })
            for (r, v) in zip(players, vals) { r.dbIndex = v.map { u32($0, 0) } ?? 0 }
            indexNote = "person index found at person\(rel >= 0 ? "+" : "-")0x\(String(abs(rel), radix: 16))"
        }
        indexNote += report
        var byIndex: [UInt32: Rec] = [:]
        for r in players where r.dbIndex != 0 { byIndex[r.dbIndex] = r }
        let shifts = Array(stride(from: -0x10, through: 0x40, by: 4))
        let fields = [m.personIndex, m.xg, m.xa, m.distance, m.rating, m.shirt, m.goals, m.assists, m.shots, m.onTarget,
                      m.passes, m.passesCompleted]
        let span = fields.max()! + 4 + shifts.last!
        // Find the shift on a sample, then read everything.
        let sample = try mem.gather(objs.prefix(4000).map { ($0, span) }).compactMap { $0 }
        func plausible(_ b: [UInt8], _ sh: Int) -> Bool {
            guard m.personIndex + sh >= 0, byIndex[u32(b, m.personIndex + sh)] != nil else { return false }
            let r = i16(b, m.rating + sh)
            return (100...1000).contains(r) && (0...99).contains(Int(b[safe: m.shirt + sh]))
        }
        var best = (shift: 0, hits: -1)
        for sh in shifts {
            let hits = sample.filter { plausible($0, sh) }.count
            if hits > best.hits || (hits == best.hits && sh == 0) { best = (sh, hits) }
        }
        let rate = sample.isEmpty ? 0 : Double(best.hits) / Double(sample.count)
        guard best.hits > 0, rate >= 0.2 else {
            return (0, "\(indexNote); \(objs.count) records, but none matched the expected layout (best shift \(best.shift), \(best.hits) of \(sample.count)); stats skipped"
                + (try layoutProbe(objs, players: players)))
        }
        let sh = best.shift
        var seen = Set<Int>(), used = 0, dupes = 0
        var start = 0
        while start < objs.count {
            let slice = objs[start..<min(start + 20_000, objs.count)]
            start += slice.count
            for b in try mem.gather(slice.map { ($0, span) }) {
                guard let b, plausible(b, sh), let r = byIndex[u32(b, m.personIndex + sh)] else { continue }
                let key = Array(b[(m.personIndex + sh)..<min(b.count, m.passesCompleted + sh + 1)])
                if !seen.insert(key.hashValue).inserted { dupes += 1; continue }
                used += 1
                r.apps += 1
                r.gls += Int(b[safe: m.goals + sh]); r.ast += Int(b[safe: m.assists + sh])
                r.sht += Int(b[safe: m.shots + sh]); r.sot += Int(b[safe: m.onTarget + sh])
                r.pas += Int(b[safe: m.passes + sh]); r.pcm += Int(b[safe: m.passesCompleted + sh])
                let xg = f32(b, m.xg + sh), xa = f32(b, m.xa + sh), d = f32(b, m.distance + sh)
                if xg.isFinite, (0...10).contains(xg) { r.xg += xg }
                if xa.isFinite, (0...10).contains(xa) { r.xa += xa }
                // metres or km per match: anything over 100 is metres
                if d.isFinite, d > 0, d < 20_000 { r.dst += d > 100 ? d / 1000 : d }
                r.ratSum += Double(i16(b, m.rating + sh)) / 100
            }
        }
        let withApps = players.filter { $0.apps > 0 }.count
        return (used, "\(indexNote); \(objs.count) records, layout shift \(sh >= 0 ? "+" : "")\(sh) (\(best.hits) of \(sample.count) sampled matched), "
            + "\(used) used, \(dupes) duplicates skipped, \(withApps) players with matches")
    }

    /// The offset (from the person sub-object) where most players hold one of the records' person numbers.
    /// Reads 0x800 bytes of each player object (2-byte steps) and keeps the counts for the diagnostics.
    func findPersonIndex(_ wanted: Set<UInt32>, players: [Rec], report: inout String) throws -> Int? {
        let lo = wanted.min() ?? 0, hi = wanted.max() ?? 0
        report = "\n  record person numbers: \(wanted.count) distinct, \(lo)...\(hi); players scanned \(players.count)"
        guard wanted.count >= 20 else { return nil }
        var counts: [Int: Int] = [:]
        let span = 0x800
        var start = 0
        while start < players.count {
            let slice = Array(players[start..<min(start + 20_000, players.count)])
            start += slice.count
            for (r, b) in zip(slice, try mem.gather(slice.map { ($0.objStart, span) })) {
                guard let b else { continue }
                let sub = Int(r.person - r.objStart)
                for off in stride(from: 0, to: b.count - 3, by: 2) {
                    let v = u32(b, off)
                    if v >= lo, v <= hi, wanted.contains(v) { counts[off - sub, default: 0] += 1 }
                }
            }
        }
        let ranked = counts.sorted { $0.value > $1.value }
        report += "\n  best person offsets (from the person, hits): " + ranked.prefix(8)
            .map { "\($0.key >= 0 ? "+" : "-")0x\(String(abs($0.key), radix: 16)):\($0.value)" }.joined(separator: " ")
        // FM keeps the number in two places (person+0x118 and a copy further on), so the top two can be
        // close; what matters is that they stand well clear of the rest. Prefer the configured one, then
        // the one nearest the person's start.
        guard let top = ranked.first, top.value >= 10 else { return nil }
        let third = ranked.dropFirst(2).first?.value ?? 0
        guard top.value >= 2 * third else { return nil }
        let leaders = ranked.prefix(2).filter { $0.value * 10 >= top.value * 8 }.map(\.key)
        if leaders.contains(cfg.matchStats.personDbIndex) { return cfg.matchStats.personDbIndex }
        return leaders.min { abs($0) < abs($1) } ?? top.key
    }

    /// When the layout doesn't match: which offsets of a record hold something that points at a player
    /// (pointer to the object or person, database index, unique id), where a 1–10 rating could sit,
    /// and a hex dump of a few records and players, so the layout can be worked out.
    func layoutProbe(_ objs: [UInt64], players: [Rec]) throws -> String {
        let span = 0x180
        let recs = try mem.gather(objs.prefix(2000).map { ($0, span) }).compactMap { $0 }
        var ptrs = Set<UInt64>(), idx = Set<UInt32>(), uids = Set<UInt32>()
        for r in players { ptrs.insert(r.objStart); ptrs.insert(r.person); idx.insert(r.dbIndex); uids.insert(r.uid) }
        idx.remove(0)
        var out = "\n  probe over \(recs.count) records (offset: hits)\n"
        var line = "  pointer to a player:"
        for off in stride(from: 0, to: span - 7, by: 8) {
            let n = recs.filter { ptrs.contains(u64($0, off)) }.count
            if n > recs.count / 20 { line += " +0x\(String(off, radix: 16)):\(n)" }
        }
        out += line + "\n"
        line = "  person db index:"
        var line2 = "  person uid:"
        for off in stride(from: 0, to: span - 3, by: 2) {
            let n = recs.filter { idx.contains(u32($0, off)) }.count
            if n > recs.count / 20 { line += " +0x\(String(off, radix: 16)):\(n)" }
            let k = recs.filter { uids.contains(u32($0, off)) }.count
            if k > recs.count / 20 { line2 += " +0x\(String(off, radix: 16)):\(k)" }
        }
        out += line + "\n" + line2 + "\n"
        line = "  i16 in 100...1000 (rating ×100?):"
        for off in stride(from: 0, to: span - 1, by: 2) {
            let n = recs.filter { (100...1000).contains(i16($0, off)) }.count
            if n > recs.count * 8 / 10 { line += " +0x\(String(off, radix: 16)):\(n)" }
        }
        out += line + "\n"
        line = "  f32 in 1...10 (rating?):"
        var line3 = "  f32 in 3000...16000 (metres?):"
        for off in stride(from: 0, to: span - 3, by: 4) {
            let n = recs.filter { let f = f32($0, off); return f >= 1 && f <= 10 }.count
            if n > recs.count * 8 / 10 { line += " +0x\(String(off, radix: 16)):\(n)" }
            let d = recs.filter { let f = f32($0, off); return f >= 3000 && f <= 16000 }.count
            if d > recs.count / 2 { line3 += " +0x\(String(off, radix: 16)):\(d)" }
        }
        out += line + "\n" + line3 + "\n"
        func hexdump(_ b: [UInt8], _ n: Int) -> String {
            stride(from: 0, to: min(n, b.count), by: 16).map { o in
                "    \(String(format: "%03X", o)): " + b[o..<min(o + 16, b.count)].map { String(format: "%02X", $0) }.joined(separator: " ")
            }.joined(separator: "\n")
        }
        for (i, r) in recs.prefix(3).enumerated() { out += "  record \(i):\n" + hexdump(r, span) + "\n" }
        let sample = players.sorted { $0.ca > $1.ca }.prefix(3)
        let blocks = try mem.gather(sample.map { ($0.person, 0x20) })
        for (r, b) in zip(sample, blocks) {
            out += "  player \(r.name ?? "?") uid \(r.uid) obj 0x\(String(r.objStart, radix: 16)) person 0x\(String(r.person, radix: 16)):\n"
                + (b.map { hexdump($0, 0x20) } ?? "    unreadable") + "\n"
        }
        return out
    }

    /// Raw fitness values of your own players, to check the offsets against the game.
    func fitnessSample(_ mine: [Rec], injured: Int) -> String {
        guard cfg.player.condition > 0 else { return "" }
        var s = "\nFitness (raw; condition and sharpness are hundredths of a percent) — \(injured) players injured in the database:\n"
        for r in mine.sorted(by: { ($0.injBack != nil ? 1 : 0, $0.ca) > ($1.injBack != nil ? 1 : 0, $1.ca) }).prefix(30) {
            s += "  \((r.name ?? "?").padding(toLength: 26, withPad: " ", startingAt: 0)) cond \(r.condRaw.map(String.init) ?? "-")"
            s += "  shp \(r.shpRaw.map(String.init) ?? "-")  jad \(r.jadRaw.map(String.init) ?? "-")"
            s += "  injuries listed \(r.injCount)\(r.injBack.map { ", back by \($0)" } ?? "")\n"
        }
        return s
    }

    func person(_ r: Rec) -> Person {
        var x = Person(id: r.uid, n: r.name ?? "", ca: r.ca, pa: r.pa)
        x.sn = r.surname; x.dob = r.dob; x.nat = r.nation; x.club = r.club; x.div = r.division
        if r.teamAddr != 0 {
            x.tm = UInt32(truncatingIfNeeded: (r.teamAddr >> 3) ^ (r.teamAddr >> 35))
            x.trep = r.teamRep
            if r.teamAge > 0 { x.tage = r.teamAge }
        }
        x.own = r.ownerClub
        x.rep = r.curRep; x.wrep = r.worldRep
        if r.female { x.f = 1 }
        if r.wage >= 0 { x.wage = Int(r.wage) }
        x.exp = r.expires
        x.p = r.personality
        if r.isPlayer {
            x.a = r.attrs; x.h = r.hidden; x.pos = r.positions
            if r.height > 0 { x.ht = r.height }
            x.ft = r.foot
            if r.value >= 0 { x.val = Int(r.value) }
            if r.asking >= 0 { x.ask = Int(r.asking) }
            let f = r.statusFlags
            if f & 0b1001 != 0 { x.lst = true }
            if f & 0b10000 != 0 { x.nfs = true }
            if f & 0b100000 != 0 { x.rel = true }
            if let c = r.condRaw, (0...10000).contains(c) { x.cond = Int((Double(c) / 100).rounded()) }
            if let c = r.shpRaw, (0...10000).contains(c) { x.shp = Int((Double(c) / 100).rounded()) }
            if let j = r.jadRaw, (0...10000).contains(j) { x.jad = j }
            x.injr = r.injBack; x.inje = r.injEarliest
            if r.apps > 0 {
                x.apps = r.apps; x.gls = r.gls; x.ast = r.ast; x.sht = r.sht; x.sot = r.sot; x.pas = r.pas; x.pcm = r.pcm
                x.xg = (r.xg * 100).rounded() / 100; x.xa = (r.xa * 100).rounded() / 100
                x.dst = (r.dst * 10).rounded() / 10
                x.rat = (r.ratSum / Double(r.apps) * 100).rounded() / 100
            }
        } else {
            x.s = r.staffAttrs
            x.job = Self.jobs[r.job] ?? "Staff"
        }
        return x
    }

    // MARK: strings

    /// Reads FM strings for many fields at once. With `fieldsAreAddresses` the inputs are addresses of the
    /// pointer fields; otherwise they are the pointer values already read from the object.
    /// Nested: value -> outer, [outer] -> inner, text at inner + TextOffset. Indirect: value -> p, text at p + TextOffset.
    func strings(at fields: [UInt64], nested: Bool, max: Int, fieldsAreAddresses: Bool = false) throws -> [String?] {
        var level = fields
        if fieldsAreAddresses {
            let v = try mem.gather(level.map { $0 == 0 ? (0, 8) : ($0, 8) })
            level = v.map { $0.map { ptr(u64($0, 0)) } ?? 0 }
        }
        if nested {
            let v = try mem.gather(level.map { $0 == 0 ? (0, 8) : ($0, 8) })
            level = zip(level, v).map { $0 == 0 ? 0 : ($1.map { ptr(u64($0, 0)) } ?? 0) }
        }
        let to = UInt64(cfg.stringsTextOffset)
        let raw = try mem.gather(level.map { $0 == 0 ? (0, 1) : ($0 + to, max) })
        return zip(level, raw).map { addr, b in addr == 0 ? nil : b.flatMap(cString) }
    }

    func cString(_ b: [UInt8]) -> String? {
        let n = b.firstIndex(of: 0) ?? b.count
        guard n > 0, let s = String(bytes: b[0..<n], encoding: .utf8) else { return nil }
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }

    func plausible(_ s: String?) -> Bool {
        guard let s, !s.trimmingCharacters(in: .whitespaces).isEmpty, s.count <= 60 else { return false }
        let letters = s.filter(\.isLetter).count
        return letters >= 1 && letters >= s.count / 2 && !s.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    // MARK: teams and squads

    struct Teams {
        var info: [UInt64: TeamInfo] = [:]
        var nextMatch: [UInt64: UInt32] = [:]
        var squadBegin: [UInt64: UInt64] = [:], squadEnd: [UInt64: UInt64] = [:], clubOf: [UInt64: UInt64] = [:]
    }

    func resolveTeams(_ addrs: [UInt64], votes: inout [UInt32: Int]) throws -> Teams {
        let k = cfg.club
        let span = [k.teamClub + 8, k.teamReputation + 2, k.teamCompetition + 8, k.teamSchedule + 8, k.teamDate + 4,
                    k.teamAgeLimit + 1, k.teamSquad + 16].max()!
        let blocks = try mem.gather(addrs.map { ($0, span) })
        var out = Teams()
        var clubs: [UInt64] = [], comps: [UInt64] = [], scheds: [UInt64] = []
        for (i, t) in addrs.enumerated() {
            guard let b = blocks[i] else { continue }
            let club = ptr(u64(b, k.teamClub)), comp = ptr(u64(b, k.teamCompetition))
            let sched = k.teamSchedule > 0 ? ptr(u64(b, k.teamSchedule)) : 0
            clubs.append(club); comps.append(comp); scheds.append(sched)
            out.clubOf[t] = club
            if k.teamDate > 0 {
                let d = u32(b, k.teamDate)
                if (2025...2080).contains(FMDate.year(d)) { votes[d, default: 0] += 1 }
            }
            if k.teamSquad > 0 { out.squadBegin[t] = ptr(u64(b, k.teamSquad)); out.squadEnd[t] = ptr(u64(b, k.teamSquad + 8)) }
            let rep = u16(b, k.teamReputation), age = Int(b[safe: k.teamAgeLimit])
            out.info[t] = TeamInfo(club: nil, div: nil, rep: (0...12000).contains(rep) ? rep : 0,
                                   age: k.teamAgeLimit > 0 && (14...100).contains(age) ? age : 0)
        }
        // Club and competition names (indirect strings), cached per object.
        let uClubs = Array(Set(clubs.filter { $0 != 0 })), uComps = Array(Set(comps.filter { $0 != 0 }))
        let cn = try strings(at: uClubs.map { $0 + UInt64(k.clubName) }, nested: false, max: 160, fieldsAreAddresses: true)
        let cs = try strings(at: uClubs.map { $0 + UInt64(k.clubShortName) }, nested: false, max: 160, fieldsAreAddresses: true)
        let pn = try strings(at: uComps.map { $0 + UInt64(k.compName) }, nested: false, max: 160, fieldsAreAddresses: true)
        let ps = try strings(at: uComps.map { $0 + UInt64(k.compShortName) }, nested: false, max: 160, fieldsAreAddresses: true)
        var clubName: [UInt64: String] = [:], compName: [UInt64: String] = [:]
        for (i, c) in uClubs.enumerated() { if let n = cn[i] ?? cs[i], plausible(n) { clubName[c] = n } }
        for (i, c) in uComps.enumerated() { if let n = pn[i] ?? ps[i], plausible(n) { compName[c] = n } }
        let schedDates = try mem.gather(scheds.map { $0 == 0 ? (0, 4) : ($0 + UInt64(k.scheduleNextMatch), 4) })
        var j = 0
        for (i, t) in addrs.enumerated() where blocks[i] != nil {
            out.info[t]?.club = clubName[clubs[j]]
            out.info[t]?.div = compName[comps[j]]
            if scheds[j] != 0, let d = schedDates[j] {
                let v = u32(d, 0)
                if (2025...2080).contains(FMDate.year(v)) { votes[v, default: 0] += 1; out.nextMatch[t] = v }
            }
            j += 1
        }
        return out
    }

    /// Moves every player listed in a club team's squad to that team: youth players to the U21/U18,
    /// loanees to the club they play for (remembering the owner). National teams are skipped.
    func assignSquads(teamObjs: [UInt64], players: [Rec], teams: Teams, census: [UInt64: VTableInfo]) throws -> String {
        let k = cfg.club
        guard k.teamSquad > 0 else { return "squad lists off" }
        var byObj: [UInt64: Rec] = [:]
        for r in players { byObj[r.objStart] = r; if byObj[r.person] == nil { byObj[r.person] = r } }
        // Club class check: read each club object's vtable.
        let clubObjs = Array(Set(teamObjs.compactMap { teams.clubOf[$0] }.filter { $0 != 0 }))
        let vts = try mem.gather(clubObjs.map { ($0, 8) })
        var isClub: [UInt64: Bool] = [:]
        for (i, c) in clubObjs.enumerated() {
            let name = vts[i].flatMap { census[u64($0, 0)]?.name }
            isClub[c] = k.clubType == nil || name == k.clubType
        }
        var lists: [(team: UInt64, begin: UInt64, len: Int)] = []
        var national = 0
        for t in teamObjs {
            guard let b = teams.squadBegin[t], let e = teams.squadEnd[t], b != 0, e > b, (e - b) % 8 == 0, e - b <= 8 * 400 else { continue }
            if !(isClub[teams.clubOf[t] ?? 0] ?? false) { national += 1; continue }
            lists.append((t, b, Int(e - b)))
        }
        let raw = try mem.gather(lists.map { ($0.begin, $0.len) })
        var placed: [ObjectIdentifier: (Rec, [UInt64])] = [:]
        var entries = 0, matched = 0
        for (i, l) in lists.enumerated() {
            guard let b = raw[i] else { continue }
            for off in stride(from: 0, to: b.count - 7, by: 8) {
                entries += 1
                guard let r = byObj[u64(b, off)] else { continue }
                matched += 1
                placed[ObjectIdentifier(r), default: (r, [])].1.append(l.team)
            }
        }
        var loans = 0
        for (_, entry) in placed {
            let (r, ts) = entry
            let options = Array(Set(ts)).compactMap { t -> (UInt64, TeamInfo)? in
                guard let info = teams.info[t], info.club != nil else { return nil }
                return (t, info)
            }
            guard !options.isEmpty else { continue }
            // Playing for another club beats the owner's lists; otherwise his club's top team.
            let pick = options.max { a, b in
                let ao = r.club != nil && a.1.club != r.club ? 1 : 0, bo = r.club != nil && b.1.club != r.club ? 1 : 0
                return ao != bo ? ao < bo : a.1.rep < b.1.rep
            }!
            if r.club != nil, pick.1.club != r.club { r.ownerClub = r.club; loans += 1 }
            r.club = pick.1.club
            r.division = pick.1.div ?? r.division
            r.teamRep = pick.1.rep
            r.teamAge = pick.1.age
            r.teamAddr = pick.0
        }
        return "\(lists.count) club squad lists (\(national) other lists skipped), \(matched) of \(entries) entries matched, "
            + "\(placed.count) players placed, \(loans) on loan"
    }

    // MARK: diagnostics

    func diagnostics(census: Census, players: Int, staff: Int, skippedGender: Int, rejected: Int, ms: Int,
                     squads: String, rejects: [String]) -> String {
        var s = "Pitchside scan diagnostics — native reader \(version) — \(Date())\n"
        s += "offsets: \(cfg.version) (verified: \(cfg.verified)), engine image filter '\(cfg.engineImage)'\n"
        s += "players \(players) · staff \(staff) · other-gender skipped \(skippedGender) · rejected \(rejected)\n"
        s += "heap \(census.heapBytes >> 20) MB in \(census.regions) regions, unreadable \(census.unreadBytes >> 20) MB, census \(census.ms) ms, total \(ms) ms\n"
        s += "squads: \(squads)\n\nTop C++ classes by instance count (count · sub-object offset · type):\n"
        for c in census.classes.sorted(by: { $0.count > $1.count }).prefix(80) {
            s += "  \(String(c.count).padding(toLength: 9, withPad: " ", startingAt: 0))  0x\(String(c.subObject, radix: 16, uppercase: true).padding(toLength: 5, withPad: " ", startingAt: 0))  \(c.name ?? "?")\n"
        }
        s += "\nRejected records (\(rejects.count) listed):\n"
        for r in rejects.sorted() { s += "  \(r)\n" }
        return s
    }

    // MARK: helpers

    func u16(_ b: [UInt8], _ o: Int) -> Int { o >= 0 && o + 2 <= b.count ? Int(b[o]) | Int(b[o + 1]) << 8 : 0 }
    func f32(_ b: [UInt8], _ o: Int) -> Double { Double(Float(bitPattern: u32(b, o))) }
    func i16(_ b: [UInt8], _ o: Int) -> Int { Int(Int16(truncatingIfNeeded: u16(b, o))) }
    func u32(_ b: [UInt8], _ o: Int) -> UInt32 {
        guard o >= 0, o + 4 <= b.count else { return 0 }
        return UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24
    }
    func u64(_ b: [UInt8], _ o: Int) -> UInt64 {
        guard o >= 0, o + 8 <= b.count else { return 0 }
        var v: UInt64 = 0
        for i in 0..<8 { v |= UInt64(b[o + i]) << (8 * i) }
        return v
    }
    func ptr(_ v: UInt64) -> UInt64 { v >= 0x1000 && v < 0x0000_8000_0000_0000 ? v : 0 }
    func money(_ v: UInt32) -> Int64 { v == .max || v == 300_000_000 ? -1 : Int64(v) }
    func scaled(_ raw: UInt8, _ scale: Int) -> UInt8 {
        let v = scale <= 1 ? Int(raw) : Int((Double(raw) / Double(scale) + 0.5).rounded(.down))
        return UInt8(min(max(v, 0), 20))
    }
    func hex(_ v: UInt64) -> String { String(v, radix: 16, uppercase: true) }
}

/// FM dates: year in the high 16 bits, day of the year in the low 9.
public enum FMDate {
    public static func year(_ raw: UInt32) -> Int {
        let y = Int(raw >> 16), d = Int(raw & 0x1FF)
        return (1900...2100).contains(y) && (1...366).contains(d) ? y : 0
    }

    /// The date `days` after an FM date, as yyyy-MM-dd.
    public static func adding(_ raw: UInt32, days: Int) -> String? {
        guard let start = iso(raw) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = cal.timeZone; f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: start), let e = cal.date(byAdding: .day, value: days, to: d) else { return nil }
        return f.string(from: e)
    }

    public static func iso(_ raw: UInt32) -> String? {
        let y = Int(raw >> 16), d = Int(raw & 0x1FF)
        guard (1900...2100).contains(y), (1...366).contains(d) else { return nil }
        let leap = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
        guard d <= (leap ? 366 : 365) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        guard let start = cal.date(from: DateComponents(year: y, month: 1, day: 1)),
              let date = cal.date(byAdding: .day, value: d - 1, to: start) else { return nil }
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
}

extension Array where Element == UInt8 {
    subscript(safe i: Int) -> UInt8 { i >= 0 && i < count ? self[i] : 0 }
}
