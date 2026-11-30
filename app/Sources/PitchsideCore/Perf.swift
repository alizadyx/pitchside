import Foundation

/// Simple timing log: how long scans, imports and rebuilds take, in ~/Library/Application Support/Pitchside/perf.log
/// (newest last, trimmed to the last 400 lines).
public enum Perf {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var lines: [String] = []

    @discardableResult
    public static func measure<T>(_ label: String, _ work: () throws -> T) rethrows -> T {
        let t = Date()
        let out = try work()
        log(label, since: t)
        return out
    }

    public static func log(_ label: String, since start: Date, detail: String = "") {
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        let stamp = ISO8601DateFormatter().string(from: Date())
        lock.lock()
        lines.append("\(stamp)  \(String(ms).padding(toLength: 6, withPad: " ", startingAt: 0)) ms  \(label)\(detail.isEmpty ? "" : "  " + detail)")
        if lines.count > 400 { lines.removeFirst(lines.count - 400) }
        let text = lines.joined(separator: "\n") + "\n"
        lock.unlock()
        try? FileManager.default.createDirectory(at: ScoutFiles.dir, withIntermediateDirectories: true)
        try? text.write(to: ScoutFiles.dir.appendingPathComponent("perf.log"), atomically: true, encoding: .utf8)
    }
}
