import Foundation

/// Condition, match sharpness and injuries, read by the native reader.
public enum Fitness {
    public enum Level: Sendable { case good, fair, warn, bad }

    /// FM shows condition as a heart; below about 80% the injury risk climbs, below 70% it's high.
    public static func conditionLevel(_ c: Int) -> Level { c >= 90 ? .good : c >= 80 ? .fair : c >= 70 ? .warn : .bad }
    /// Sharpness: under about 70% a player is rusty, under 50% clearly short of matches.
    public static func sharpnessLevel(_ s: Int) -> Level { s >= 85 ? .good : s >= 70 ? .fair : s >= 50 ? .warn : .bad }

    /// Days until the latest expected return, counted from the game date; nil when not injured.
    public static func daysOut(_ p: Person, today: String?) -> Int? {
        guard let back = p.injr, let t = today, back > t,
              let b = Ages.date(back), let n = Ages.date(t) else { return nil }
        return max(1, Int((b.timeIntervalSince(n) / 86_400).rounded()))
    }

    public static func isInjured(_ p: Person, today: String?) -> Bool { daysOut(p, today: today) != nil }

    /// Column keys that only native-reader scans can fill.
    public static let columnKeys: Set<String> = ["condition", "sharpness", "jadedness", "injury"]
}
