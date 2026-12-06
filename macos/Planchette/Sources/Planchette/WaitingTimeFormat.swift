import Foundation

/// How long a terminal has been waiting, as the sidebar writes it. Pure; shared with Linux.
extension WaitingTimeText {
    /// "42s" / "12m" / "1h 20m" / "3d" / "2w" — an age in the unit symbols the
    /// rows use everywhere: s, m, h, d, w. Two units at most, and the smaller one
    /// only while it carries something: "1h 20m" is worth the width, "2h 0m" is
    /// not. A negative interval (a clock that moved) reads as "0s", never as a
    /// count from the future.
    static func format(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval))
        let minutes = seconds / 60
        let hours = minutes / 60
        let days = hours / 24
        if seconds < 60 { return L10n.t(.secondsShort, seconds) }
        if minutes < 60 { return L10n.t(.minutesShort, minutes) }
        if hours < 24 { return with(L10n.t(.hoursShort, hours), minutes % 60, .minutesShort) }
        if days < 7 { return with(L10n.t(.daysShort, days), hours % 24, .hoursShort) }
        return with(L10n.t(.weeksShort, days / 7), days % 7, .daysShort)
    }

    /// Append the next unit down, unless it is zero — then the bigger one already
    /// says everything.
    private static func with(_ head: String, _ rest: Int, _ key: LKey) -> String {
        rest == 0 ? head : "\(head) \(L10n.t(key, rest))"
    }
}
