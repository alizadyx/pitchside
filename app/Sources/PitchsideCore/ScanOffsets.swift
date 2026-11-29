import Foundation

/// A JSON value that keeps object keys in file order (Foundation's decoders don't). The offsets file
/// lists attributes in a fixed order, and the export's arrays must follow it.
public indirect enum OrderedJSON: Sendable {
    case null, bool(Bool), number(Double), string(String), array([OrderedJSON]), object([(String, OrderedJSON)])

    public static func parse(_ data: Data) throws -> OrderedJSON {
        var p = Parser(bytes: [UInt8](data))
        p.skip()
        let v = try p.value()
        return v
    }

    public subscript(_ key: String) -> OrderedJSON? {
        guard case .object(let kv) = self else { return nil }
        return kv.first { $0.0.caseInsensitiveCompare(key) == .orderedSame }?.1
    }

    /// Numbers, or hex strings like "0x278" / "-0x10".
    public var int: Int? {
        switch self {
        case .number(let d): return Int(d)
        case .string(let s):
            var t = s.trimmingCharacters(in: .whitespaces)
            let neg = t.hasPrefix("-")
            if neg { t.removeFirst() }
            let v = t.lowercased().hasPrefix("0x") ? Int(t.dropFirst(2), radix: 16) : Int(t)
            return v.map { neg ? -$0 : $0 }
        default: return nil
        }
    }
    public var string: String? { if case .string(let s) = self { return s }; return nil }
    public var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    public var array: [OrderedJSON]? { if case .array(let a) = self { return a }; return nil }
    public var pairs: [(String, OrderedJSON)]? { if case .object(let kv) = self { return kv }; return nil }

    struct Parser {
        let bytes: [UInt8]
        var i = 0

        mutating func skip() {
            while i < bytes.count {
                let c = bytes[i]
                if c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09 { i += 1; continue }
                if c == UInt8(ascii: "/"), i + 1 < bytes.count, bytes[i + 1] == UInt8(ascii: "/") {   // // comments
                    while i < bytes.count, bytes[i] != 0x0A { i += 1 }
                    continue
                }
                break
            }
        }

        mutating func value() throws -> OrderedJSON {
            skip()
            guard i < bytes.count else { throw ParseError.end }
            switch bytes[i] {
            case UInt8(ascii: "{"):
                i += 1
                var kv: [(String, OrderedJSON)] = []
                skip()
                if i < bytes.count, bytes[i] == UInt8(ascii: "}") { i += 1; return .object(kv) }
                while true {
                    skip()
                    guard case .string(let k) = try value() else { throw ParseError.syntax(i) }
                    skip()
                    guard i < bytes.count, bytes[i] == UInt8(ascii: ":") else { throw ParseError.syntax(i) }
                    i += 1
                    kv.append((k, try value()))
                    skip()
                    guard i < bytes.count else { throw ParseError.end }
                    if bytes[i] == UInt8(ascii: ",") {
                        i += 1; skip()
                        if i < bytes.count, bytes[i] == UInt8(ascii: "}") { i += 1; return .object(kv) }   // trailing comma
                        continue
                    }
                    if bytes[i] == UInt8(ascii: "}") { i += 1; return .object(kv) }
                    throw ParseError.syntax(i)
                }
            case UInt8(ascii: "["):
                i += 1
                var a: [OrderedJSON] = []
                skip()
                if i < bytes.count, bytes[i] == UInt8(ascii: "]") { i += 1; return .array(a) }
                while true {
                    a.append(try value())
                    skip()
                    guard i < bytes.count else { throw ParseError.end }
                    if bytes[i] == UInt8(ascii: ",") {
                        i += 1; skip()
                        if i < bytes.count, bytes[i] == UInt8(ascii: "]") { i += 1; return .array(a) }
                        continue
                    }
                    if bytes[i] == UInt8(ascii: "]") { i += 1; return .array(a) }
                    throw ParseError.syntax(i)
                }
            case UInt8(ascii: "\""):
                i += 1
                var out: [UInt8] = []
                while i < bytes.count, bytes[i] != UInt8(ascii: "\"") {
                    if bytes[i] == UInt8(ascii: "\\"), i + 1 < bytes.count {
                        i += 1
                        switch bytes[i] {
                        case UInt8(ascii: "n"): out.append(0x0A)
                        case UInt8(ascii: "t"): out.append(0x09)
                        case UInt8(ascii: "r"): out.append(0x0D)
                        case UInt8(ascii: "u"):
                            if i + 4 < bytes.count, let code = UInt32(String(decoding: bytes[(i + 1)...(i + 4)], as: UTF8.self), radix: 16),
                               let sc = Unicode.Scalar(code) {
                                out.append(contentsOf: Array(String(Character(sc)).utf8))
                            }
                            i += 4
                        default: out.append(bytes[i])
                        }
                        i += 1
                        continue
                    }
                    out.append(bytes[i]); i += 1
                }
                i += 1
                return .string(String(decoding: out, as: UTF8.self))
            case UInt8(ascii: "t"): i += 4; return .bool(true)
            case UInt8(ascii: "f"): i += 5; return .bool(false)
            case UInt8(ascii: "n"): i += 4; return .null
            default:
                let start = i
                while i < bytes.count, "+-0123456789.eE".utf8.contains(bytes[i]) { i += 1 }
                guard i > start, let d = Double(String(decoding: bytes[start..<i], as: UTF8.self)) else { throw ParseError.syntax(start) }
                return .number(d)
            }
        }
    }

    public enum ParseError: Error { case end, syntax(Int) }
}

/// Where each field lives in FM's native objects (the same offsets file the BepInEx plugin reads).
/// Fields missing from the file keep the defaults below, which are the plugin's defaults, so both
/// scanners read a partial file the same way.
public struct ScanOffsets: Sendable {
    public var version = "fm26.3-windows-defaults (unverified on FM27/Mac)"
    public var verified = false
    public var engineImage = ""
    public var objUid = 0x0C
    public var playerOffsets = [0x288, 0x380]
    public var staffOffsets = [0x100, 0x450]
    public var playerTypes: [String] = []
    public var staffTypes: [String] = []
    public var playerTypeOffsets: [String: Int] = [:]

    public var stringsNested = true
    public var stringsTextOffset = 4

    public struct Person: Sendable {
        public var firstName = 0x50, secondName = 0x58, commonName = 0x60, nation = 0x68
        public var nationName = 0x30, nationShortName = 0x20, dob = 0x88, contract = 0xA8, club = 0
        public var gender = 0x19, genderFemaleBit = 0x10
        public var personality: [(String, Int)] = [("Adaptability", 0x70), ("Ambition", 0x71), ("Loyalty", 0x72), ("Pressure", 0x73),
                                                   ("Professionalism", 0x74), ("Sportsmanship", 0x75), ("Temperament", 0x76),
                                                   ("Controversy", 0x77)]
    }
    public struct Player: Sendable {
        public var ca = 0x264, pa = 0x266, homeRep = 0x25E, currentRep = 0x260, worldRep = 0x262, height = 0x22E
        public var positions = 0x150, attributes = 0x15F, attributeScale = 5, value = 0x234, askingPrice = 0x238
        public var attributeMap: [(String, Int)] = []
        public var hiddenMap: [(String, Int)] = []
        /// Fitness (0 = not read): condition and sharpness are i16 hundredths of a percent.
        public var condition = 0, sharpness = 0, jadedness = 0
        /// Pointer to the injury list holder; each injury has its start date and min/max days out.
        public var injuries = 0, injuryStart = 0x20, injuryMaxDays = 0x28, injuryMinDays = 0x2A
        public var positionKeys = ["GK", "SW", "DL", "DC", "DR", "DM", "ML", "MC", "MR", "AML", "AMC", "AMR", "ST", "WBL", "WBR"]
    }
    public struct Staff: Sendable {
        public var ca = 0xDA, pa = 0xDC, currentRep = 0xD6, worldRep = 0xD8, attributes = 0x10, attributeScale = 5
        public var rawKeys: [String] = []
        public var attributeMap: [(String, Int)] = []
    }
    public struct Contract: Sendable {
        public var team = 0x10, weeklyWage = 0x20, expiry = 0x48, job = 0x26, statusFlags = 0x57, signed = 0x44
    }
    public struct Club: Sendable {
        public var teamClub = 0x30, teamReputation = 0xA8, teamCompetition = 0x50, teamSchedule = 0xA0, teamDate = 0
        public var teamAgeLimit = 0x2C, teamSquad = 0x38
        public var teamType: String? = "N2db4TEAME", clubType: String? = "N2db4CLUBE"
        public var scheduleNextMatch = 0x94, clubName = 0xC0, clubShortName = 0xC8, compName = 0x40, compShortName = 0x48
    }

    /// One player's stats in one match (class 23GAME_MATCH_PLAYER_STATS). Positions from FM27 Analyst's
    /// Windows map; the scanner checks them and slides the whole block if the Mac layout differs.
    public struct MatchStats: Sendable {
        public var type = "23GAME_MATCH_PLAYER_STATS"
        public var personIndex = 0x18, xg = 0x1C, xa = 0x24, distance = 0x68, rating = 0x86, shirt = 0x8A
        public var goals = 0x8F, assists = 0xA3, shots = 0x94, onTarget = 0x95, passes = 0xBE, passesCompleted = 0xBF
        /// The person's database index, which the records point at (relative to the person sub-object).
        public var personDbIndex = 0x8
    }
    public var matchStats = MatchStats()

    public var person = Person()
    public var player = Player()
    public var staff = Staff()
    public var contract = Contract()
    public var club = Club()

    public init() {
        player.attributeMap = [("Crossing", 0x00), ("Dribbling", 0x01), ("Finishing", 0x02), ("Heading", 0x03), ("LongShots", 0x04),
                               ("Marking", 0x05), ("OffTheBall", 0x06), ("Passing", 0x07), ("PenaltyTaking", 0x08), ("Tackling", 0x09),
                               ("Vision", 0x0A), ("Handling", 0x0B), ("AerialReach", 0x0C), ("CommandOfArea", 0x0D),
                               ("Communication", 0x0E), ("Kicking", 0x0F), ("Throwing", 0x10), ("Anticipation", 0x11),
                               ("Decisions", 0x12), ("OneOnOnes", 0x13), ("Positioning", 0x14), ("Reflexes", 0x15),
                               ("FirstTouch", 0x16), ("Technique", 0x17), ("LeftFoot", 0x18), ("RightFoot", 0x19), ("Flair", 0x1A),
                               ("Corners", 0x1B), ("Teamwork", 0x1C), ("WorkRate", 0x1D), ("LongThrows", 0x1E), ("Eccentricity", 0x1F),
                               ("RushingOut", 0x20), ("Punching", 0x21), ("Acceleration", 0x22), ("FreeKicks", 0x23),
                               ("Strength", 0x24), ("Stamina", 0x25), ("Pace", 0x26), ("JumpingReach", 0x27), ("Leadership", 0x28),
                               ("Balance", 0x2A), ("Bravery", 0x2B), ("Aggression", 0x2D), ("Agility", 0x2E),
                               ("NaturalFitness", 0x32), ("Determination", 0x33), ("Composure", 0x34), ("Concentration", 0x35)]
        player.hiddenMap = [("Dirtiness", 0x29), ("Consistency", 0x2C), ("ImportantMatches", 0x2F), ("InjuryProneness", 0x30),
                            ("Versatility", 0x31)]
        staff.attributeMap = [("Attacking", 0x22), ("Defending", 0x23), ("Fitness", 0x24), ("Mental", 0x25), ("Technical", 0x26),
                              ("Tactical", 0x27), ("SetPieces", 0x33), ("Determination", 0x0D), ("ManManagement", 0x1E),
                              ("Motivating", 0x1F), ("JudgingAbility", 0x1C), ("JudgingPotential", 0x1D), ("JudgingStaff", 0x32),
                              ("Negotiating", 0x31), ("TacticalKnowledge", 0x21), ("Physiotherapy", 0x20), ("SportsScience", 0x2F),
                              ("DataAnalysis", 0x2C), ("WorkingWithYoungsters", 0x0C), ("GkDistribution", 0x2A),
                              ("GkHandling", 0x29), ("GkShotStopping", 0x1B)]
    }

    public static func load(_ data: Data) throws -> ScanOffsets {
        let j = try OrderedJSON.parse(data)
        var o = ScanOffsets()
        func int(_ v: OrderedJSON?, _ into: inout Int) { if let x = v?.int { into = x } }
        func map(_ v: OrderedJSON?) -> [(String, Int)]? { v?.pairs?.compactMap { k, x in x.int.map { (k, $0) } } }
        if let s = j["Version"]?.string { o.version = s }
        if let b = j["Verified"]?.bool { o.verified = b }
        if let s = j["EngineImage"]?.string { o.engineImage = s }
        int(j["ObjUid"], &o.objUid)
        if let a = j["PlayerOffsets"]?.array { o.playerOffsets = a.compactMap(\.int) }
        if let a = j["StaffOffsets"]?.array { o.staffOffsets = a.compactMap(\.int) }
        if let a = j["PlayerTypes"]?.array { o.playerTypes = a.compactMap(\.string).filter { !$0.isEmpty } }
        if let a = j["StaffTypes"]?.array { o.staffTypes = a.compactMap(\.string).filter { !$0.isEmpty } }
        if let m = map(j["PlayerTypeOffsets"]) { o.playerTypeOffsets = Dictionary(m, uniquingKeysWith: { a, _ in a }) }
        if let s = j["Strings"] {
            if let b = s["Nested"]?.bool { o.stringsNested = b }
            int(s["TextOffset"], &o.stringsTextOffset)
        }
        if let p = j["Person"] {
            int(p["FirstName"], &o.person.firstName); int(p["SecondName"], &o.person.secondName)
            int(p["CommonName"], &o.person.commonName); int(p["Nation"], &o.person.nation)
            int(p["NationName"], &o.person.nationName); int(p["NationShortName"], &o.person.nationShortName)
            int(p["Dob"], &o.person.dob); int(p["Contract"], &o.person.contract); int(p["Club"], &o.person.club)
            int(p["Gender"], &o.person.gender); int(p["GenderFemaleBit"], &o.person.genderFemaleBit)
            if let m = map(p["Personality"]) { o.person.personality = m }
        }
        if let m = j["MatchStats"] {
            if let t = m["Type"]?.string { o.matchStats.type = t }
            int(m["PersonIndex"], &o.matchStats.personIndex); int(m["Xg"], &o.matchStats.xg); int(m["Xa"], &o.matchStats.xa)
            int(m["Distance"], &o.matchStats.distance); int(m["Rating"], &o.matchStats.rating); int(m["Shirt"], &o.matchStats.shirt)
            int(m["Goals"], &o.matchStats.goals); int(m["Assists"], &o.matchStats.assists); int(m["Shots"], &o.matchStats.shots)
            int(m["OnTarget"], &o.matchStats.onTarget); int(m["Passes"], &o.matchStats.passes)
            int(m["PassesCompleted"], &o.matchStats.passesCompleted); int(m["PersonDbIndex"], &o.matchStats.personDbIndex)
        }
        if let p = j["Player"] {
            int(p["Ca"], &o.player.ca); int(p["Pa"], &o.player.pa); int(p["HomeRep"], &o.player.homeRep)
            int(p["CurrentRep"], &o.player.currentRep); int(p["WorldRep"], &o.player.worldRep); int(p["Height"], &o.player.height)
            int(p["Positions"], &o.player.positions); int(p["Attributes"], &o.player.attributes)
            int(p["AttributeScale"], &o.player.attributeScale); int(p["Value"], &o.player.value)
            int(p["AskingPrice"], &o.player.askingPrice)
            int(p["Condition"], &o.player.condition); int(p["Sharpness"], &o.player.sharpness)
            int(p["Jadedness"], &o.player.jadedness); int(p["Injuries"], &o.player.injuries)
            int(p["InjuryStart"], &o.player.injuryStart); int(p["InjuryMaxDays"], &o.player.injuryMaxDays)
            int(p["InjuryMinDays"], &o.player.injuryMinDays)
            if let m = map(p["AttributeMap"]) { o.player.attributeMap = m }
            if let m = map(p["HiddenMap"]) { o.player.hiddenMap = m }
            if let a = p["PositionKeys"]?.array { o.player.positionKeys = a.compactMap(\.string) }
        }
        if let s = j["Staff"] {
            int(s["Ca"], &o.staff.ca); int(s["Pa"], &o.staff.pa); int(s["CurrentRep"], &o.staff.currentRep)
            int(s["WorldRep"], &o.staff.worldRep); int(s["Attributes"], &o.staff.attributes)
            int(s["AttributeScale"], &o.staff.attributeScale)
            if let a = s["RawKeys"]?.array { o.staff.rawKeys = a.compactMap(\.string) }
            if let m = map(s["AttributeMap"]) { o.staff.attributeMap = m }
        }
        if let c = j["Contract"] {
            int(c["Team"], &o.contract.team); int(c["WeeklyWage"], &o.contract.weeklyWage); int(c["Expiry"], &o.contract.expiry)
            int(c["Job"], &o.contract.job); int(c["StatusFlags"], &o.contract.statusFlags); int(c["Signed"], &o.contract.signed)
        }
        if let c = j["Club"] {
            int(c["TeamClub"], &o.club.teamClub); int(c["TeamReputation"], &o.club.teamReputation)
            int(c["TeamCompetition"], &o.club.teamCompetition); int(c["TeamSchedule"], &o.club.teamSchedule)
            int(c["TeamDate"], &o.club.teamDate); int(c["TeamAgeLimit"], &o.club.teamAgeLimit); int(c["TeamSquad"], &o.club.teamSquad)
            if let s = c["TeamType"] { o.club.teamType = s.string }
            if let s = c["ClubType"] { o.club.clubType = s.string }
            int(c["ScheduleNextMatch"], &o.club.scheduleNextMatch); int(c["ClubName"], &o.club.clubName)
            int(c["ClubShortName"], &o.club.clubShortName); int(c["CompName"], &o.club.compName)
            int(c["CompShortName"], &o.club.compShortName)
        }
        return o
    }
}
