// ABOUTME: Tests the WebRTC echo canceller on synthetic call audio, with delays, clock drift and gaps.
// ABOUTME: Frames are fed the way capture delivers them: 100 ms from the mic, 10 ms from the tap.
import Foundation
import Testing

@testable import meetcap

private let rate = Double(sampleRate)

/// Runs long computations on a thread of their own. On the threads that Swift's tasks share, they would hold up the
/// timers of tests that wait for a moment.
private func aside<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { continuation in
        Thread.detachNewThread { continuation.resume(returning: work()) }
    }
}

/// Noise in bursts of about a syllable, the same for the same seed.
private func speech(seconds: Double, seed: UInt64) -> [Float] {
    var state = seed
    var low: Float = 0
    return (0..<Int(seconds * rate)).map { i in
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        let white = Float(state >> 40) / Float(1 << 23) - 1
        low += 0.4 * (white - low)
        let envelope = max(0, sin(Float(i) / Float(rate) * 2 * .pi * 1.7 + Float(seed)))
        return 0.4 * low * envelope
    }
}

private func level(_ samples: ArraySlice<Float>) -> Float {
    10 * log10(samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count) + 1e-12)
}

/// What the mic hears of `call`: quieter, `delay` seconds later, with one reflection.
private func echo(of call: [Float], delay: Double) -> [Float] {
    call.indices.map { i in
        func heard(_ after: Double) -> Float {
            let at = i - Int(after * rate)
            return at >= 0 ? call[at] : 0
        }
        return 0.5 * heard(delay) + 0.2 * heard(delay + 0.013)
    }
}

/// Runs both streams through a canceller in real order.
private func cancel(call: [Float], mic: [Float]) async throws -> (out: [Float], delay: Int?) {
    let canceller = try EchoCanceller()
    var out: [Float] = []
    var fed = 0
    for start in stride(from: 0, to: mic.count - 1600, by: 1600) {
        let micTime = 100 + Double(start) / rate
        // The call is read ahead of the mic, so it has to have arrived further.
        while fed + 160 <= call.count, 100 + Double(fed) / rate < micTime + 0.2 {
            await canceller.add(AudioFrame(
                samples: Array(call[fed..<fed + 160]), arrival: Date(),
                time: CaptureTime(position: fed, seconds: 100 + Double(fed) / rate)))
            fed += 160
        }
        let frame = AudioFrame(
            samples: Array(mic[start..<start + 1600]), arrival: Date(), time: CaptureTime(position: start, seconds: micTime))
        out += await canceller.clean(frame).samples
        // A call into an actor nobody else uses does not pause, so without this the loop would keep its thread.
        await Task.yield()
    }
    return (out, await canceller.delay)
}

@Test(arguments: [0.005, 0.15, 0.35, 0.45, 0.6, 0.8])
func removesTheCallAtAnyDelay(delay: Double) async throws {
    let (call, mic) = await aside {
        let call = speech(seconds: 12, seed: 1)
        return (call, echo(of: call, delay: delay))
    }
    let result = try await cancel(call: call, mic: mic)
    let tail = 6 * sampleRate..<11 * sampleRate
    let removed = await aside { level(mic[tail]) - level(result.out[tail]) }
    #expect(removed > 20)
    #expect(abs(Double(try #require(result.delay)) - delay * 1000) < 30)
}

/// The call's clock runs `drift` faster than the mic's for 2 minutes. Each sample's value is its own stream position.
@Test(arguments: [-200e-6, 200e-6])
func followsClockDriftWithoutJumps(drift: Double) async {
    let callRate = rate * (1 + drift)
    // The largest distance from where the call's clock is, and the largest step between blocks beyond one sample.
    let (offset, jump) = await aside {
        var reference = CallReference()
        var fed = 0
        var last: Float?
        var worst = (offset: 0.0, jump: Float(0))
        for block in 0..<12_000 {
            let seconds = Double(block) * 0.01
            while Double(fed) / callRate < seconds + 0.1 {
                reference.add((fed..<fed + 160).map { Float($0) }, at: CaptureTime(position: fed, seconds: Double(fed) / callRate))
                fed += 160
            }
            let read = reference.read(160, from: seconds)
            guard block > 0 else { continue }
            worst.offset = max(worst.offset, abs(Double(read[0]) - seconds * callRate))
            if let last { worst.jump = max(worst.jump, abs(read[0] - last - 1)) }
            last = read[159]
        }
        return worst
    }
    #expect(offset < 5)
    #expect(jump < 0.2)
}

@Test func keepsTheUsersVoice() async throws {
    let (call, voice, mic) = await aside {
        let call = speech(seconds: 12, seed: 3)
        let voice = speech(seconds: 12, seed: 4).enumerated().map { $0.offset < 6 * sampleRate ? 0 : $0.element }
        return (call, voice, zip(echo(of: call, delay: 0.15), voice).map { $0 + $1 })
    }
    let out = try await cancel(call: call, mic: mic).out
    let tail = 6 * sampleRate..<11 * sampleRate
    #expect(abs(level(out[tail]) - level(voice[tail])) < 6)
}

@Test func leavesTheMicAloneWithoutACall() async throws {
    let voice = await aside { speech(seconds: 4, seed: 5) }
    let out = try await cancel(call: [], mic: voice).out
    let tail = sampleRate..<3 * sampleRate
    #expect(abs(level(out[tail]) - level(voice[tail])) < 1)
}

@Test func passesFramesWithoutACaptureTimeThrough() async throws {
    let silence = [Float](repeating: 0, count: 3 * sampleRate)
    let out = try await EchoCanceller().clean(AudioFrame(samples: silence, arrival: Date()))
    #expect(out.samples == silence)
}

@Test func readsCallAudioByTimeAcrossAGap() {
    var reference = CallReference()
    let ramp = (0..<1600).map { Float($0) }
    reference.add(ramp, at: CaptureTime(position: 0, seconds: 10))
    #expect(reference.read(4, from: 10 + 100 / rate).map { $0.rounded() } == [100, 101, 102, 103])
    // The tap paused for 2 s and counted on.
    reference.add(ramp, at: CaptureTime(position: 1600, seconds: 12.1))
    #expect(reference.read(4, from: 12.1 + 50 / rate).map { $0.rounded() } == [50, 51, 52, 53])
    #expect(reference.read(4, from: 11) == [0, 0, 0, 0])
    // A pause longer than what is kept.
    reference.add(ramp, at: CaptureTime(position: 3200, seconds: 60))
    #expect(reference.read(2, from: 60 + 7 / rate).map { $0.rounded() } == [7, 8])
}

/// A mic frame may wait for the call audio of its moment while the tap is replaced.
@Test(arguments: [0.15, 0.05])
func keepsTheCallFromBeforeANewTap(after: Double) {
    var reference = CallReference()
    let ramp = (0..<1600).map { Float($0) }
    reference.add(ramp, at: CaptureTime(position: 0, seconds: 10))
    reference.add(ramp, at: CaptureTime(position: 0, seconds: 10 + after))
    #expect(reference.read(4, from: 10 + 100 / rate).map { $0.rounded() } == [100, 101, 102, 103])
    #expect(reference.read(4, from: 10 + after + 500 / rate).map { $0.rounded() } == [500, 501, 502, 503])
    #expect(abs((reference.end ?? 0) - (10.1 + after)) < 0.001)
}
