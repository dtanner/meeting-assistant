import AppKit
import WebKit

/// Shows one meeting's summary, and its notes when there are any.
final class SummaryWindow: NSWindowController, NSToolbarDelegate, WKNavigationDelegate {
    private static let page = NSToolbarItem.Identifier("page")
    private static let copy = NSToolbarItem.Identifier("copy")
    private static let reveal = NSToolbarItem.Identifier("reveal")

    let meeting: Meeting
    private let web: WKWebView
    private let tabs = NSSegmentedControl(labels: ["Summary", "Notes"], trackingMode: .selectOne, target: nil, action: nil)
    private let hasNotes: Bool
    private var markdown = ""

    init(meeting: Meeting) {
        self.meeting = meeting
        hasNotes = Meeting.hasText(meeting.notes)
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: .zero, configuration: configuration)

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 720),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        window.title = meeting.title
        window.subtitle = meeting.start.formatted(date: .complete, time: .shortened)
        window.contentMinSize = NSSize(width: 420, height: 300)
        window.isReleasedWhenClosed = false
        window.contentView = web
        window.center()
        super.init(window: window)

        web.navigationDelegate = self
        web.underPageBackgroundColor = .textBackgroundColor
        tabs.selectedSegment = 0
        tabs.target = self
        tabs.action = #selector(load)
        let toolbar = NSToolbar(identifier: "summary")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        load()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Reads the file again, so it also picks up an edit.
    @objc func load() {
        let file = tabs.selectedSegment == 1 ? meeting.notes : meeting.summary
        do {
            markdown = try String(contentsOf: file, encoding: .utf8)
            web.loadHTMLString(SummaryPage.html(markdown: markdown), baseURL: nil)
        } catch {
            markdown = ""
            web.loadHTMLString(SummaryPage.html(markdown: "Cannot read this file: \(error.localizedDescription)"), baseURL: nil)
        }
    }

    @objc private func copyMarkdown() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(markdown, forType: .string)
    }

    @objc private func showInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([tabs.selectedSegment == 1 ? meeting.notes : meeting.summary])
    }

    // Links open in the browser; the window itself never leaves the summary.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard action.navigationType != .other else { return .allow }
        if action.navigationType == .linkActivated, let url = action.request.url, SummaryPage.isSafeLink(url) {
            NSWorkspace.shared.open(url)
        }
        return .cancel
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        (hasNotes ? [Self.page] : []) + [.flexibleSpace, Self.copy, Self.reveal]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        switch id {
        case Self.page:
            item.label = "Page"
            item.view = tabs
        case Self.copy: button(item, "Copy as Markdown", symbol: "doc.on.doc", #selector(copyMarkdown))
        case Self.reveal: button(item, "Show in Finder", symbol: "folder", #selector(showInFinder))
        default: return nil
        }
        return item
    }

    private func button(_ item: NSToolbarItem, _ label: String, symbol: String, _ action: Selector) {
        item.label = label
        item.toolTip = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.isBordered = true
        item.target = self
        item.action = action
    }
}
