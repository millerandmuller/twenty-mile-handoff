import Foundation

/// Which model wrote an alert, and the trace line of measured values under its badge.
/// Pure; mirrors web/src/core/trace.ts. Vectors: shared/trace-tests.json.
public enum ModelTrace {
    /// One model run for a draft: where it ran (as the SDK reported), how long it took, how many flags the check raised.
    public struct Step: Equatable, Sendable, Codable {
        public let source: String
        public let ms: Int
        public let flags: Int

        public init(source: String, ms: Int, flags: Int) {
            self.source = source
            self.ms = ms
            self.flags = flags
        }
    }

    /// The badge text, from the source the SDK reported: the on-device model depends on the platform.
    public static func modelLabel(source: String, platform: String) -> String {
        switch source {
        case "manual": "Typed by medic"
        case "in_cloud": "Cloud, Gemini"
        default: platform == "ios" ? "On device, Apple" : "On device, Gemini Nano"
        }
    }

    /// "On device 2.4 s, 2 flags. Cloud 1.1 s, 0 flags." Measured values only; empty without a model run.
    public static func text(_ steps: [Step]) -> String {
        steps.filter { $0.source != "manual" }.map { s in
            let seconds = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), Double(s.ms) / 1000)
            return "\(s.source == "in_cloud" ? "Cloud" : "On device") \(seconds) s, \(s.flags) \(s.flags == 1 ? "flag" : "flags")."
        }.joined(separator: " ")
    }

    /// The kind of a cloud error, from the SDK's error text on either platform: "quota" for HTTP 429,
    /// "refused" for 401 or 403 (App Check or the API refused this client), "failed" for anything else.
    public static func cloudErrorKind(_ text: String) -> String {
        func has(_ pattern: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        if has(#"\b429\b|resource[_ ]?exhausted|quota"#) { return "quota" }
        if has(#"\b40[13]\b|app check|unauthenticated|permission[_ ]denied"#) { return "refused" }
        return "failed"
    }
}
