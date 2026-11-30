import AppKit
import PitchsideCore

/// How Pitchside is talking to FM right now.
enum AgentLink: Equatable {
    case unknown
    case connected        // the native reader is running inside FM
    case fmWithoutAgent   // FM is open but was started without the Pitchside launch option
    case fmNotRunning

    var label: String {
        switch self {
        case .unknown: "Checking FM…"
        case .connected: "FM connected"
        case .fmWithoutAgent: "FM running (plugin mode)"
        case .fmNotRunning: "FM not running"
        }
    }

    var help: String {
        switch self {
        case .unknown: ""
        case .connected: "Pitchside reads FM's memory directly. Scans take a few seconds and never need the BepInEx launcher."
        case .fmWithoutAgent: "FM was started without Pitchside's launch option, so scans go through the BepInEx plugin (if installed). Re-run install.sh and restart FM from Steam for the faster native reader."
        case .fmNotRunning: "Start FM from Steam and load your save, then Scan (⌘R)."
        }
    }
}

extension Store {
    /// Pings the agent off the main thread; skipped while a native scan holds the agent's single connection.
    func checkAgent() {
        guard !nativeScanning, !pingInFlight else { return }
        pingInFlight = true
        Task.detached(priority: .utility) {
            let up = AgentClient.isRunning()
            let fm = up || NSWorkspace.shared.runningApplications.contains {
                ($0.localizedName ?? "").localizedCaseInsensitiveContains("Football Manager")
                    || ($0.executableURL?.path ?? "").contains("Football Manager")
            }
            await MainActor.run {
                self.pingInFlight = false
                self.agentLink = up ? .connected : fm ? .fmWithoutAgent : .fmNotRunning
            }
        }
    }

    /// Offsets: the user's copy in Application Support (kept current by install.sh), else the one inside the app.
    nonisolated static func loadScanOffsets() throws -> ScanOffsets {
        if let d = try? Data(contentsOf: ScoutFiles.offsets) { return try ScanOffsets.load(d) }
        guard let url = Bundle.main.url(forResource: "offsets", withExtension: "json") else {
            throw AgentError.agent("No offsets file found. Re-run install.sh.")
        }
        return try ScanOffsets.load(Data(contentsOf: url))
    }

    func scanNative() {
        guard !nativeScanning else { return }
        nativeScanning = true
        hint = nil
        status = PluginStatus(state: "scanning", mode: "dump", progress: 0, message: "Connecting to FM…")
        let club = myClub
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let cached = censusCache
        Task.detached(priority: .userInitiated) {
            let started = Date()
            let progress: NativeScanner.Progress = { p, m in
                Task { @MainActor in
                    guard self.nativeScanning else { return }
                    self.status = PluginStatus(state: "scanning", mode: "dump", progress: p, message: m)
                }
            }
            do {
                let offsets = try Store.loadScanOffsets()
                let client = try AgentClient()
                // Same game process as last time: reuse its class map and skip the full memory pass.
                let pid = (try? client.hello())?.pid
                let reuse = pid != nil && cached?.pid == pid ? cached?.census : nil
                let r = try NativeScanner(memory: client, offsets: offsets, readerVersion: "native \(version)")
                    .scan(database: 2, club: club.isEmpty ? nil : club, reuse: reuse, progress: progress)
                Perf.log("native scan", since: started, detail: "\(r.players) players, \(r.staff) staff" + (reuse != nil ? ", class map reused" : ""))
                try FileManager.default.createDirectory(at: ScoutFiles.dir, withIntermediateDirectories: true)
                try JSONEncoder().encode(r.export).write(to: ScoutFiles.export, options: .atomic)
                try? r.diagnostics.write(to: ScoutFiles.diagnostics, atomically: true, encoding: .utf8)
                let ms = r.export.meta.scanMs ?? 0
                await MainActor.run {
                    if let pid { self.censusCache = (pid, r.census) }
                    self.nativeScanning = false
                    self.status = PluginStatus(state: "done", mode: "dump", progress: 1,
                                               message: "Scan done: \(r.players.formatted()) players, \(r.staff.formatted()) staff in \(String(format: "%.1f", Double(ms) / 1000)) s",
                                               players: r.players, staff: r.staff)
                    self.reload()
                }
            } catch {
                await MainActor.run { self.censusCache = nil }   // start from a full memory pass next time
                try? "Native scan failed \(Date())\n\(error.localizedDescription)\n".write(to: ScoutFiles.diagnostics, atomically: true, encoding: .utf8)
                await MainActor.run {
                    self.nativeScanning = false
                    self.status = PluginStatus(state: "error", mode: "dump", message: "Scan failed: \(error.localizedDescription)")
                    self.checkAgent()
                }
            }
        }
    }
}
