import Testing
@testable import RoomEQCore

@Suite("Split health monitor")
struct SplitHealthMonitorTests {
    /// Feeds `polls` polls of 100 ms with the given per-poll increments.
    private func run(
        _ monitor: inout SplitHealthMonitor, polls: Int, capture: UInt64, output: UInt64, bad: UInt64 = 0,
        start: (UInt64, UInt64, UInt64) = (0, 0, 0)
    ) -> [SplitHealthMonitor.Problem?] {
        var (c, o, b) = start
        var results: [SplitHealthMonitor.Problem?] = []
        for _ in 0..<polls {
            c += capture; o += output; b += bad
            results.append(monitor.update(captureCycles: c, outputCycles: o, badOutputCycles: b, elapsed: 0.1))
        }
        return results
    }

    @Test func healthyRunNeverTrips() {
        var monitor = SplitHealthMonitor()
        #expect(run(&monitor, polls: 100, capture: 69, output: 69, bad: 1).allSatisfy { $0 == nil })
    }

    @Test func outputStalledWhileCaptureRuns() {
        var monitor = SplitHealthMonitor()
        _ = run(&monitor, polls: 3, capture: 69, output: 69)
        let results = run(&monitor, polls: 6, capture: 69, output: 0, start: (207, 207, 0))
        #expect(results.prefix(4).allSatisfy { $0 == nil })
        #expect(results.contains(.outputStalled))
    }

    @Test func captureStalledWhileOutputRuns() {
        var monitor = SplitHealthMonitor()
        let results = run(&monitor, polls: 7, capture: 0, output: 69)
        #expect(results.contains(.captureStalled))
    }

    @Test func bothStalledIsNotHidden() {
        var monitor = SplitHealthMonitor()
        let results = run(&monitor, polls: 12, capture: 0, output: 0)
        #expect(results.contains(.ioStalled))
    }

    @Test func persistentBadCyclesTrip() {
        var monitor = SplitHealthMonitor()
        let results = run(&monitor, polls: 7, capture: 69, output: 69, bad: 60)
        #expect(results.contains(.badCycles))
    }
}

@Suite("Drift monitor")
struct DriftMonitorTests {
    @Test func sameClockWithJitterDoesNotTrip() {
        var monitor = DriftMonitor(sampleRate: 44100, bufferFrames: 64)
        for second in 1...120 {
            let jitter = Double((second * 7) % 3) - 1  // -1, 0, +1 frames
            let tripped = monitor.add(meanNeed: 190 + jitter, at: Double(second))
            #expect(!tripped)
        }
        #expect(abs(monitor.trendPPM ?? 99) < 1)
    }

    @Test func tenPPMDriftTrips() {
        var monitor = DriftMonitor(sampleRate: 44100, bufferFrames: 64)
        var tripped: Int?
        for second in 1...120 where tripped == nil {
            // 10 ppm of 44100 Hz = 0.441 frames per second.
            if monitor.add(meanNeed: 190 + 0.441 * Double(second), at: Double(second)) { tripped = second }
        }
        #expect(tripped != nil && tripped! >= 30 && tripped! <= 31)
    }

    @Test func smallStepDoesNotTripEvenWithASteepShortTrend() {
        // Seen on hardware: -2 frames after ~30 s gave a -7 ppm slope.
        var monitor = DriftMonitor(sampleRate: 44100, bufferFrames: 64)
        for second in 1...120 {
            let tripped = monitor.add(meanNeed: second < 25 ? 190 : 187.5, at: Double(second))
            #expect(!tripped)
        }
    }

    @Test func fastRampBeyondABufferTripsBeforeTheTrendWindow() {
        // 150 ppm: 6.6 frames/s, below the step threshold (8.8), so it is
        // drift; the mean passes one buffer (64) in about 10 s.
        var monitor = DriftMonitor(sampleRate: 44100, bufferFrames: 64)
        var tripped: Int?
        for second in 1...30 where tripped == nil {
            if monitor.add(meanNeed: 190 + 6.615 * Double(second), at: Double(second)) { tripped = second }
        }
        #expect(tripped != nil && tripped! <= 12)
        #expect(monitor.absorbedSteps == 0)
    }

    /// Replays the stop seen on hardware: flat for ~40 minutes, then +35
    /// frames after an IO overload. It must not trip at any point while the
    /// step crosses the whole window.
    @Test func stepAfterAnOverloadNeverTrips() {
        var monitor = DriftMonitor(sampleRate: 44100, bufferFrames: 64)
        for second in 1...2700 {
            let need: Double = second < 2379 ? 164 : 199
            let tripped = monitor.add(meanNeed: need, at: Double(second))
            #expect(!tripped, "tripped at \(second) s")
            if tripped { break }
        }
        #expect(monitor.absorbedSteps == 1)
        #expect(monitor.lastStep == 35)
        #expect(abs(monitor.lagChange ?? 99) < 0.001)
    }

    @Test func stepSpreadOverTwoSamplesAndRepeatedStepsDoNotTrip() {
        // A step can fall across two one-second means; several steps in the
        // same direction minutes apart are still not a clock difference.
        var monitor = DriftMonitor(sampleRate: 44100, bufferFrames: 64)
        var need = 164.0
        for second in 1...900 {
            switch second {
            case 100, 101, 400, 401, 701: need += 17.5  // 35 over two samples, twice, then 17.5
            default: break
            }
            let tripped = monitor.add(meanNeed: need, at: Double(second))
            #expect(!tripped, "tripped at \(second) s")
            if tripped { break }
        }
        #expect(monitor.absorbedSteps == 5)
        #expect(monitor.absorbedOffset == 87.5)
    }

    @Test func realDriftStillTripsAcrossAStep() {
        // 10 ppm drift with a +35 step in the middle of the first window.
        var monitor = DriftMonitor(sampleRate: 44100, bufferFrames: 64)
        var tripped: Int?
        for second in 1...120 where tripped == nil {
            let need = 190 + 0.441 * Double(second) + (second >= 15 ? 35 : 0)
            if monitor.add(meanNeed: need, at: Double(second)) { tripped = second }
        }
        #expect(tripped != nil && tripped! >= 30 && tripped! <= 31)
        #expect(monitor.absorbedSteps == 1)
    }

    @Test func veryFastDriftTripsAsAddingUpSteps() {
        // 400 ppm at 44.1 kHz: 17.64 frames/s, above the step threshold at
        // every sample; 8 jumps (141 frames) pass two buffers (128).
        var monitor = DriftMonitor(sampleRate: 44100, bufferFrames: 64)
        var tripped: Int?
        for second in 1...30 where tripped == nil {
            if monitor.add(meanNeed: 190 + 17.64 * Double(second), at: Double(second)) { tripped = second }
        }
        #expect(tripped == 9)
    }

    @Test func blockStaircaseOfARealClockDifferenceTrips() {
        // Very regular callbacks: 10 ppm shows up as one-block jumps every
        // ~145 s instead of a ramp. The second stair stops it.
        var monitor = DriftMonitor(sampleRate: 44100, bufferFrames: 64)
        var tripped: Int?
        for second in 1...1000 where tripped == nil {
            let need = 164 + 64 * Double(second / 145)
            if monitor.add(meanNeed: need, at: Double(second)) { tripped = second }
        }
        #expect(tripped == 290)
    }

    @Test func unevenSplitStepLeavesAHarmlessRemainder() {
        // 35 = 28 + 7: the 7 stays in the samples (below the threshold) and
        // is too small to count as a trend.
        var monitor = DriftMonitor(sampleRate: 44100, bufferFrames: 64)
        for second in 1...400 {
            let need: Double = second < 200 ? 164 : (second == 200 ? 192 : 199)
            let tripped = monitor.add(meanNeed: need, at: Double(second))
            #expect(!tripped, "tripped at \(second) s")
            if tripped { break }
        }
        #expect(monitor.absorbedSteps == 1)
        #expect(abs((monitor.lagChange ?? 0) - 7) < 0.001)
    }

    @Test func stepsInOppositeDirectionsDoNotCountAsARun() {
        var monitor = DriftMonitor(sampleRate: 44100, bufferFrames: 64)
        let needs: [Double] = [164, 164, 199, 164, 199, 164, 164]
        for (index, need) in needs.enumerated() {
            let tripped = monitor.add(meanNeed: need, at: Double(index + 1))
            #expect(!tripped)
        }
    }

    @Test func stepThresholdFollowsTheRateAndTheInterval() {
        let low = DriftMonitor(sampleRate: 44100, bufferFrames: 64)
        let high = DriftMonitor(sampleRate: 384000, bufferFrames: 64)
        #expect(abs(low.stepThreshold(overSeconds: 1) - 8.82) < 1e-9)
        #expect(abs(low.stepThreshold(overSeconds: 0.5) - 8) < 1e-9)  // floor
        #expect(abs(high.stepThreshold(overSeconds: 1) - 76.8) < 1e-9)
        #expect(abs(low.stepThreshold(overSeconds: 2) - 17.64) < 1e-9)
    }
}

@Suite("Warm-up and delay adaptation")
struct WarmupAndAdaptationTests {
    @Test func statistics() throws {
        let stats = try #require(WarmupAnalysis.statistics([5, 1, 9, 3, 7]))
        #expect(stats.min == 1 && stats.median == 5 && stats.max == 9)
        #expect(WarmupAnalysis.statistics([]) == nil)
    }

    @Test func windowWithStallOrGlitchIsRejected() {
        var before = SplitLinkStatus()
        before.captureCycles = 100
        before.outputCycles = 100
        var clean = before
        clean.captureCycles = 434
        clean.outputCycles = 434
        #expect(WarmupAnalysis.windowIsClean(before: before, after: clean, expectedCycles: 344))

        var stalled = clean
        stalled.captureCycles = 150  // capture stalled during the window
        #expect(!WarmupAnalysis.windowIsClean(before: before, after: stalled, expectedCycles: 344))

        var glitch = clean
        glitch.discontinuities = 1
        #expect(!WarmupAnalysis.windowIsClean(before: before, after: glitch, expectedCycles: 344))

        var overload = clean
        overload.captureOverloads = 1
        #expect(!WarmupAnalysis.windowIsClean(before: before, after: overload, expectedCycles: 344))
    }

    @Test func adaptationGrowsByOneBlockThenFails() {
        var adaptation = DelayAdaptation(maximumIncreases: 2)
        let actions = [
            adaptation.evaluate(newUnderruns: 0, currentDelay: 220, block: 64, maximum: 1000),
            adaptation.evaluate(newUnderruns: 3, currentDelay: 220, block: 64, maximum: 1000),
            adaptation.evaluate(newUnderruns: 1, currentDelay: 284, block: 64, maximum: 1000),
            adaptation.evaluate(newUnderruns: 1, currentDelay: 348, block: 64, maximum: 1000),
        ]
        #expect(actions == [.none, .increase(to: 284), .increase(to: 348), .fail])
    }

    @Test func adaptationFailsWhenNoRoomIsLeft() {
        var adaptation = DelayAdaptation(maximumIncreases: 4)
        let action = adaptation.evaluate(newUnderruns: 1, currentDelay: 990, block: 64, maximum: 1000)
        #expect(action == .fail)
    }
}
