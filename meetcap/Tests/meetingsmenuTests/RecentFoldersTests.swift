// ABOUTME: Tests for the recent folders suggested in the Start Meeting menu.
// ABOUTME: Each one builds its own meetings folder and Claude history in a temporary directory.
import Foundation
import Testing

@testable import meetingsmenu

/// A directory with a meetings folder, a Claude history file and a few folders to have meetings about.
private struct Disk {
    let base = URL(fileURLWithPath: "/private/tmp/recent-folders-\(UUID().uuidString)")
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var meetings: URL { base.appendingPathComponent("Meetings") }
    var history: URL { base.appendingPathComponent("history.jsonl") }

    init(folders: [String]) throws {
        for name in folders + ["Meetings"] {
            try FileManager.default.createDirectory(at: base.appendingPathComponent(name), withIntermediateDirectories: true)
        }
    }

    func path(_ name: String) -> String { base.appendingPathComponent(name).path }

    func meeting(_ name: String, _ info: [String: Any]) throws {
        let folder = meetings.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: info).write(to: folder.appendingPathComponent("meeting.json"))
    }

    /// One prompt per entry, oldest first.
    func claude(_ prompts: [(folder: String, session: String, daysAgo: Double)]) throws {
        let lines = try prompts.map { prompt in
            let time = (now.timeIntervalSince1970 - prompt.daysAgo * 86400) * 1000
            let entry: [String: Any] = ["project": path(prompt.folder), "sessionId": prompt.session, "timestamp": time, "display": "x"]
            return String(decoding: try JSONSerialization.data(withJSONObject: entry), as: UTF8.self)
        }
        try (lines.joined(separator: "\n") + "\nnot json\n").write(to: history, atomically: true, encoding: .utf8)
    }

    func recent(saved: [String] = [], limit: Int = 8, temporary: [String] = []) -> [String] {
        RecentFolders.list(meetings: meetings, history: history, saved: saved, home: base.appendingPathComponent("home"),
                           temporary: temporary, now: now, limit: limit).map { String($0.path.dropFirst(base.path.count + 1)) }
    }
}

@Test func recentFoldersOfMeetingsComeNewestFirst() throws {
    let disk = try Disk(folders: ["a", "b", "c"])
    defer { try? FileManager.default.removeItem(at: disk.base) }
    try disk.meeting("2026-12-10-0900-x", ["codeDir": disk.path("a")])
    try disk.meeting("2026-12-11-0900-x", ["codeDir": disk.path("b")])
    try disk.meeting("2026-12-12-0900-x", ["codeDir": disk.path("a")])
    try disk.meeting("2026-12-13-0900-x", ["purpose": "no folder"])
    // Where an attached session ran says more than the repo the meeting began in.
    try disk.meeting("2026-12-14-0900-x", ["codeDir": disk.path("b"), "session": ["id": "s", "cwd": disk.path("c")]])
    #expect(disk.recent() == ["c", "a", "b"])
    #expect(disk.recent(limit: 2) == ["c", "a"])
}

@Test func claudeHistoryFillsTheRestByNumberOfSessions() throws {
    let disk = try Disk(folders: ["met", "often", "once", "later", "old"])
    defer { try? FileManager.default.removeItem(at: disk.base) }
    try disk.meeting("2026-12-10-0900-x", ["codeDir": disk.path("met")])
    try disk.claude([("old", "o1", 40), ("old", "o2", 39), ("often", "1", 20), ("once", "2", 9), ("once", "2", 8), ("once", "2", 7),
                     ("often", "3", 5), ("met", "4", 4), ("later", "5", 1)])
    #expect(disk.recent() == ["met", "often", "later", "once"])
    #expect(disk.recent(limit: 2) == ["met", "often"])
}

@Test func leavesOutFoldersNobodyWouldPick() throws {
    let disk = try Disk(folders: ["home", "saved", "tmp/x", "app", "app/.claude/worktrees/fix", "Meetings/2026-12-10-0900-x"])
    defer { try? FileManager.default.removeItem(at: disk.base) }
    try FileManager.default.createSymbolicLink(atPath: disk.path("link"), withDestinationPath: disk.path("saved"))
    try disk.claude(["home", "saved", "link", "tmp/x", "gone", "Meetings", "Meetings/2026-12-10-0900-x", "app/.claude/worktrees/fix", "app"]
        .map { ($0, "s", 1) })
    #expect(disk.recent(saved: [disk.path("saved")], temporary: [disk.path("tmp")]) == ["app"])
}

@Test func recentFoldersNeedNeitherMeetingsNorClaude() {
    let nowhere = URL(fileURLWithPath: "/no/such")
    #expect(RecentFolders.list(meetings: nowhere, history: nowhere, saved: []).isEmpty)
}
