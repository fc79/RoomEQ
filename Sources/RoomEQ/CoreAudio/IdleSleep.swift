// Tells Core Audio whether RoomEQ's audio IO keeps the Mac awake.
//
// coreaudiod holds one "PreventUserIdleSystemSleep" assertion per running IO
// context of a process (see `pmset -g assertions`), also when only silence
// goes through. kAudioHardwarePropertySleepingIsAllowed turns that off for
// the calling process only, on every device, and takes effect at once on IO
// that is already running. It does not affect other processes.

import CoreAudio
import Foundation
import RoomEQCore

enum IdleSleep {
    /// Serializes the writes, so the last one asked for wins; the HAL call
    /// can block, so the main thread never waits for it.
    private static let queue = DispatchQueue(label: "com.federicociapi.RoomEQ.idlesleep", qos: .userInitiated)
    /// Confined to `queue`.
    nonisolated(unsafe) private static var isRecording = false

    /// A recording started or ended.
    static func setRecording(_ recording: Bool) {
        queue.async {
            isRecording = recording
            write()
        }
    }

    /// Before each engine session: a new process starts with "not allowed".
    /// Repeated every time in case the audio service restarted meanwhile.
    /// Not from the main thread.
    static func apply() { queue.sync { write() } }

    private static func write() {
        let allowed = IdleSleepPolicy.allowsIdleSleep(whileRecording: isRecording)
        do {
            try AudioObject.write(
                AudioObjectID(kAudioObjectSystemObject), AudioObject.address(kAudioHardwarePropertySleepingIsAllowed),
                value: UInt32(allowed ? 1 : 0), "Impostazione dello stop automatico")
            Log.engine.info("Idle sleep during audio IO: \(allowed ? "allowed" : "not allowed", privacy: .public)")
        } catch {
            // Not fatal, but the previous setting stays: the Mac may not
            // sleep, or may sleep during a recording.
            Log.engine.error("Idle sleep setting failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
