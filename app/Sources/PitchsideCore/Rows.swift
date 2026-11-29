import Foundation

/// A player with everything the table sorts on precomputed (sorting 100k+ rows must not
/// recompute role scores or ages on every comparison).
public struct PlayerRow: Identifiable, Sendable, Hashable {
    public var id: UInt32 { person.id }
    public var person: Person
    public var name: String { person.n }
    public var club: String { person.club ?? "" }
    public var division: String { person.div ?? "" }
    public var nation: String { person.nat ?? "" }
    public var ca: Int { person.ca }
    public var pa: Int { person.pa }
    public var value: Int { person.val ?? -1 }
    public var wage: Int { person.wage ?? -1 }
    public var expires: String { person.exp ?? "" }
    public var age: Int
    public let positions: String
    public let positionSet: Set<Int>       // indices with familiarity ≥ 15
    public let bestRole: String
    public let bestRoleScore: Double
    public let roleScores: RoleScores      // aligned with Roles.all
    public var shortlisted: Bool = false
    public var shortlistKey: Int { shortlisted ? 1 : 0 }
    /// Score for the role chosen in the filter (or the best role when none is chosen).
    public var selectedRoleScore: Double = 0
    /// Match-engine "meta" score (see Meta), 1–20.
    public var meta: Double = 0
    /// Meta as a percentile within the player's division (0–100); the whole scan when the division is
    /// small or unknown (free agents).
    public var metaRating: Int = 0
    /// Meta percentile among every player in the scan.
    public var metaRatingAll: Int = 0
    /// CA gained since the reference scan; `PlayerRow.noGrowth` when unknown.
    public var growth: Int = PlayerRow.noGrowth
    public static let noGrowth = -999
    /// Not present in the previous scan (new regen / newly loaded player).
    public var isNew = false
    public var isGoalkeeper: Bool { positionSet.contains(0) }
    /// Transfer value per CA point (lower = better value); huge when value unknown.
    public var pricePerCA: Double { value >= 0 && ca > 0 ? Double(value) / Double(ca) : 1e12 }
    /// Sort key/text for the configurable extra column.
    /// Sort keys for user-added columns, keyed by StatColumn.id (see `PlayerRow[extra:]`).
    public var extras: [String: Double] = [:]

    public static func == (a: PlayerRow, b: PlayerRow) -> Bool {
        a.id == b.id && a.age == b.age && a.shortlisted == b.shortlisted && a.selectedRoleScore == b.selectedRoleScore
    }
    public func hash(into h: inout Hasher) { h.combine(id) }
}

public struct StaffRow: Identifiable, Sendable, Hashable {
    public var id: UInt32 { person.id }
    public let person: Person
    public var name: String { person.n }
    public var club: String { person.club ?? "" }
    public var job: String { StaffAdvisor.jobTitle(person.job ?? "") }
    public var nation: String { person.nat ?? "" }
    public var ca: Int { person.ca }
    public var pa: Int { person.pa }
    public var wage: Int { person.wage ?? -1 }
    public var expires: String { person.exp ?? "" }
    public var age: Int
    /// Value of the attribute chosen for the extra column.
    public var selectedAttr: Int = 0
    /// Score in the "For my club" area being searched (0 when none).
    public var areaScore: Double = 0
    /// Why he probably wouldn't join your club; nil when he might (or no club is set).
    public var doubt: String? = nil
    /// Whether `doubt` was worked out (a club is set).
    public var interestKnown = false
    /// Sort key for the Interest column: likely first.
    public var interestRank: Int { interestKnown ? (doubt == nil ? 1 : 0) : -1 }
    public var wageSort: Int { person.wage ?? -1 }
    /// Sort key for the extra column: the area score when searching an area, else the chosen attribute.
    public var areaSortValue: Double { areaScore > 0 ? areaScore : Double(selectedAttr) }

    public static func == (a: StaffRow, b: StaffRow) -> Bool {
        a.id == b.id && a.age == b.age && a.selectedAttr == b.selectedAttr && a.areaScore == b.areaScore && a.doubt == b.doubt
    }
    public func hash(into h: inout Hasher) { h.combine(id) }
}

public enum Ages {
    private static let iso: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    public static func date(_ s: String?) -> Date? { s.flatMap { iso.date(from: $0) } }
    public static func string(_ d: Date) -> String { iso.string(from: d) }

    public static func age(dob: String?, at ref: Date) -> Int {
        guard let d = date(dob) else { return 0 }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.dateComponents([.year], from: d, to: ref).year ?? 0
    }
}

public enum RowBuilder {
    public static func players(_ people: [Person], meta: ExportMeta, reference: Date, shortlist: Set<UInt32>,
                               growth: [UInt32: Int] = [:], previousIds: Set<UInt32>? = nil) -> [PlayerRow] {
        let resolved = Roles.resolve(attrKeys: meta.playerAttrKeys, positionKeys: meta.positionKeys)
        let metaWeights = Meta.resolve(meta)
        let posKeys = meta.positionKeys
        var keeper = [Bool]()
        keeper.reserveCapacity(people.count)
        var rows = people.map { p in
            let fam = p.pos ?? []
            let natural = Set(fam.indices.filter { fam[$0] >= 15 })
            let posText = fam.indices.filter { fam[$0] >= 15 }
                .sorted { fam[$0] > fam[$1] }
                .map { $0 < posKeys.count ? posKeys[$0] : "?" }
                .joined(separator: ", ")
            let attrs = p.a ?? []
            let scores = resolved.map { Roles.score($0, attrs: attrs) }
            // Best role among roles the player can actually play (natural/accomplished).
            var best = -1
            // IP roles only: the OOP part is chosen separately and shown next to it.
            for (i, r) in resolved.enumerated() where r.role.isIP && !natural.isDisjoint(with: r.positionIdx) {
                if best < 0 || scores[i] > scores[best] { best = i }
            }
            if best < 0 {
                for (i, r) in resolved.enumerated() where r.role.isIP && (best < 0 || scores[i] > scores[best]) { best = i }
            }
            var row = PlayerRow(person: p,
                             age: Ages.age(dob: p.dob, at: reference),
                             positions: posText,
                             positionSet: natural,
                             bestRole: best >= 0 ? resolved[best].role.code : "",
                             bestRoleScore: best >= 0 ? scores[best] : 0,
                             roleScores: RoleScores(scores),
                             shortlisted: shortlist.contains(p.id),
                             selectedRoleScore: best >= 0 ? scores[best] : 0)
            let gk = !fam.isEmpty && fam[0] >= 15 && (fam.max() ?? 0) == fam[0]
            row.meta = Meta.score(metaWeights, attrs: attrs, personality: p.p, isGoalkeeper: gk)
            keeper.append(gk)
            if let g = growth[p.id] { row.growth = g }
            if let prev = previousIds { row.isNew = !prev.contains(p.id) }
            return row
        }
        Meta.calibrate(&rows, keeper: keeper)
        return rows
    }

    public static func staff(_ people: [Person], reference: Date) -> [StaffRow] {
        people.map { StaffRow(person: $0, age: Ages.age(dob: $0.dob, at: reference)) }
    }
}

// MARK: - Filters

public struct AttributeRule: Codable, Sendable, Hashable, Identifiable {
    public var id = UUID()
    public var key: String
    public var min: Int
    public init(key: String, min: Int) { self.key = key; self.min = min }
}

public struct PlayerFilter: Codable, Sendable, Equatable {
    public var text = ""                 // name, club or nationality
    public var nation = ""
    public var division = ""
    public var minAge = 15, maxAge = 45
    public var minCA = 0, minPA = 0
    public var maxValue = 0              // 0 = no limit (in display currency units, converted by caller)
    public var maxWage = 0
    public var positions: Set<String> = []
    public var expiringBy = 0            // year; 0 = any
    public var listedOnly = false
    public var hideNotForSale = false
    public var shortlistOnly = false
    public var roleCode = ""             // when set, sort/filter by this role
    public var minRoleScore = 0.0
    public var minMeta = 0.0
    public var minGrowth = 0             // 0 = any; needs a reference scan
    public var onlyNew = false           // only players not in the previous scan
    public var freeAgentsOnly = false
    public var gender = 0                // 0 = all, 1 = men, 2 = women
    public var rules: [AttributeRule] = []
    /// With a role chosen, also list players who aren't natural in any of its positions.
    public var roleAnyPosition = false
    /// Last season, from the imported save (0 = any).
    public var minLastMinutes = 0
    public var minOutput = 0              // output percentile in his league and position
    public var minLastRating = 0.0
    /// Only players with a reason to bid now (contract ending, listed, clause…); hide those you can't sign.
    public var bidOnly = false
    public var hideBlocked = false
    public init() {}

    /// Tolerates searches saved by older versions that lack newer fields.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ d: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? d }
        let base = PlayerFilter()
        text = v(.text, base.text); nation = v(.nation, base.nation); division = v(.division, base.division)
        minAge = v(.minAge, base.minAge); maxAge = v(.maxAge, base.maxAge)
        minCA = v(.minCA, base.minCA); minPA = v(.minPA, base.minPA)
        maxValue = v(.maxValue, base.maxValue); maxWage = v(.maxWage, base.maxWage)
        positions = v(.positions, base.positions); expiringBy = v(.expiringBy, base.expiringBy)
        listedOnly = v(.listedOnly, base.listedOnly); hideNotForSale = v(.hideNotForSale, base.hideNotForSale)
        shortlistOnly = v(.shortlistOnly, base.shortlistOnly)
        roleCode = Roles.migrate(v(.roleCode, base.roleCode)); minRoleScore = v(.minRoleScore, base.minRoleScore)
        minMeta = v(.minMeta, base.minMeta); minGrowth = v(.minGrowth, base.minGrowth)
        onlyNew = v(.onlyNew, base.onlyNew); freeAgentsOnly = v(.freeAgentsOnly, base.freeAgentsOnly)
        gender = v(.gender, base.gender); rules = v(.rules, base.rules)
        roleAnyPosition = v(.roleAnyPosition, base.roleAnyPosition)
        minLastMinutes = v(.minLastMinutes, base.minLastMinutes); minOutput = v(.minOutput, base.minOutput)
        minLastRating = v(.minLastRating, base.minLastRating)
        bidOnly = v(.bidOnly, base.bidOnly); hideBlocked = v(.hideBlocked, base.hideBlocked)
    }
}

public struct StaffFilter: Codable, Sendable, Equatable {
    public var text = ""
    public var job = ""
    public var minAge = 15, maxAge = 90
    public var minCA = 0
    public var gender = 0                // 0 = all, 1 = men, 2 = women
    public var rules: [AttributeRule] = []
    public var nation = ""
    public var freeAgentsOnly = false
    /// "For my club": a StaffAdvisor area title, "" for none.
    public var area = ""
    /// Only people at least 2 points better than your best in the area.
    public var upgradesOnly = true
    /// Only people who'd plausibly join your club.
    public var likelyOnly = true
    /// Job titles to leave out, exactly as the scan has them (e.g. "Manager", "Assistant Manager").
    public var excludedJobs: [String] = []
    public init() {}

    enum CodingKeys: String, CodingKey { case text, job, minAge, maxAge, minCA, gender, rules, nation, freeAgentsOnly, area, upgradesOnly, likelyOnly, excludedJobs }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        job = try c.decodeIfPresent(String.self, forKey: .job) ?? ""
        minAge = try c.decodeIfPresent(Int.self, forKey: .minAge) ?? 15
        maxAge = try c.decodeIfPresent(Int.self, forKey: .maxAge) ?? 90
        minCA = try c.decodeIfPresent(Int.self, forKey: .minCA) ?? 0
        gender = try c.decodeIfPresent(Int.self, forKey: .gender) ?? 0
        rules = try c.decodeIfPresent([AttributeRule].self, forKey: .rules) ?? []
        nation = try c.decodeIfPresent(String.self, forKey: .nation) ?? ""
        freeAgentsOnly = try c.decodeIfPresent(Bool.self, forKey: .freeAgentsOnly) ?? false
        area = try c.decodeIfPresent(String.self, forKey: .area) ?? ""
        upgradesOnly = try c.decodeIfPresent(Bool.self, forKey: .upgradesOnly) ?? true
        likelyOnly = try c.decodeIfPresent(Bool.self, forKey: .likelyOnly) ?? true
        excludedJobs = try c.decodeIfPresent([String].self, forKey: .excludedJobs) ?? []
    }
}

/// What staff search needs to know about your club for "For my club" and the Interest column.
public struct StaffClubContext: Sendable {
    public let club: String
    public let reputation: Int?
    public let bests: [String: Double]       // area title → your best score
    public let maxWageGbp: Int               // 0 = no limit
    public init(club: String, reputation: Int?, bests: [String: Double], maxWageGbp: Int) {
        self.club = club; self.reputation = reputation; self.bests = bests; self.maxWageGbp = maxWageGbp
    }
}

public enum Filtering {
    /// `valueScale` converts the filter's money limits back to GBP (what the game stores).
    public static func apply(_ f: PlayerFilter, to rows: [PlayerRow], meta: ExportMeta, gbpPerUnit: Double) -> [PlayerRow] {
        let text = f.text.trimmingCharacters(in: .whitespaces).lowercased()
        let nation = f.nation.trimmingCharacters(in: .whitespaces).lowercased()
        let division = f.division.trimmingCharacters(in: .whitespaces).lowercased()
        let posIdx = Set(f.positions.compactMap { meta.positionKeys.firstIndex(of: $0) })
        let attrIdx = Dictionary(uniqueKeysWithValues: meta.playerAttrKeys.enumerated().map { ($1, $0) })
        let hidIdx = Dictionary(uniqueKeysWithValues: meta.hiddenKeys.enumerated().map { ($1, $0) })
        let perIdx = Dictionary(uniqueKeysWithValues: meta.personalityKeys.enumerated().map { ($1, $0) })
        let roleIdx = Roles.index(f.roleCode)
        // A role only makes sense for players who play one of its positions (unless positions are picked).
        let rolePositions: Set<Int>? = roleIdx.flatMap { ri in
            guard posIdx.isEmpty && !f.roleAnyPosition else { return nil }
            return Set(Roles.all[ri].positions.compactMap { meta.positionKeys.firstIndex(of: $0) })
        }
        let maxValueGbp = f.maxValue > 0 ? Double(f.maxValue) * gbpPerUnit : 0
        let maxWageGbp = f.maxWage > 0 ? Double(f.maxWage) * gbpPerUnit : 0
        let expiry = f.expiringBy > 0 ? "\(f.expiringBy)-12-31" : ""
        let lastSeason = f.minLastMinutes > 0 || f.minOutput > 0 || f.minLastRating > 0 ? ScoutContext.lastSeason : nil
        let bid = f.bidOnly || f.hideBlocked ? ScoutContext.bid : nil

        return rows.filter { r in
            let p = r.person
            if f.shortlistOnly && !r.shortlisted { return false }
            if f.gender == 1 && p.f == 1 { return false }
            if f.gender == 2 && p.f != 1 { return false }
            if r.age < f.minAge || r.age > f.maxAge { return false }
            if p.ca < f.minCA || p.pa < f.minPA { return false }
            if !text.isEmpty {
                let hay = (p.n + " " + (p.club ?? "")).lowercased()
                if !hay.contains(text) { return false }
            }
            if !nation.isEmpty && !(p.nat ?? "").lowercased().contains(nation)
                && !(p.nat2 ?? []).contains(where: { $0.lowercased().contains(nation) }) { return false }
            if !division.isEmpty && !(p.div ?? "").lowercased().contains(division) { return false }
            if !posIdx.isEmpty && r.positionSet.isDisjoint(with: posIdx) { return false }
            if let rp = rolePositions, !rp.isEmpty, r.positionSet.isDisjoint(with: rp) { return false }
            if maxValueGbp > 0 { guard let v = p.val, Double(v) <= maxValueGbp else { return false } }
            if maxWageGbp > 0 { guard let w = p.wage, Double(w) <= maxWageGbp else { return false } }
            if !expiry.isEmpty { guard let e = p.exp, e <= expiry else { return false } }
            if f.listedOnly && p.lst != true { return false }
            if f.hideNotForSale && p.nfs == true { return false }
            if let ri = roleIdx, f.minRoleScore > 0, r.roleScores[ri] < f.minRoleScore { return false }
            if f.minMeta > 0 && r.meta < f.minMeta { return false }
            if f.minGrowth > 0 && (r.growth == PlayerRow.noGrowth || r.growth < f.minGrowth) { return false }
            if f.onlyNew && !r.isNew { return false }
            if f.freeAgentsOnly && !(p.club ?? "").isEmpty { return false }
            if let ctx = bid {
                let s = BidSignals.of(r, ctx)
                if f.hideBlocked && s.contains(where: { $0.kind == .blocked }) { return false }
                if f.bidOnly && !s.contains(where: { $0.kind == .opportunity }) { return false }
            }
            if let idx = lastSeason {
                guard let e = idx.byUid[r.id] else { return false }
                if e.line.minutes < f.minLastMinutes { return false }
                if f.minLastRating > 0 && (e.line.rated == 0 || e.line.rating < f.minLastRating) { return false }
                if f.minOutput > 0 { guard let o = idx.output(r.id), o >= Double(f.minOutput) else { return false } }
            }
            for rule in f.rules {
                // A known attribute with no data for this player fails the rule.
                let v: Int
                if let i = attrIdx[rule.key] { v = p.a.flatMap { i < $0.count ? Int($0[i]) : nil } ?? 0 }
                else if let i = hidIdx[rule.key] { v = p.h.flatMap { i < $0.count ? Int($0[i]) : nil } ?? 0 }
                else if let i = perIdx[rule.key] { v = p.p.flatMap { i < $0.count ? Int($0[i]) : nil } ?? 0 }
                else { continue }   // attribute this export doesn't know at all
                if v < rule.min { return false }
            }
            return true
        }
    }

    /// Staff search. With `club`, rows also get their Interest (doubt), and an `area` filter ranks people
    /// for that job at your club: only those who can do it, with paid jobs or free, scored in `areaScore`.
    public static func apply(_ f: StaffFilter, to rows: [StaffRow], meta: ExportMeta, club: StaffClubContext? = nil) -> [StaffRow] {
        let text = f.text.trimmingCharacters(in: .whitespaces).lowercased()
        let job = f.job.trimmingCharacters(in: .whitespaces).lowercased()
        let nation = f.nation.trimmingCharacters(in: .whitespaces).lowercased()
        let idx = Dictionary(uniqueKeysWithValues: meta.staffAttrKeys.enumerated().map { ($1, $0) })
        let area = f.area.isEmpty ? nil : StaffAdvisor.areas.first { $0.title == f.area }
        let excluded = Set(f.excludedJobs)
        let floor = area.flatMap { a in club?.bests[a.title] }.map { $0 + 2 } ?? 0
        return rows.compactMap { r0 in
            var r = r0
            let p = r.person
            if r.age < f.minAge || r.age > f.maxAge || p.ca < f.minCA { return nil }
            if f.gender == 1 && p.f == 1 { return nil }
            if f.gender == 2 && p.f != 1 { return nil }
            if f.freeAgentsOnly && !r.club.isEmpty { return nil }
            if !excluded.isEmpty && excluded.contains(r.job) { return nil }
            if !text.isEmpty && !(p.n + " " + (p.club ?? "")).lowercased().contains(text) { return nil }
            if !job.isEmpty && !r.job.lowercased().contains(job) { return nil }
            if !nation.isEmpty && !(p.nat ?? "").lowercased().contains(nation) { return nil }
            for rule in f.rules {
                guard let i = idx[rule.key] else { continue }
                let v = p.s.flatMap { i < $0.count ? Int($0[i]) : nil } ?? 0
                if v < rule.min { return nil }
            }
            if let club {
                r.interestKnown = true
                r.doubt = r.club == club.club ? nil : StaffAdvisor.doubt(r, clubRep: club.reputation)
            }
            if let area {
                guard StaffAdvisor.canDo(r, area), let sc = StaffAdvisor.areaScore(r, area: area, meta: meta) else { return nil }
                if !r.club.isEmpty && (p.wage ?? 0) <= 0 { return nil }          // board members, volunteers
                r.areaScore = sc
                if let club {
                    if f.upgradesOnly && (r.club == club.club || sc < floor) { return nil }
                    if f.likelyOnly && r.doubt != nil { return nil }
                    if club.maxWageGbp > 0, let w = p.wage, w > club.maxWageGbp { return nil }
                }
            }
            return r
        }
    }
}

// MARK: - Display helpers

public enum AttributeGroups {
    public static let technical = ["Corners", "Crossing", "Dribbling", "Finishing", "FirstTouch", "FreeKicks", "Heading",
                                   "LongShots", "LongThrows", "Marking", "Passing", "PenaltyTaking", "Tackling", "Technique"]
    public static let mental = ["Aggression", "Anticipation", "Bravery", "Composure", "Concentration", "Decisions",
                                "Determination", "Flair", "Leadership", "OffTheBall", "Positioning", "Teamwork", "Vision", "WorkRate"]
    public static let physical = ["Acceleration", "Agility", "Balance", "JumpingReach", "NaturalFitness", "Pace", "Stamina", "Strength"]
    public static let goalkeeping = ["AerialReach", "CommandOfArea", "Communication", "Eccentricity", "Handling", "Kicking",
                                     "OneOnOnes", "Punching", "Reflexes", "RushingOut", "Throwing"]
    /// Attributes you can read off a player's profile in game (used by Calibration).
    public static let visibleOutfield = technical + mental + physical

    // FM27 staff attributes (Coaching / Mental / Knowledge / Medical & data).
    public static let staffCoaching = ["Attacking", "Defending", "Fitness", "Goalkeeping", "Possession", "SetPieces",
                                       "Tactical", "Technical", "WorkingWithYoungsters"]
    public static let staffMental = ["Determination", "Motivating", "PeopleManagement", "Authority", "Adaptability"]
    public static let staffKnowledge = ["JudgingAbility", "JudgingPotential", "JudgingStaff", "Negotiating", "TacticalKnowledge",
                                        "DataAnalysis", "Physiotherapy", "SportsScience"]

    /// FM27 shows staff attributes as words; bands checked against in-game staff profiles.
    public static func staffWord(_ v: Int) -> String {
        switch v {
        case ..<1: "–"
        case 1...4: "Unsuited"
        case 5...6: "Reasonable"
        case 7...9: "Competent"
        case 10...11: "Average"
        case 12...14: "Good"
        case 15...17: "Very Good"
        default: "Outstanding"
        }
    }

    private static let special: [String: String] = [
        "OneOnOnes": "One on Ones", "FirstTouch": "First Touch", "OffTheBall": "Off the Ball",
        "GkDistribution": "GK Distribution", "GkHandling": "GK Handling", "GkShotStopping": "GK Shot Stopping",
        "ImportantMatches": "Important Matches", "InjuryProneness": "Injury Proneness",
        "WorkingWithYoungsters": "Working with Youngsters", "JudgingAbility": "Judging Player Ability",
        "JudgingPotential": "Judging Player Potential", "JudgingStaff": "Judging Staff Ability",
        "ManManagement": "Man Management", "DataAnalysis": "Data Analysis", "SportsScience": "Sports Science",
    ]

    public static func label(_ key: String) -> String {
        if let s = special[key] { return s }
        var out = ""
        for ch in key {
            if ch.isUppercase && !out.isEmpty { out.append(" ") }
            out.append(ch)
        }
        return out
    }
}

public enum Money {
    public static func format(_ gbp: Int?, symbol: String, perGbp: Double) -> String {
        guard let gbp, gbp >= 0 else { return "—" }
        let v = Double(gbp) * perGbp
        switch v {
        case 1_000_000...: return "\(symbol)\(String(format: v >= 100_000_000 ? "%.0f" : "%.1f", v / 1_000_000))M"
        case 1_000...: return "\(symbol)\(Int((v / 1_000).rounded()))K"
        default: return "\(symbol)\(Int(v))"
        }
    }
}
