// ABOUTME: Finds folders to suggest in the Start Meeting menu, besides the saved ones.
// ABOUTME: They come from past meetings first, then from the prompt history Claude Code keeps.
import Foundation

enum RecentFolders {
    /// Claude Code's own file, in a format it doesn't document. Whatever can't be read in it is skipped.
    static let claudeHistory: URL = {
        let folder = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "~/.claude"
        return URL(fileURLWithPath: (folder as NSString).expandingTildeInPath).appendingPathComponent("history.jsonl")
    }()

    /// Folders of meetings, newest first, then those with the most Claude sessions in the last 30 days. Left out are saved
    /// folders, ones that are gone, and ones nobody has a meeting about: temporary, worktrees of Claude, home, the meetings.
    static func list(meetings: URL = Meeting.root, history: URL = claudeHistory, saved: [String],
                     home: URL = FileManager.default.homeDirectoryForCurrentUser,
                     temporary: [String] = ["/tmp", "/private/tmp", "/var/folders", "/private/var/folders"],
                     now: Date = Date(), limit: Int = 8) -> [URL] {
        var seen = Set((saved + [home.path, "/"]).map(resolved))
        let outside = (temporary + [meetings.path]).map(resolved)
        var found: [URL] = []

        func add(_ path: String) {
            let real = resolved(path)
            var isFolder: ObjCBool = false
            guard found.count < limit, !seen.contains(real), !real.contains("/.claude/worktrees/"),
                  !outside.contains(where: { real == $0 || real.hasPrefix($0 + "/") }),
                  FileManager.default.fileExists(atPath: real, isDirectory: &isFolder), isFolder.boolValue
            else { return }
            seen.insert(real)
            found.append(URL(fileURLWithPath: path, isDirectory: true))
        }

        let names = (try? FileManager.default.contentsOfDirectory(atPath: meetings.path)) ?? []
        for name in names.sorted(by: >) where found.count < limit {
            if let folder = folder(ofMeeting: meetings.appendingPathComponent(name)) { add(folder) }
        }
        if found.count < limit {
            for folder in claudeFolders(in: history, since: now.addingTimeInterval(-30 * 86400)) { add(folder) }
        }
        return found
    }

    /// The last part of each path, with the one before it where that alone could mean two folders.
    static func labels(_ folders: [URL], saved: [String]) -> [String] {
        let names = folders.map { $0.lastPathComponent.lowercased() } + saved.map { $0.lowercased() }
        return folders.map { folder in
            let name = folder.lastPathComponent
            guard names.filter({ $0 == name.lowercased() }).count > 1 else { return name }
            return "\(folder.deletingLastPathComponent().lastPathComponent)/\(name)"
        }
    }

    /// Where the session attached with `/otto` ran, else the folder the meeting was started with.
    private static func folder(ofMeeting meeting: URL) -> String? {
        struct Session: Decodable { var cwd: String }
        struct Info: Decodable {
            var codeDir: String?
            var session: Session?
        }
        guard let data = try? Data(contentsOf: meeting.appendingPathComponent("meeting.json")),
              let info = try? JSONDecoder().decode(Info.self, from: data) else { return nil }
        return info.session?.cwd ?? info.codeDir
    }

    /// The folders Claude was used in, most sessions first, then last used first.
    private static func claudeFolders(in history: URL, since: Date) -> [String] {
        struct Prompt: Decodable {
            var project: String
            var sessionId: String
            var timestamp: Double
        }
        guard let data = try? Data(contentsOf: history, options: .mappedIfSafe) else { return [] }
        let decoder = JSONDecoder()
        var sessions: [String: Set<String>] = [:]
        var order: [String] = []
        // Prompts are appended, so reading from the end can stop at the first old one.
        for line in data.split(separator: UInt8(ascii: "\n")).reversed() {
            guard let prompt = try? decoder.decode(Prompt.self, from: line) else { continue }
            if prompt.timestamp < since.timeIntervalSince1970 * 1000 { break }
            if sessions[prompt.project] == nil { order.append(prompt.project) }
            sessions[prompt.project, default: []].insert(prompt.sessionId)
        }
        return order.enumerated().sorted {
            let (a, b) = (sessions[$0.element]?.count ?? 0, sessions[$1.element]?.count ?? 0)
            return a == b ? $0.offset < $1.offset : a > b
        }.map(\.element)
    }

    private static func resolved(_ path: String) -> String {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath).resolvingSymlinksInPath().path
    }
}
