import Testing
@testable import RoomEQCore

@Suite("Idle sleep policy")
struct IdleSleepPolicyTests {
    @Test func theMacMaySleepExceptWhileRecording() {
        #expect(IdleSleepPolicy.allowsIdleSleep(whileRecording: false))
        #expect(!IdleSleepPolicy.allowsIdleSleep(whileRecording: true))
    }
}
