import Foundation

/// The note during one dictation session. On-device recognition starts a new transcript after a
/// pause, so each finished utterance is kept and the next one is appended to it.
public struct DictationText: Sendable {
    private var kept: String
    private var current = ""
    private var lastFinished = ""

    /// `existing` is the text that was in the note before dictation started.
    public init(after existing: String = "") {
        kept = existing
    }

    public var text: String { Self.join(kept, current) }

    /// `segment` is the recognizer's latest transcript of the utterance in progress.
    /// `utteranceEnded` marks the last transcript before the recognizer starts over.
    public mutating func update(_ segment: String, utteranceEnded: Bool, isFinal: Bool = false) {
        // The final result can repeat the utterance that has just been kept.
        if isFinal && segment == lastFinished { return }
        guard utteranceEnded else {
            // An empty transcript never erases words already heard.
            if !segment.isEmpty { current = segment }
            return
        }
        kept = Self.join(kept, segment.isEmpty ? current : segment)
        lastFinished = segment
        current = ""
    }

    private static func join(_ a: String, _ b: String) -> String {
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a.last?.isWhitespace == true ? a + b : a + " " + b
    }
}
