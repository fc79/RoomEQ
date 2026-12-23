import Testing
@testable import RoomEQCore

@Suite("Idle sleep policy")
struct IdleSleepPolicyTests {
    @Test func theMacMaySleepExceptWhileRecording() {
        #expect(IdleSleepPolicy.allowsIdleSleep(whileRecording: false))
        #expect(!IdleSleepPolicy.allowsIdleSleep(whileRecording: true))
    }
}

@Suite("System sleep gate")
struct SystemSleepGateTests {
    @Test func aRunningCorrectionStopsAndComesBack() {
        var gate = SystemSleepGate()
        let mustStop = gate.willSleep(isCorrecting: true)
        #expect(mustStop)
        #expect(gate.isAsleep)
        let mustStart = gate.didWake(isWaiting: true)
        #expect(mustStart)
        #expect(!gate.isAsleep)
    }

    /// Off, paused or failed: nothing to stop, nothing to start.
    @Test func anythingElseStaysAsItIs() {
        var gate = SystemSleepGate()
        let mustStop = gate.willSleep(isCorrecting: false)
        #expect(!mustStop)
        #expect(gate.isAsleep)  // launches are held all the same
        let mustStart = gate.didWake(isWaiting: false)
        #expect(!mustStart)
        #expect(!gate.isAsleep)
    }

    /// Paused when the Mac fell asleep, then the output changed during the
    /// sleep and a launch was held: it starts at the wake.
    @Test func aLaunchHeldDuringTheSleepStartsAtTheWake() {
        var gate = SystemSleepGate()
        let mustStop = gate.willSleep(isCorrecting: false)
        #expect(!mustStop)
        let mustStart = gate.didWake(isWaiting: true)
        #expect(mustStart)
    }

    /// The switch reports "awake" too, usually with the Mac awake already.
    @Test func aWakeWhileAwakeDoesNothing() {
        var gate = SystemSleepGate()
        let mustStartFirst = gate.didWake(isWaiting: true)
        #expect(!mustStartFirst)
        _ = gate.willSleep(isCorrecting: true)
        let mustStartSecond = gate.didWake(isWaiting: true)
        #expect(mustStartSecond)
        let mustStartThird = gate.didWake(isWaiting: true)
        #expect(!mustStartThird)
    }
}
