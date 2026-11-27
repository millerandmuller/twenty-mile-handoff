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

    /// An alert without a stated ETA can be updated for this long after it was written.
    public static let updateWindowWithoutEtaMinutes = 120

    /// The arrival the card counts down to: the latest update that states an ETA, else the alert's own.
    public static func currentArrival(alertWrittenAt: Date, alertEta: Int?, updates: [(writtenAt: Date, etaMinutes: Int?)]) -> Date? {
        let anchor = updates.last { $0.etaMinutes != nil }.map { ($0.writtenAt, $0.etaMinutes) } ?? (alertWrittenAt, alertEta)
        guard let eta = anchor.1, (0...maxEtaMinutes).contains(eta) else { return nil }
        return anchor.0.addingTimeInterval(Double(eta) * 60)
    }

    /// "Update" is offered only while the stated arrival has not passed. Without any stated ETA, for
    /// updateWindowWithoutEtaMinutes after the alert was written. Vectors: shared/eta-tests.json.
    public static func canUpdate(alertWrittenAt: Date, alertEta: Int?, updates: [(writtenAt: Date, etaMinutes: Int?)], now: Date) -> Bool {
        let until = currentArrival(alertWrittenAt: alertWrittenAt, alertEta: alertEta, updates: updates)
            ?? alertWrittenAt.addingTimeInterval(Double(updateWindowWithoutEtaMinutes) * 60)
        return now < until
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
