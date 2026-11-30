import Foundation
import PitchsideCore

let args = CommandLine.arguments
if args.count == 4, args[1] == "shortlist" {
    do { print(try Audit.shortlist(exportPath: args[2], tokensPath: args[3])) } catch { print("failed: \(error)") }
    exit(0)
}
if args.count == 6, args[1] == "rotation" {
    do { print(try Audit.rotation(exportPath: args[2], club: args[3], formation: args[4], matches: Int(args[5]) ?? 3)) }
    catch { print("failed: \(error)") }
    exit(0)
}
if args.count >= 5, args[1] == "roster" {
    // PitchsideAudit roster <save-stats.json> <roster.json> <offsets.json> [name]: build an export from a save.
    do {
        let stats = try SaveStats.load(Data(contentsOf: URL(fileURLWithPath: args[2])))
        let offsets = try ScanOffsets.load(Data(contentsOf: URL(fileURLWithPath: args[4])))
        var names = SaveNames()
        names.nations = [139: "England"]; names.competitions = [10: "Vanarama National League"]
        let t = Date()
        let file = try SaveRoster.export(Data(contentsOf: URL(fileURLWithPath: args[3])), stats: stats, names: names, offsets: offsets)
        print("players \(file.players.count), staff \(file.staff.count) in \(Int(Date().timeIntervalSince(t) * 1000)) ms")
        let who = args.count > 5 ? args[5] : "Charlie Cooper"
        for p in file.players where p.n == who {
            print(p.n, p.ca, p.pa, p.nat ?? "-", p.nat2 ?? [], p.club ?? "-", p.div ?? "-", p.wage ?? -1, p.exp ?? "-", p.ft ?? "-")
            print(zip(file.meta.playerAttrKeys, p.a ?? []).map { "\($0)=\($1)" }.joined(separator: " "))
            print(zip(file.meta.positionKeys, p.pos ?? []).map { "\($0)=\($1)" }.joined(separator: " "))
        }
        if let s = file.staff.first(where: { $0.club == "Horsham" }) {
            print(s.n, s.job ?? "-", s.ca, zip(file.meta.staffAttrKeys, s.s ?? []).map { "\($0)=\($1)" }.joined(separator: " "))
        }
    } catch { print("failed: \(error)"); exit(1) }
    exit(0)
}
if args.count >= 3, args[1] == "league" {
    // PitchsideAudit league <save-stats.json>: league analysis for your club's leagues.
    do {
        let s = try SaveStats.load(Data(contentsOf: URL(fileURLWithPath: args[2])))
        let a = LeagueAnalysis(stats: s)
        print("my leagues:", a.myLeagues().map { "\($0.season):\($0.competition)" })
        guard let (season, comp) = a.myLeagues().first(where: { $0.season == s.lastSeasonYear }) else { exit(0) }
        let t = a.table(competition: comp, season: season)
        print("table \(comp) \(season): \(t.count) clubs")
        for (i, r) in t.prefix(24).enumerated() {
            print(String(format: "%2d %-22@ P%2d W%2d D%2d L%2d %3d-%3d %3d pts | stat %2d xG %5.1f-%5.1f xPPG %.2f PPG %.2f luck %+.2f",
                         i + 1, r.name as NSString, r.all.played, r.all.won, r.all.drawn, r.all.lost, r.all.goalsFor, r.all.goalsAgainst,
                         r.all.points, r.statMatches, r.xgFor, r.xgAgainst, r.xPPG, r.ppgInStatMatches, r.luck))
        }
        let prof = a.profiles(competition: comp, season: season)
        if let me = s.clubUid {
            for (m, v, p) in LeagueAnalysis.percentiles(me, in: prof) { print(String(format: "  %-28@ %6.2f  %3.0f", m.title as NSString, v, p)) }
            print("strength", a.strength(me) as Any)
            for f in s.fixtures.filter({ !$0.played }).prefix(6) {
                let o = a.clubId(named: f.opponent)
                print(" next", f.date, f.opponent, f.home ? "H" : "A", o.flatMap { a.difficulty(opponent: $0, mine: me, home: f.home) } as Any)
            }
            print("team percentiles for effectiveness:", Effectiveness.teamPercentiles(a)?.sorted { $0.key < $1.key }.map { "\($0.key)=\(Int($0.value))" } ?? [])
            print("form", a.form(me, last: 5).map { "\($0.opponent) \($0.goalsFor)-\($0.goalsAgainst) xG \($0.xgFor)-\($0.xgAgainst)" })
        }
    } catch { print("failed: \(error)"); exit(1) }
    exit(0)
}
if args.count >= 3, args[1] == "savestats" {
    // PitchsideAudit savestats <save-stats.json> [uid]: load an imported save summary.
    let t = Date()
    do {
        let s = try SaveStats.load(Data(contentsOf: URL(fileURLWithPath: args[2])))
        print("loaded in \(Int(Date().timeIntervalSince(t) * 1000)) ms: career \(s.career.count), current \(s.current.count), matches \(s.matches.count), last season \(s.lastSeasonYear ?? 0)")
        if args.count > 3, let uid = UInt32(args[3]) {
            for r in s.career[uid] ?? [] { print(r.label, r.club, r.group, r.line.apps, r.line.goals, r.line.rating) }
            if let y = s.lastSeasonYear, let l = s.season(uid, year: y) { print("last season", l.apps, l.goals, l.assists, l.rating) }
        }
    } catch { print("failed: \(error)"); exit(1) }
    exit(0)
}
if args.count >= 4, args[1] == "agentscan" {
    // PitchsideAudit agentscan <socket> <offsets.json> [out.json]: scan through the in-game agent.
    do {
        let client = try AgentClient(socketPath: args[2])
        let offsets = try ScanOffsets.load(Data(contentsOf: URL(fileURLWithPath: args[3])))
        let r = try NativeScanner(memory: client, offsets: offsets, readerVersion: "audit").scan(club: ProcessInfo.processInfo.environment["PITCHSIDE_CLUB"]) { p, m in
            FileHandle.standardError.write("\(Int(p * 100))% \(m)\n".data(using: .utf8)!)
        }
        if ProcessInfo.processInfo.environment["PITCHSIDE_TWICE"] != nil {
            let t = Date()
            let again = try NativeScanner(memory: client, offsets: offsets, readerVersion: "audit").scan(reuse: r.census)
            FileHandle.standardError.write("second scan reusing the class map: \(again.players) players, \(again.staff) staff in \(Int(Date().timeIntervalSince(t) * 1000)) ms\n".data(using: .utf8)!)
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let data = try enc.encode(r.export)
        if args.count > 4 { try data.write(to: URL(fileURLWithPath: args[4])) } else { print(String(decoding: data, as: UTF8.self)) }
        FileHandle.standardError.write("\(r.players) players, \(r.staff) staff, game date \(r.export.meta.gameDate ?? "-")\n\(r.diagnostics)".data(using: .utf8)!)
    } catch { print("failed: \(error)"); exit(1) }
    exit(0)
}
guard args.count >= 3 else {
    print("usage: PitchsideAudit <export.json> <out.json> [\"Club name\"]"); exit(1)
}
do {
    let n = try Audit.dump(exportPath: args[1], club: args.count > 3 ? args[3] : "Manchester United", outPath: args[2])
    print("Wrote \(args[2]) (\(n) players)")
} catch {
    print("Audit failed: \(error.localizedDescription)"); exit(1)
}
