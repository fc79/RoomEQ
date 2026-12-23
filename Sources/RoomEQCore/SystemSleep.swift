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
