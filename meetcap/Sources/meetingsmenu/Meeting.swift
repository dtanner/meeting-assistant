import Foundation

/// A finished meeting: a folder made by `meet start` that has a summary.
struct Meeting: Equatable {
    var folder: URL
    var title: String
    var start: Date

    var summary: URL { folder.appendingPathComponent("summary.md") }
    var notes: URL { folder.appendingPathComponent("notes.md") }

    /// Same folder as `meet`: `MEET_ROOT`, else `meetingsDir` in the config file, else `~/Meetings`.
    static var root: URL { root() }

    static func root(environment: [String: String] = ProcessInfo.processInfo.environment,
                     configFile: URL = StartMeeting.configFile) -> URL {
        if let path = environment["MEET_ROOT"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        struct Config: Decodable { var meetingsDir: String? }
        // `meet` refuses a path that isn't full, so this one shows the default rather than guess.
        if let data = try? Data(contentsOf: configFile), let dir = (try? JSONDecoder().decode(Config.self, from: data))?.meetingsDir,
           dir == "~" || dir.hasPrefix("~/") || dir.hasPrefix("/") {
            return URL(fileURLWithPath: (dir as NSString).expandingTildeInPath, isDirectory: true)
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

        struct Info: Decodable { var purpose: String?; var unnamed: Bool? }
        let decoded = try? JSONDecoder().decode(Info.self, from: info)
        var purpose = decoded?.purpose?.split(whereSeparator: \.isWhitespace).joined(separator: " ") ?? ""
        // Started from the menu, the purpose is only the folder's name, the same for all its meetings.
        if decoded?.unnamed == true, let heading = Meeting.heading(folder.appendingPathComponent("summary.md")) {
            purpose = heading
        }
        self.folder = folder
        self.start = start
        title = purpose.isEmpty ? match.6.replacingOccurrences(of: "-", with: " ") : purpose
    }

    /// The `# ` heading a summary starts with.
    private static func heading(_ file: URL) -> String? {
        guard let line = (try? String(contentsOf: file, encoding: .utf8))?.split(whereSeparator: \.isNewline).first,
              line.hasPrefix("# ") else { return nil }
        let text = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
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
