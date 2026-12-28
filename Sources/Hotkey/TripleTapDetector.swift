import Cocoa

/// Counts presses of a modifier key and says when three of them make a triple tap.
struct TripleTapDetector {
    private static let window: TimeInterval = 0.5

    /// Presses closer together than this are one tap. A keyboard shared through Universal Control delivers
    /// each tap as three presses with the same timestamp and no release, so presses can't be told apart by
    /// waiting for the key to come up. Nobody taps this fast.
    private static let minimumInterval: TimeInterval = 0.05

    private var presses: [String: [TimeInterval]] = [:]
    private var lastPress: [String: TimeInterval] = [:]
    private var held: (key: UInt16, name: String, time: TimeInterval, duplicates: Int)?
    private var lastTap: TimeInterval?

    mutating func interrupt() {
        self = TripleTapDetector()
    }

    /// Only commit ordinary taps on key-up. A typed character, mouse chord
    /// or second modifier cancels the entire sequence, including the third tap.
    mutating func flagsChanged(key: UInt16, flags: NSEvent.ModifierFlags, time: TimeInterval,
                               lastKeyDown: TimeInterval? = nil) -> String? {
        let flags = flags.intersection([.option, .shift, .command, .control, .function])
        if let lastKeyDown, let since = held?.time ?? lastTap, lastKeyDown >= since { interrupt() }
        if flags.isEmpty {
            guard let tap = held, tap.key == key else { interrupt(); return nil }
            held = nil
            guard time - tap.time < Self.window else { interrupt(); return nil }
            lastTap = time
            return registerPress(of: tap.name, at: tap.time) ? tap.name : nil
        }
        guard flags.rawValue.nonzeroBitCount == 1,
              let name = ModifierKeyDetection.modifierName(for: key, flags: flags) else {
            interrupt()
            return nil
        }
        if let tap = held, tap.key == key, time - tap.time < Self.minimumInterval {
            held?.duplicates += 1
            // Universal Control can report three identical downs with no up.
            if tap.duplicates == 1 {
                lastTap = time
                return registerPress(of: name, at: tap.time) ? name : nil
            }
            return nil
        }
        if let tap = held, tap.duplicates < 2 || tap.key != key { interrupt() }
        held = (key, name, time, 0)
        return nil
    }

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
