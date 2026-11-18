import Foundation

/// Pure time helpers. Mirrors web/src/core/time.ts; vectors in shared/eta-tests.json.
public enum AlertTime {
    /// ETAs beyond this many minutes are treated as not stated.
    public static let maxEtaMinutes = 600

    private static func firstNumber(_ text: String, _ pattern: String) -> Int? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return Int(text[r])
    }

    /// The ETA the medic stated, in minutes: "35 min" 35, "1 hour 30 min" 90, "2 hours" 120.
    public static func etaMinutes(from eta: String) -> Int? {
        let text = eta.lowercased()
        let hours = firstNumber(text, #"\b([0-9]+)\s*(?:h|hr|hrs|hour|hours)\b"#)
        let mins = firstNumber(text, #"\b([0-9]+)\s*(?:m|min|mins|minute|minutes)\b"#)
        let total: Int?
        if hours != nil || mins != nil {
            total = (hours ?? 0) * 60 + (mins ?? 0)
        } else if text.range(of: #"[0-9]{7,}"#, options: .regularExpression) != nil {
            total = nil
        } else {
            total = firstNumber(text, #"([0-9]+)"#)
        }
        guard let total, (0...maxEtaMinutes).contains(total) else { return nil }
        return total
    }
}
