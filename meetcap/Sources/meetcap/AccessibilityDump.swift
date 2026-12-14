import AppKit
import ApplicationServices
import Foundation

/// One element of an app's Accessibility tree, reduced to the attributes that can name a participant or mark the
/// active speaker. In Electron apps `AXDOMClassList` carries the CSS classes.
struct AXNode {
    let depth: Int
    let role: String
    /// Non-empty attributes by name (`AXReader.labels`).
    let attributes: [String: String]
    var title: String { attributes[kAXTitleAttribute] ?? "" }
    var domID: String { attributes["AXDOMIdentifier"] ?? "" }
    func hasClass(_ name: String) -> Bool {
        (attributes["AXDOMClassList"] ?? "").split(separator: " ").contains { $0 == name }
    }
    var line: String {
        let pairs = AXReader.labels.compactMap { name in
            attributes[name].map { "\(name.dropFirst(2))=\"\($0.replacingOccurrences(of: "\n", with: "\\n"))\"" }
        }
        return String(repeating: "  ", count: depth) + ([role] + pairs).joined(separator: " ")
    }
}

/// Reads another app's Accessibility tree. The caller needs the Accessibility permission.
struct AXReader {
    static let labels = [
        kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute,
        kAXIdentifierAttribute, "AXDOMIdentifier", "AXDOMClassList",
    ]
    private static let fetched = [kAXRoleAttribute] + labels + [kAXChildrenAttribute]

    let app: AXUIElement

    init(pid: pid_t) {
        app = AXUIElementCreateApplication(pid)
        // A busy app answers late; without a limit each call could block for 6 s.
        AXUIElementSetMessagingTimeout(app, 1)
    }

    /// Chromium builds its web tree only when assistive technology asks. Returns whether it was already on.
    /// Electron may report an error for this attribute and still honor it, so the result code is not used.
    func setManualAccessibility(_ on: Bool) -> Bool {
        var old: CFTypeRef?
        AXUIElementCopyAttributeValue(app, "AXManualAccessibility" as CFString, &old)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, on as CFBoolean)
        return (old as? Bool) ?? false
    }

    func windows() -> [AXUIElement] {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
        return (value as? [AXUIElement]) ?? []
    }

    func title(_ element: AXUIElement) -> String {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &value)
        return (value as? String) ?? ""
    }

    /// Every element under `root`, depth first, leaving out subtrees `prune` accepts. Stops at `limit` elements so a
    /// runaway tree cannot hang the tool.
    func nodes(_ root: AXUIElement, limit: Int = 20_000, prune: (AXNode) -> Bool = { _ in false }) -> [AXNode] {
        var out: [AXNode] = []
        var stack: [(AXUIElement, Int)] = [(root, 0)]
        while let (element, depth) = stack.popLast(), out.count < limit {
            var values: CFArray?
            // One round trip per element; a missing attribute comes back as an AXValue error in its slot.
            guard AXUIElementCopyMultipleAttributeValues(element, Self.fetched as CFArray, [], &values) == .success,
                let values = values as? [AnyObject], values.count == Self.fetched.count
            else { continue }
            var attributes: [String: String] = [:]
            for (name, value) in zip(Self.labels, values.dropFirst()) {
                let text: String
                switch value {
                case let s as String: text = s
                case let list as [String]: text = list.joined(separator: " ")
                case let n as NSNumber: text = n.stringValue
                default: continue
                }
                if !text.isEmpty { attributes[name] = text }
            }
            let node = AXNode(depth: depth, role: (values[0] as? String) ?? "?", attributes: attributes)
            if prune(node) { continue }
            out.append(node)
            if let children = values.last as? [AXUIElement] {
                for child in children.reversed() { stack.append((child, depth + 1)) }
            }
        }
        return out
    }
}

/// Writes the tree of every window of `bundleID` to `<dir>/tree.txt`, then for `watch` seconds logs the lines that
/// appear and disappear to `<dir>/changes.txt`. The files can hold message text, so only counts go to stdout and the
/// files are readable by the owner only.
func dumpAccessibility(bundleID: String, windowFilter: String?, dir: URL, watch: TimeInterval) throws {
    let prompt = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
    guard AXIsProcessTrustedWithOptions(prompt) else {
        throw MeetcapError("no Accessibility permission: allow Meeting Assistant (or your terminal app) in System Settings > "
            + "Privacy & Security > Accessibility, then run again")
    }
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
        throw MeetcapError("\(bundleID) is not running")
    }
    let reader = AXReader(pid: app.processIdentifier)
    let wasOn = reader.setManualAccessibility(true)
    // The full tree costs the app CPU, so leave it as it was found.
    defer { if !wasOn { _ = reader.setManualAccessibility(false) } }
    Thread.sleep(forTimeInterval: 2)  // Chromium builds the tree asynchronously

    func snapshot() -> [String] {
        reader.windows().flatMap { window -> [String] in
            let title = reader.title(window)
            if let windowFilter, !title.localizedCaseInsensitiveContains(windowFilter) { return [] }
            return ["=== window \"\(title)\""] + reader.nodes(window).map(\.line)
        }
    }
    func create(_ name: String, _ text: String) throws -> FileHandle {
        let url = dir.appendingPathComponent(name)
        guard FileManager.default.createFile(
            atPath: url.path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o600])
        else { throw MeetcapError("cannot write \(url.path)") }
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        return handle
    }

    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let start = Date()
    var last = snapshot()
    let elapsed = Date().timeIntervalSince(start)
    try create("tree.txt", last.joined(separator: "\n") + "\n").close()
    print(String(
        format: "%d windows, %d elements, read in %.2fs → %@", reader.windows().count, last.count, elapsed,
        dir.appendingPathComponent("tree.txt").path))
    guard watch > 0 else { return }

    let changes = try create("changes.txt", "")
    defer { try? changes.close() }
    let clock = DateFormatter()
    clock.dateFormat = "HH:mm:ss.SSS"
    var polls = 0
    var changed = 0
    let end = Date().addingTimeInterval(watch)
    print("watching for \(Int(watch)) s")
    while Date() < end {
        Thread.sleep(forTimeInterval: 0.1)
        let time = clock.string(from: Date())
        let next = snapshot()
        polls += 1
        let diff = next.difference(from: last)
        guard !diff.isEmpty else { continue }
        changed += 1
        var text = ""
        for change in diff {
            switch change {
            case let .remove(_, line, _): text += "\(time) - \(line)\n"
            case let .insert(_, line, _): text += "\(time) + \(line)\n"
            }
        }
        try changes.write(contentsOf: Data(text.utf8))
        last = next
    }
    print("\(polls) polls, \(changed) with changes → \(dir.appendingPathComponent("changes.txt").path)")
}
