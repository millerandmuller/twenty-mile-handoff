import Foundation

/// Pure time helpers. Mirrors web/src/core/time.ts.
public enum AlertTime {
    /// The ETA number the medic stated, e.g. "35 min" gives 35.
    public static func etaMinutes(from eta: String) -> Int? {
        guard let range = eta.range(of: #"\d+"#, options: .regularExpression) else { return nil }
        return Int(eta[range])
    }
}
