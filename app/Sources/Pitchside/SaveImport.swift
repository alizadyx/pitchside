import AppKit
import PitchsideCore
import UniformTypeIdentifiers

/// Imports season, career and recent-match stats from an FM save. Runs the bundled script with fmsave in a
/// private Python environment (made on first use from Python 3.12+ on this Mac). Read-only: the save is
/// never changed.
enum SaveImporter {
    static let fmsaveVersion = "0.14.9"
    static var envDir: URL { ScoutFiles.dir.appendingPathComponent("save-reader", isDirectory: true) }
    static var envPython: URL { envDir.appendingPathComponent("bin/python3") }
    static var gamesFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Sports Interactive/Football Manager 27/games", isDirectory: true)
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ s: String) { errorDescription = s }
    }

    /// Python 3.12 or newer: Homebrew, python.org or whatever `python3` is on the path.
    static func findPython() -> URL? {
        var candidates: [String] = []
        for v in ["3.14", "3.13", "3.12"] {
            candidates += ["/opt/homebrew/bin/python\(v)", "/usr/local/bin/python\(v)",
                           "/Library/Frameworks/Python.framework/Versions/\(v)/bin/python3"]
        }
        candidates += ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"]
        for c in candidates where FileManager.default.isExecutableFile(atPath: c) {
            if let out = try? run(URL(fileURLWithPath: c), ["-c", "import sys; print(sys.version_info >= (3, 12))"]),
               out.trimmingCharacters(in: .whitespacesAndNewlines) == "True" {
                return URL(fileURLWithPath: c)
            }
        }
        return nil
    }

    /// Runs a program and returns its output; throws with its error text when it fails.
    @discardableResult
    static func run(_ exe: URL, _ args: [String], onLine: ((String) -> Void)? = nil) throws -> String {
        let p = Process()
        p.executableURL = exe
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        var errText = ""
        let lock = NSLock()
        err.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            guard !d.isEmpty, let s = String(data: d, encoding: .utf8) else { return }
            lock.lock(); errText += s; lock.unlock()
            for l in s.split(separator: "\n") { onLine?(String(l)) }
        }
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        err.fileHandleForReading.readabilityHandler = nil
        lock.lock(); let e = errText; lock.unlock()
        guard p.terminationStatus == 0 else {
            let msg = e.split(separator: "\n").last { $0.hasPrefix("error ") }.map { String($0.dropFirst(6)) }
                ?? e.split(separator: "\n").suffix(3).joined(separator: " ")
            throw Failure(msg.isEmpty ? "\(exe.lastPathComponent) failed" : msg)
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// Makes the private environment with fmsave, once.
    static func prepare(_ status: @escaping (Double, String) -> Void) throws {
        let fm = FileManager.default
        if fm.isExecutableFile(atPath: envPython.path),
           (try? run(envPython, ["-c", "import fmsave; print(fmsave.__version__)"]))?.contains(fmsaveVersion) == true {
            return
        }
        guard let python = findPython() else {
            throw Failure("Save import needs Python 3.12 or newer. Install it with `brew install python` (or from python.org), then import again.")
        }
        status(0.02, "Setting up the save reader (one time, about a minute)…")
        try? fm.removeItem(at: envDir)
        try fm.createDirectory(at: ScoutFiles.dir, withIntermediateDirectories: true)
        try run(python, ["-m", "venv", envDir.path])
        status(0.05, "Installing fmsave \(fmsaveVersion)…")
        try run(envPython, ["-m", "pip", "install", "--quiet", "--disable-pip-version-check", "fmsave==\(fmsaveVersion)"])
    }

    /// Imports `save` and writes save-stats.json next to the export. Progress runs 0…1.
    static var rosterURL: URL { ScoutFiles.dir.appendingPathComponent("save-roster.json") }

    static func importSave(_ save: URL, roster: Bool = false, status: @escaping (Double, String) -> Void) throws -> SaveStats {
        try prepare(status)
        guard let script = Bundle.main.url(forResource: "export_save", withExtension: "py", subdirectory: "SaveReader") else {
            throw Failure("The save reader script is missing from the app. Rebuild it with make-app.sh.")
        }
        let tmp = ScoutFiles.dir.appendingPathComponent("save-stats.tmp.json")
        try run(envPython, ["-I", script.path, save.path, tmp.path] + (roster ? ["--roster", rosterURL.path] : [])) { line in
            let parts = line.split(separator: " ", maxSplits: 2)
            if parts.count == 3, parts[0] == "progress", let p = Double(parts[1]) {
                status(0.1 + 0.85 * p, String(parts[2]))
            }
        }
        let data = try Data(contentsOf: tmp)
        let stats = try SaveStats.load(data)
        _ = try? FileManager.default.removeItem(at: SaveStats.url)
        try FileManager.default.moveItem(at: tmp, to: SaveStats.url)
        UserDefaults.standard.set(save.path, forKey: "lastSavePath")
        return stats
    }

    /// Asks for a save file, starting in FM's games folder (or where the last one was).
    @MainActor
    static func chooseSave() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Import an FM save"
        panel.message = "Pick a save (.fm). Pitchside reads season and career stats from it; the save isn't changed."
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if let t = UTType(filenameExtension: "fm") { panel.allowedContentTypes = [t] }
        if let last = UserDefaults.standard.string(forKey: "lastSavePath") {
            panel.directoryURL = URL(fileURLWithPath: last).deletingLastPathComponent()
        } else if FileManager.default.fileExists(atPath: gamesFolder.path) {
            panel.directoryURL = gamesFolder
        }
        return panel.runModal() == .OK ? panel.url : nil
    }
}

extension Store {
    func loadSaveStats() {
        Task.detached(priority: .utility) {
            let started = Date()
            guard let data = try? Data(contentsOf: SaveStats.url, options: .mappedIfSafe), let s = try? SaveStats.load(data) else { return }
            Perf.log("load imported save stats", since: started, detail: "\(data.count / 1_000_000) MB")
            await MainActor.run { self.saveStats = s; self.saveStatsChanged() }
        }
    }

    /// Imports a save's stats; with `everything`, also replaces the scan with the save's players and staff
    /// (for when the game isn't running or the reader can't be used).
    /// A save file's identity for "nothing changed since the last import": path, size and modification time.
    static func signature(_ url: URL) -> String? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = a[.size] as? Int, let date = a[.modificationDate] as? Date else { return nil }
        return "\(url.path)|\(size)|\(Int(date.timeIntervalSince1970))"
    }

    func importSave(everything: Bool = false, force: Bool = false) {
        guard saveImport == nil, let url = SaveImporter.chooseSave() else { return }
        let sig = Store.signature(url)
        // The same file as last time, unchanged: nothing new to read (about a minute saved).
        if !everything, !force, saveStats != nil, let sig, sig == UserDefaults.standard.string(forKey: "lastImportSignature") {
            saveImportError = "This save hasn't changed since the last import. Save in FM first, or use Re-import anyway."
            return
        }
        saveImport = (0, "Starting…")
        saveImportError = nil
        let names = saveNames
        Task.detached(priority: .userInitiated) {
            let started = Date()
            do {
                let s = try SaveImporter.importSave(url, roster: everything) { p, m in
                    Task { @MainActor in if self.saveImport != nil { self.saveImport = (p, m) } }
                }
                if everything {
                    let offsets = try Store.loadScanOffsets()
                    let file = try SaveRoster.export(Data(contentsOf: SaveImporter.rosterURL), stats: s, names: names, offsets: offsets)
                    try JSONEncoder().encode(file).write(to: ScoutFiles.export, options: .atomic)
                    try? FileManager.default.removeItem(at: SaveImporter.rosterURL)
                }
                Perf.log(everything ? "import everything from save" : "import save", since: started)
                await MainActor.run {
                    if let sig { UserDefaults.standard.set(sig, forKey: "lastImportSignature") }
                    self.saveStats = s
                    self.saveStatsChanged()
                    self.saveImport = nil
                    self.saveImportError = nil
                    if everything { self.reload() }
                }
            } catch {
                await MainActor.run {
                    self.saveImport = nil
                    self.saveImportError = error.localizedDescription
                }
            }
        }
    }
}
