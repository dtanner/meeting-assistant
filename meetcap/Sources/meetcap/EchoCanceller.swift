// ABOUTME: Removes the call from the mic with WebRTC's echo canceller, using the tapped call audio as the reference.
// ABOUTME: Lines the two streams up by their capture times.
import CEchoCanceller
import Foundation

/// How the call playing on speakers is kept out of the mic lines.
enum EchoCancellation: String, Codable, CaseIterable {
    /// Voice processing in macOS.
    case apple
    /// WebRTC's canceller on the plain mic signal.
    case webrtc
    case off
}

/// Where a frame's first sample is in its stream, and when the hardware captured or played it, on the Mac's host clock.
struct CaptureTime: Sendable {
    let position: Int
    let seconds: Double
}

/// The last seconds of call audio, read back by time.
///
/// The mic and the tap run on clocks of their own, some tens of samples per million apart. Reading follows the capture
/// times by playing the call up to 0.5% faster or slower, so it neither falls behind the mic nor skips. The tap's times
/// do not show the drift of the speakers' own clock, which is small enough for the canceller to follow.
struct CallReference {
    private static let kept = 5 * sampleRate
    private static let rate = Double(sampleRate)

    /// The call without gaps: silence stands for the time when the tap delivered nothing.
    private var samples: [Float] = []
    /// Samples dropped from the front so far, so that `dropped` is the index of `samples[0]`.
    private var dropped = 0
    /// Index and time of the first sample of the latest frame.
    private var latest: CaptureTime?
    /// Position in the tap's own count that the next frame has when nothing is missing.
    private var expected = 0
    /// Index the next block starts at.
    private var next: Double?

    /// Time just after the last sample; nil before the first frame.
    var end: Double? { latest.map { $0.seconds + Double(dropped + samples.count - $0.position) / Self.rate } }

    mutating func add(_ new: [Float], at time: CaptureTime) {
        // A new tap starts counting from 0, and a paused one counts on at a later time. The mic may still have to read
        // what came before, so that is kept.
        if let end, time.position != expected || abs(time.seconds - end) > 0.05 {
            let gap = Int(((time.seconds - end) * Self.rate).rounded())
            if gap >= 0 {
                samples += [Float](repeating: 0, count: min(gap, Self.kept))
            } else {
                samples.removeLast(min(-gap, samples.count))
            }
        }
        latest = CaptureTime(position: dropped + samples.count, seconds: time.seconds)
        expected = time.position + new.count
        samples += new
        if samples.count > Self.kept + sampleRate {
            let excess = samples.count - Self.kept
            samples.removeFirst(excess)
            dropped += excess
        }
    }

    /// `count` samples from `seconds` on, with silence where there is no call audio.
    mutating func read(_ count: Int, from seconds: Double) -> [Float] {
        guard let latest else { return [Float](repeating: 0, count: count) }
        let target = Double(latest.position) + (seconds - latest.seconds) * Self.rate
        var position = next ?? target
        if abs(target - position) > 0.01 * Self.rate { position = target }
        let step = 1 + min(0.005, max(-0.005, (target - position) / Self.rate))
        let block = (0..<count).map { sample(at: position + Double($0) * step) }
        next = position + Double(count) * step
        return block
    }

    /// Cubic interpolation between the four samples around `position`.
    private func sample(at position: Double) -> Float {
        let whole = position.rounded(.down)
        let t = Float(position - whole)
        let i = Int(whole) - dropped
        func s(_ k: Int) -> Float { samples.indices.contains(i + k) ? samples[i + k] : 0 }
        let (a, b, c, d) = (s(-1), s(0), s(1), s(2))
        return b + 0.5 * t * (c - a + t * (2 * a - 5 * b + 4 * c - d + t * (3 * (b - c) + d - a)))
    }
}

/// WebRTC's canceller between the mic and its listener.
actor EchoCanceller {
    /// The canceller needs the call before its echo. The mic's and the tap's times are each a few milliseconds off, so
    /// the call is read this much ahead.
    static let lead = 0.05
    /// How long a mic frame waits for the call audio of the same moment.
    private static let maxWait = 0.3

    /// Frees the C object. Only the actor uses it.
    private final class Handle: @unchecked Sendable {
        let pointer: OpaquePointer
        init?() {
            guard let pointer = echo_canceller_create() else { return nil }
            self.pointer = pointer
        }
        deinit { echo_canceller_destroy(pointer) }
    }

    private let handle: Handle
    private var reference = CallReference()
    private var lastReference = ContinuousClock.now - .seconds(60)
    private var mic: [Float] = []
    /// Stream position after the last mic sample.
    private var micEnd = 0

    init() throws {
        guard let handle = Handle() else { throw MeetcapError("cannot start WebRTC's echo canceller") }
        self.handle = handle
    }

    /// Passes call audio through unchanged and keeps it as the reference.
    nonisolated func hearing(_ frames: AsyncStream<AudioFrame>) -> AsyncStream<AudioFrame> {
        mapped(frames) { frame in
            await self.add(frame)
            return frame
        }
    }

    /// Mic audio with the call removed.
    nonisolated func cleaning(_ frames: AsyncStream<AudioFrame>) -> AsyncStream<AudioFrame> {
        mapped(frames) { await self.clean($0) }
    }

    private nonisolated func mapped(
        _ frames: AsyncStream<AudioFrame>, _ transform: @escaping @Sendable (AudioFrame) async -> AudioFrame
    ) -> AsyncStream<AudioFrame> {
        let (out, continuation) = AsyncStream.makeStream(of: AudioFrame.self, bufferingPolicy: .unbounded)
        let task = Task {
            for await frame in frames { continuation.yield(await transform(frame)) }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return out
    }

    func add(_ frame: AudioFrame) {
        // The silence that closes an utterance after a detach was never played.
        guard let time = frame.time else { return }
        reference.add(frame.samples, at: time)
        lastReference = .now
    }

    func clean(_ frame: AudioFrame) async -> AudioFrame {
        guard let time = frame.time else {
            mic.removeAll()
            return frame
        }
        if time.position != micEnd { mic.removeAll() }
        micEnd = time.position + frame.samples.count
        mic += frame.samples
        let start = time.seconds - Double(mic.count - frame.samples.count) / Double(sampleRate) + Self.lead
        await waitForReference(until: start + Double(mic.count) / Double(sampleRate))

        let size = Int(ECHO_CANCELLER_BLOCK)
        var cleaned: [Float] = []
        var block = [Float](repeating: 0, count: size)
        while mic.count - cleaned.count >= size {
            let offset = cleaned.count
            let played = reference.read(size, from: start + Double(offset) / Double(sampleRate))
            mic.withUnsafeBufferPointer {
                echo_canceller_process(handle.pointer, played, $0.baseAddress! + offset, &block)
            }
            cleaned += block
        }
        mic.removeFirst(cleaned.count)
        return AudioFrame(samples: cleaned, arrival: frame.arrival)
    }

    /// Delay of the echo behind the call audio, in milliseconds; nil when there was no call audio.
    var delay: Int? {
        reference.end == nil ? nil : Int(echo_canceller_delay_ms(handle.pointer)) - Int(Self.lead * 1000)
    }

    /// The tap delivers nothing while the call app plays nothing, so this waits only while call audio is coming in.
    private func waitForReference(until end: Double) async {
        let started = ContinuousClock.now
        while let have = reference.end, have < end, ContinuousClock.now - lastReference < .seconds(Self.maxWait),
            ContinuousClock.now - started < .seconds(Self.maxWait), !Task.isCancelled
        {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
