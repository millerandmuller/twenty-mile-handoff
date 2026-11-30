import Foundation

/// The ride as one line: from the first written time to the stated arrival. Pure, no clock of its own.
/// Only stored timestamps are placed; "now" is the only mark that is not stored.
/// Mirrors web/src/core/ride.ts; vectors in shared/ride-tests.json.
public enum RideLine {
    /// The alert or one update, with the three times the documents store.
    public struct Item: Equatable, Sendable {
        /// "Alert" or "Update 2".
        public let item: String
        public let writtenAt: Date
        /// Server time; nil while the write is still queued on the phone.
        public let receivedAt: Date?
        public let acknowledgedAt: Date?
        public init(item: String, writtenAt: Date, receivedAt: Date?, acknowledgedAt: Date?) {
            self.item = item
            self.writtenAt = writtenAt
            self.receivedAt = receivedAt
            self.acknowledgedAt = acknowledgedAt
        }
    }

    public enum Kind: String, Sendable { case written, received, acknowledged }

    public struct Mark: Equatable, Sendable {
        public let item: String
        public let kind: Kind
        public let at: Date
        /// 0 at the first written time, 1 at the end of the line.
        public let pos: Double
    }

    /// What happened between writing and the server receiving it, per item.
    public struct Stretch: Equatable, Sendable {
        public let item: String
        /// "not sent for 12 min", "sent at once" or "not sent yet". Never a claim about coverage.
        public let label: String
        public let minutes: Int
        public let from: Double
        public let to: Double
        /// True when there is a stretch to draw (hatched); false for "sent at once".
        public let hatched: Bool
    }

    public struct Ride: Equatable, Sendable {
        public let start: Date
        public let end: Date
        public let arrival: Date?
        public let marks: [Mark]
        public let stretches: [Stretch]
        /// Position of now, while now lies on the line and an arrival is stated; else nil.
        public let now: Double?

        public func position(of date: Date) -> Double {
            let span = end.timeIntervalSince(start)
            return span > 0 ? min(1, max(0, date.timeIntervalSince(start) / span)) : 0
        }
    }

    /// Below this, written and received count as one moment: "sent at once".
    static let atOnce: TimeInterval = 60

    public static func label(writtenAt: Date, receivedAt: Date?) -> (label: String, minutes: Int, hatched: Bool) {
        guard let receivedAt else { return ("not sent yet", 0, true) }
        let seconds = receivedAt.timeIntervalSince(writtenAt)
        if seconds < atOnce { return ("sent at once", 0, false) }
        // Same rounding as Math.round on the web for these non-negative values.
        let minutes = Int((seconds / 60).rounded(.toNearestOrAwayFromZero))
        return ("not sent for \(minutes) min", minutes, true)
    }

    /// Nil when there is nothing to draw.
    public static func ride(_ items: [Item], arrival: Date?, now: Date) -> Ride? {
        guard let first = items.first else { return nil }
        let start = first.writtenAt
        let stored = items.flatMap { [$0.writtenAt, $0.receivedAt, $0.acknowledgedAt].compactMap { $0 } }
        let latest = stored.max() ?? start
        // A queued item's stretch runs to now, so the line must reach now as well.
        let queued = items.contains { $0.receivedAt == nil }
        var end = max(latest, arrival ?? latest, queued ? now : latest)
        // Everything at one moment and no arrival: a one-minute line.
        if end.timeIntervalSince(start) < atOnce { end = start.addingTimeInterval(atOnce) }
        let span = end.timeIntervalSince(start)
        func pos(_ d: Date) -> Double { min(1, max(0, d.timeIntervalSince(start) / span)) }

        var marks: [Mark] = []
        var stretches: [Stretch] = []
        for i in items {
            marks.append(Mark(item: i.item, kind: .written, at: i.writtenAt, pos: pos(i.writtenAt)))
            if let r = i.receivedAt { marks.append(Mark(item: i.item, kind: .received, at: r, pos: pos(r))) }
            if let a = i.acknowledgedAt { marks.append(Mark(item: i.item, kind: .acknowledged, at: a, pos: pos(a))) }
            let s = label(writtenAt: i.writtenAt, receivedAt: i.receivedAt)
            stretches.append(Stretch(item: i.item, label: s.label, minutes: s.minutes,
                                     from: pos(i.writtenAt), to: pos(i.receivedAt ?? now), hatched: s.hatched))
        }
        let nowPos: Double? = arrival != nil && now >= start && now <= end ? pos(now) : nil
        return Ride(start: start, end: end, arrival: arrival, marks: marks, stretches: stretches, now: nowPos)
    }
}
