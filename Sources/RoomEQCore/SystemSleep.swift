// Decisions about the Mac's sleep. Pure, so they are unit-tested; the Core
// Audio side is in IdleSleep.swift (RoomEQ target).

import Foundation

public enum IdleSleepPolicy {
    /// macOS keeps the Mac awake while a process runs audio IO, even if it
    /// only plays silence. RoomEQ runs IO all the time while the correction
    /// is on, so it gives that up: an app that plays keeps the Mac awake by
    /// itself. A recording is different: the user asked for it, and with
    /// "skip silence" it may be waiting for an app that is not playing yet.
    public static func allowsIdleSleep(whileRecording isRecording: Bool) -> Bool { !isRecording }
}

/// Keeps the engine down while the Mac sleeps. The controller asks it at the
/// sleep and wake notifications and before every launch.
public struct SystemSleepGate: Equatable, Sendable {
    /// Between "will sleep" and "did wake": no session may start.
    public private(set) var isAsleep = false

    public init() {}

    /// The Mac is about to sleep. `isCorrecting`: a session is running or
    /// starting. True if the engine must be stopped now (it then waits for
    /// the wake).
    public mutating func willSleep(isCorrecting: Bool) -> Bool {
        isAsleep = true
        return isCorrecting
    }

    /// The Mac woke up. `isWaiting`: the correction was stopped by the sleep,
    /// or a launch was held during it. True if it must start now. Repeating
    /// it while awake does nothing.
    public mutating func didWake(isWaiting: Bool) -> Bool {
        guard isAsleep else { return false }
        isAsleep = false
        return isWaiting
    }
}
