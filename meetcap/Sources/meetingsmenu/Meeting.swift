import Foundation

/// A finished meeting: a folder made by `meet start` that has a summary.
struct Meeting: Equatable {
    var folder: URL
    var title: String
    var start: Date

    var summary: URL { folder.appendingPathComponent("summary.md") }
    var notes: URL { folder.appendingPathComponent("notes.md") }

    /// Same folder as `meet`, `MEET_ROOT` included.
    static var root: URL {
        if let path = ProcessInfo.processInfo.environment["MEET_ROOT"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Meetings", isDirectory: true)
    }

    /// Nil for anything without a `meeting.json` (a folder `meet` didn't make), a dated name and a summary.
    init?(folder: URL, calendar: Calendar = .current) {
        // YYYY-MM-DD-HHMM-<slug>
        guard let match = folder.lastPathComponent.wholeMatch(of: /(\d{4})-(\d\d)-(\d\d)-(\d\d)(\d\d)-(.+)/),
              let info = try? Data(contentsOf: folder.appendingPathComponent("meeting.json")),
              Meeting.hasText(folder.appendingPathComponent("summary.md"))
        else { return nil }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = DateComponents(year: Int(match.1), month: Int(match.2), day: Int(match.3), hour: Int(match.4), minute: Int(match.5))
        guard let start = gregorian.date(from: parts) else { return nil }

        struct Info: Decodable { var purpose: String? }
        let purpose = (try? JSONDecoder().decode(Info.self, from: info))?.purpose?
            .split(whereSeparator: \.isWhitespace).joined(separator: " ") ?? ""
        self.folder = folder
        self.start = start
        title = purpose.isEmpty ? match.6.replacingOccurrences(of: "-", with: " ") : purpose
    }

    static func hasText(_ file: URL) -> Bool {
        ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int ?? 0) > 0
    }

    /// Newest first.
    static func recent(in root: URL = root, limit: Int) -> [Meeting] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        // The names start with the date, so only as many folders are opened as the limit needs.
        return Array(names.sorted(by: >).lazy
            .compactMap { Meeting(folder: root.appendingPathComponent($0, isDirectory: true)) }
            .prefix(limit))
    }
}
