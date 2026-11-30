import Foundation

/// Names for the save's nationality and league ids, learned by matching a scan's players to the save's.
/// The save stores only ids; the scan has the names. Kept between runs, so a save can stand in for a scan.
public struct SaveNames: Codable, Sendable, Equatable {
    public var nations: [Int: String] = [:]
    public var competitions: [Int: String] = [:]

    public init() {}

    public static var url: URL { ScoutFiles.dir.appendingPathComponent("save-names.json") }

    public static func load() -> SaveNames {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(SaveNames.self, from: $0) } ?? SaveNames()
    }

    public func save() { try? JSONEncoder().encode(self).write(to: Self.url, options: .atomic) }

    /// Learns names from a scan: each player's nationality against his nation id, and each club's division
    /// against its league id. The most common name wins.
    public mutating func learn(players: [Person], stats: SaveStats) {
        var nationVotes: [Int: [String: Int]] = [:]
        var compVotes: [Int: [String: Int]] = [:]
        var clubByName: [String: SaveStats.ClubInfo] = [:]
        for c in stats.clubs.values where !c.name.isEmpty { clubByName[c.name] = c }
        for p in players {
            if let ids = stats.people[p.id], let n = ids.nation, let nat = p.nat, !nat.isEmpty {
                nationVotes[n, default: [:]][nat, default: 0] += 1
            }
            if let club = p.club, let div = p.div, !div.isEmpty, let c = clubByName[club], let comp = c.competition {
                compVotes[comp, default: [:]][div, default: 0] += 1
            }
        }
        for (id, v) in nationVotes { if let best = v.max(by: { $0.value < $1.value }), best.value >= 2 { nations[id] = best.key } }
        for (id, v) in compVotes { if let best = v.max(by: { $0.value < $1.value }), best.value >= 3 { competitions[id] = best.key } }
    }

    public func secondNationalities(_ uid: UInt32, in stats: SaveStats) -> [String]? {
        guard let ids = stats.people[uid]?.second, !ids.isEmpty else { return nil }
        let names = ids.compactMap { nations[$0] }
        return names.isEmpty ? nil : names
    }

    /// Division name → the country of the clubs playing in it, from the save's club records.
    public func divisionCountries(in stats: SaveStats) -> [String: String] {
        var votes: [String: [String: Int]] = [:]
        for c in stats.clubs.values {
            guard let comp = c.competition, let d = competitions[comp], let n = c.nation, let country = nations[n] else { continue }
            votes[d, default: [:]][country, default: 0] += 1
        }
        return votes.compactMapValues { $0.max { $0.value < $1.value }?.key }
    }

    public func country(ofClub uid: Int?, in stats: SaveStats) -> String? {
        uid.flatMap { stats.clubs[$0]?.nation }.flatMap { nations[$0] }
    }
}

/// Builds Pitchside's export from a save's roster (players and staff), for working without the game.
public enum SaveRoster {
    /// fmsave attribute names in the order the exporter writes them.
    static let playerAttrs = ["crossing", "dribbling", "finishing", "heading", "long_shots", "marking", "off_the_ball", "passing",
                              "penalty_taking", "tackling", "vision", "handling", "aerial_reach", "command_of_area", "communication",
                              "kicking", "throwing", "anticipation", "decisions", "one_on_ones", "positioning", "reflexes",
                              "first_touch", "technique", "flair", "corners", "teamwork", "work_rate", "long_throws", "eccentricity",
                              "rushing_out", "punching", "acceleration", "free_kick_taking", "strength", "stamina", "pace",
                              "jumping_reach", "leadership", "dirtiness", "balance", "bravery", "consistency", "aggression", "agility",
                              "important_matches", "injury_proneness", "versatility", "natural_fitness", "determination", "composure",
                              "concentration"]
    static let personality = ["adaptability", "ambition", "loyalty", "pressure", "professionalism", "sportsmanship", "temperament",
                              "controversy"]
    static let staffAttrs = ["attacking", "defending", "fitness", "goalkeeping", "possession", "set_pieces", "tactical", "technical",
                             "working_with_youngsters", "determination", "motivating", "people_management", "judging_player_ability",
                             "judging_player_potential", "judging_staff_ability", "negotiating", "tactical_knowledge", "physiotherapy",
                             "sports_science", "analysing_data", "authority", "adaptability"]

    /// Pitchside's attribute key → fmsave's name ("LongShots" → "long_shots").
    static func snake(_ key: String) -> String {
        switch key {
        case "FreeKicks": return "free_kick_taking"
        case "JudgingAbility": return "judging_player_ability"
        case "JudgingPotential": return "judging_player_potential"
        case "JudgingStaff": return "judging_staff_ability"
        case "DataAnalysis": return "analysing_data"
        default:
            var out = ""
            for (i, ch) in key.enumerated() {
                if ch.isUppercase && i > 0 { out += "_" }
                out += ch.lowercased()
            }
            return out
        }
    }

    public static func export(_ data: Data, stats: SaveStats, names: SaveNames, offsets: ScanOffsets) throws -> ExportFile {
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
        func num(_ a: Any?) -> Int? { (a as? NSNumber)?.intValue }
        let p = offsets.player, pe = offsets.person, st = offsets.staff
        let attrIndex = Dictionary(uniqueKeysWithValues: playerAttrs.enumerated().map { ($1, $0) })
        let staffIndex = Dictionary(uniqueKeysWithValues: staffAttrs.enumerated().map { ($1, $0) })
        let rawStaff = Set(st.rawKeys)
        func clubDivision(_ uid: Int?) -> String? { uid.flatMap { stats.clubs[$0]?.competition }.flatMap { names.competitions[$0] } }
        func clamp(_ v: Int) -> UInt8 { UInt8(max(0, min(20, v))) }

        var players: [Person] = []
        for case let r as [Any] in j["players"] as? [Any] ?? [] {
            guard r.count >= 25, let uid = num(r[0]).map({ UInt32(truncatingIfNeeded: $0) }) else { continue }
            let ca = num(r[9]) ?? 0, pa = num(r[10]) ?? 0
            guard (1...200).contains(ca) else { continue }
            var x = Person(id: uid, n: r[1] as? String ?? "", ca: ca, pa: (1...200).contains(pa) ? pa : 0)
            x.sn = r[2] as? String
            x.dob = r[3] as? String
            x.nat = num(r[4]).flatMap { names.nations[$0] }
            let second = (r[5] as? [NSNumber] ?? []).compactMap { names.nations[$0.intValue] }
            if !second.isEmpty { x.nat2 = second }
            let clubUid = num(r[6])
            x.club = (r[7] as? String).flatMap { $0.isEmpty ? nil : $0 }
            x.div = clubDivision(clubUid)
            let slot = num(r[8]) ?? 0
            if let cu = clubUid {
                x.tm = UInt32(truncatingIfNeeded: cu &* 8 &+ slot)
                let rep = stats.clubs[cu]?.reputation ?? 0
                x.trep = slot == 0 ? rep : rep / (slot + 1)
            }
            x.rep = num(r[11]); x.wrep = num(r[12])
            x.wage = num(r[13]); x.exp = r[14] as? String
            let attrs = (r[15] as? [NSNumber])?.map(\.intValue)
            let left = num(r[19]) ?? 0, right = num(r[20]) ?? 0
            if let attrs {
                x.a = p.attributeMap.map { key, _ in
                    if key == "LeftFoot" { return clamp(left) }
                    if key == "RightFoot" { return clamp(right) }
                    return attrIndex[snake(key)].map { clamp(attrs[$0]) } ?? 0
                }
                x.h = p.hiddenMap.map { key, _ in attrIndex[snake(key)].map { clamp(attrs[$0]) } ?? 0 }
            }
            if let per = (r[16] as? [NSNumber])?.map(\.intValue) {
                let idx = Dictionary(uniqueKeysWithValues: personality.enumerated().map { ($1, $0) })
                x.p = pe.personality.map { key, _ in idx[snake(key)].map { clamp(per[$0]) } ?? 0 }
            }
            if let pos = (r[17] as? [NSNumber])?.map(\.intValue) { x.pos = pos.prefix(p.positionKeys.count).map(clamp) }
            if let h = num(r[18]), (140...220).contains(h) { x.ht = h }
            x.ft = left >= 14 && right >= 14 ? "B" : right >= left ? "R" : "L"
            if let v = num(r[21]), v > 0 { x.val = v }
            if (r[22] as? NSNumber)?.boolValue == true, let owner = r[23] as? String { x.own = owner }
            if let c = num(r[24]), (0...10000).contains(c) { x.cond = Int((Double(c) / 100).rounded()) }
            players.append(x)
        }

        var staff: [Person] = []
        for case let r as [Any] in j["staff"] as? [Any] ?? [] {
            guard r.count >= 13, let uid = num(r[0]).map({ UInt32(truncatingIfNeeded: $0) }) else { continue }
            let ca = num(r[8]) ?? 0, pa = num(r[9]) ?? 0
            var x = Person(id: uid, n: r[1] as? String ?? "", ca: (1...200).contains(ca) ? ca : 0, pa: (1...200).contains(pa) ? pa : 0)
            x.sn = r[2] as? String
            x.dob = r[3] as? String
            x.nat = num(r[4]).flatMap { names.nations[$0] }
            x.club = (r[6] as? String).flatMap { $0.isEmpty ? nil : $0 }
            x.div = clubDivision(num(r[5]))
            x.job = NativeScanner.jobs[num(r[7]) ?? 0] ?? "Staff"
            x.wage = num(r[10]); x.exp = r[11] as? String
            if let attrs = (r[12] as? [NSNumber])?.map(\.intValue) {
                // fmsave gives staff attributes ×5 (1–100), like the game; a few are stored 1–20.
                x.s = st.attributeMap.map { key, _ in
                    guard let i = staffIndex[snake(key)] else { return 0 }
                    let v = attrs[i]
                    return clamp(rawStaff.contains(key) ? v : Int((Double(v) / 5).rounded()))
                }
            }
            staff.append(x)
        }

        var warnings = ["Loaded from the save \(stats.file), not from the running game: no hidden fitness, injuries or live match stats."]
        if names.nations.isEmpty {
            warnings.append("Nationality and league names are learned from a normal scan; scan the game once to fill them in.")
        }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let meta = ExportMeta(scannedAt: fmt.string(from: Date()), gameDate: stats.gameDate, offsetsVersion: offsets.version,
                              offsetsVerified: offsets.verified, plugin: "save", scanMs: 0,
                              playerAttrKeys: p.attributeMap.map(\.0), hiddenKeys: p.hiddenMap.map(\.0),
                              personalityKeys: pe.personality.map(\.0), positionKeys: p.positionKeys,
                              staffAttrKeys: st.attributeMap.map(\.0), warnings: warnings)
        return ExportFile(meta: meta, players: players, staff: staff)
    }
}
