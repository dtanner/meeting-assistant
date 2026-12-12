import Foundation

/// Which stream a line comes from; only mic lines are checked for bleed.
enum LineSource {
    case mic, call, file
}

struct WrittenLine: Sendable {
    let source: LineSource
    let start: Date
    let end: Date
    let text: String
}

/// Receives finished lines from every pipeline and writes them, dropping mic lines that are call audio picked
/// up by the mic (speakers instead of headphones).
///
/// A mic line is bleed when most of its words are in call lines spoken at the same time. The two pipelines hear
/// the same audio and finish within about a second of each other in either order, so while call audio is active
/// a mic line waits up to `hold` for its call twin. With headphones there is no twin and, unless the call is
/// talking at the same moment, no wait.
actor TranscriptSink {
    private struct CallLine {
        let start: Date
        let end: Date
        let words: Set<String>
    }

    private struct PendingLine {
        let id: Int
        let start: Date
        let end: Date
        let speaker: String
        let text: String
    }

    private let writer: TranscriptWriter
    private let dropBleed: Bool
    private let hold: Duration = .milliseconds(1200)
    /// Fraction of a mic line's words that must appear in overlapping call lines for it to count as bleed.
    private let overlapThreshold = 0.6
    /// Slack when comparing utterance times from the two pipelines.
    private let window: TimeInterval = 2

    private var recentCall: [CallLine] = []
    private var lastCallVoice = Date.distantPast
    private var pending: [PendingLine] = []
    private var nextID = 0

    /// Gets every line after it is in the transcript, in order.
    private let onLine: (@Sendable (WrittenLine) -> Void)?

    init(writer: TranscriptWriter, dropBleed: Bool, onLine: (@Sendable (WrittenLine) -> Void)? = nil) {
        self.onLine = onLine
        self.writer = writer
        self.dropBleed = dropBleed
    }

    /// Called by the call pipeline for each voiced VAD chunk.
    func callVoiced(at time: Date) {
        lastCallVoice = time
    }

    func line(source: LineSource, start: Date, end: Date, speaker: String, text: String) throws {
        switch source {
        case .file:
            try write(.file, start, end, speaker, text)
        case .call:
            try write(.call, start, end, speaker, text)
            guard dropBleed else { return }
            recentCall.append(CallLine(start: start, end: end, words: words(text)))
            recentCall.removeAll { $0.end < Date().addingTimeInterval(-60) }
            for line in pending where isBleed(start: line.start, end: line.end, text: line.text) {
                pending.removeAll { $0.id == line.id }
                reportDrop(line.speaker, line.text)
            }
        case .mic:
            guard dropBleed else { return try write(.mic, start, end, speaker, text) }
            if isBleed(start: start, end: end, text: text) { return reportDrop(speaker, text) }
            // Call audio active during this utterance: its twin may still be on the way.
            guard lastCallVoice >= start.addingTimeInterval(-window) else {
                return try write(.mic, start, end, speaker, text)
            }
            let id = nextID
            nextID += 1
            pending.append(PendingLine(id: id, start: start, end: end, speaker: speaker, text: text))
            Task {
                try? await Task.sleep(for: hold)
                do { try release(id) } catch { report("transcript write failed: \(error)") }
            }
        }
    }

    /// Writes mic lines still waiting (shutdown).
    func flush() throws {
        for line in pending { try write(.mic, line.start, line.end, line.speaker, line.text) }
        pending.removeAll()
    }

    private func release(_ id: Int) throws {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        let line = pending.remove(at: index)
        try write(.mic, line.start, line.end, line.speaker, line.text)
    }

    private func write(_ source: LineSource, _ start: Date, _ end: Date, _ speaker: String, _ text: String) throws {
        try writer.write(time: start, speaker: speaker, text: text)
        onLine?(WrittenLine(source: source, start: start, end: end, text: text))
    }

    private func isBleed(start: Date, end: Date, text: String) -> Bool {
        let mine = words(text)
        guard !mine.isEmpty else { return false }
        let overlapping = recentCall.filter {
            $0.start <= end.addingTimeInterval(window) && $0.end >= start.addingTimeInterval(-window)
        }
        let heard = overlapping.reduce(into: Set<String>()) { $0.formUnion($1.words) }
        return Double(mine.intersection(heard).count) / Double(mine.count) >= overlapThreshold
    }

    private func reportDrop(_ speaker: String, _ text: String) {
        report("  (\(speaker): dropped as call bleed: \(text))")
    }
}

private func words(_ text: String) -> Set<String> {
    Set(text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init))
}
