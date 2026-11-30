import Foundation

/// Counts presses of a modifier key and says when three of them make a triple tap.
struct TripleTapDetector {
    private static let window: TimeInterval = 0.5

    /// Presses closer together than this are one tap. A keyboard shared through Universal Control delivers
    /// each tap as three presses with the same timestamp and no release, so presses can't be told apart by
    /// waiting for the key to come up. Nobody taps this fast.
    private static let minimumInterval: TimeInterval = 0.05

    private var presses: [String: [TimeInterval]] = [:]
    private var lastPress: [String: TimeInterval] = [:]

    /// `time` is the event's own timestamp, so that a busy main thread doesn't change the gaps.
    mutating func registerPress(of modifier: String, at time: TimeInterval) -> Bool {
        if let last = lastPress[modifier], time - last < Self.minimumInterval { return false }
        lastPress[modifier] = time

        let recent = (presses[modifier] ?? []).filter { time - $0 < Self.window } + [time]
        let isTripleTap = recent.count >= 3
        presses[modifier] = isTripleTap ? [] : recent
        return isTripleTap
    }
}
