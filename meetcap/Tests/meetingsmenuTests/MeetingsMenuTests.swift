import AppKit
import Foundation
import Testing

@testable import meetingsmenu

private func makeRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("meetings-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

private func add(_ name: String, to root: URL, info: String? = #"{"purpose": "A purpose"}"#, summary: String? = "# Hi") throws {
    let folder = root.appendingPathComponent(name)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try info?.write(to: folder.appendingPathComponent("meeting.json"), atomically: true, encoding: .utf8)
    try summary?.write(to: folder.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)
}

@Test func listsFinishedMeetingsNewestFirst() throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    try add("2026-12-11-0900-old", to: root)
    try add("2026-12-13-1928-new", to: root, info: #"{"purpose": "Sprint\n planning"}"#)
    try add("2026-12-13-0800-no-purpose", to: root, info: "{}")
    try add("2026-12-14-0800-running", to: root, summary: nil)
    try add("2026-12-14-0900-empty", to: root, summary: "")
    try add("2026-12-14-1000-hand-made", to: root, info: nil)
    try add("trigger-test", to: root)

    let meetings = Meeting.recent(in: root, limit: 10)
    #expect(meetings.map(\.title) == ["Sprint planning", "no purpose", "A purpose"])
    #expect(Calendar(identifier: .gregorian).dateComponents([.day, .hour, .minute], from: meetings[0].start)
        == DateComponents(day: 13, hour: 19, minute: 28))
    #expect(Meeting.recent(in: root, limit: 1).count == 1)
    #expect(Meeting.recent(in: root.appendingPathComponent("missing"), limit: 10).isEmpty)
}

@Test func rendersWhatSummariesUse() {
    let html = SummaryPage.html(markdown: """
        # Title
        ## Action items
        - **Dan**: call `x < y`
        - [ ] open
        - [x] done

        | Who | What |
        |---|---|
        | Priya | "Backfill" |

        [docs](https://example.com/?a=1&b=2)
        """)
    for part in ["<h1>Title</h1>", "<h2>Action items</h2>", "<li><strong>Dan</strong>: call <code>x &lt; y</code></li>",
                 "☐ open", "☑ done", "<th>Who</th>", "<td>&quot;Backfill&quot;</td>",
                 "<a href=\"https://example.com/?a=1&amp;b=2\">docs</a>"] {
        #expect(html.contains(part), "missing \(part)")
    }
}

@Test func nothingFromTheCallRunsOrLoads() {
    let html = SummaryPage.html(markdown: """
        <script>alert(1)</script>

        Hi <img src="https://example.com/a.png"> ![pic](https://example.com/b.png)
        [run](javascript:alert(1)) [file](file:///etc/passwd)
        """)
    #expect(html.contains("&lt;script&gt;"))
    for part in ["<script", "<img", "b.png", "href="] { #expect(!html.contains(part), "found \(part)") }
}

@MainActor @Test func menuListsMeetings() throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    try add("2026-12-11-0900-old", to: root)
    let menu = NSMenu()
    let controller = MenuController()
    controller.fill(menu, with: Meeting.recent(in: root, limit: 10))
    #expect(menu.items.map(\.title) == ["Recent meetings", "A purpose", "", "Open Meetings Folder", "", "Start at Login", "Quit"])
    controller.fill(menu, with: [])
    #expect(menu.items.first?.title == "No meeting summaries yet")
    #expect(MenuController.shortened(String(repeating: "a", count: 80)).count == 50)
}
