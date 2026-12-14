import AppKit
import ServiceManagement

/// The menu bar item: recent meetings, each opening its summary.
@MainActor
final class MenuController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let itemName = "meetings"
    private var statusItem: NSStatusItem?
    private var windows: [URL: SummaryWindow] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.shortcuts()
        // On a full menu bar macOS puts a new item behind the notch, where nobody finds it. This key is where AppKit keeps
        // the place of an item, as the distance from the right edge; set once, so moving it with Cmd-drag sticks.
        let place = "NSStatusItem Preferred Position \(Self.itemName)"
        if UserDefaults.standard.object(forKey: place) == nil { UserDefaults.standard.set(300, forKey: place) }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = Self.itemName
        item.button?.image = NSImage(systemSymbolName: "text.bubble", accessibilityDescription: "Meeting Assistant")
        item.button?.toolTip = "Meeting Assistant"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    /// Opening the app again shows the menu in the middle of the screen, for when the menu bar has no room for the item.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard let menu = statusItem?.menu, let screen = NSScreen.main?.visibleFrame else { return false }
        NSApp.activate(ignoringOtherApps: true)
        // After this call returns: the menu blocks until it closes.
        DispatchQueue.main.async {
            menu.popUp(positioning: nil, at: NSPoint(x: screen.midX - 120, y: screen.maxY - 120), in: nil)
        }
        return false
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        fill(menu, with: Meeting.recent(limit: 10))
    }

    func fill(_ menu: NSMenu, with meetings: [Meeting]) {
        menu.removeAllItems()
        menu.addItem(.sectionHeader(title: meetings.isEmpty ? "No meeting summaries yet" : "Recent meetings"))
        for meeting in meetings {
            let item = add(menu, Self.shortened(meeting.title), #selector(openMeeting))
            item.subtitle = Self.when(meeting.start)
            item.toolTip = meeting.title
            item.representedObject = meeting
        }
        menu.addItem(.separator())
        add(menu, "Open Meetings Folder", #selector(openFolder))
        menu.addItem(.separator())
        add(menu, "Start at Login", #selector(toggleLogin)).state = SMAppService.mainApp.status == .enabled ? .on : .off
        add(menu, "Quit", #selector(quit))
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return item
    }

    static func shortened(_ title: String) -> String {
        title.count <= 50 ? title : title.prefix(49).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// "Today at 2:00 PM", "Yesterday at …", else the date.
    static func when(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: date)
    }

    @objc private func openMeeting(_ sender: NSMenuItem) {
        guard let meeting = sender.representedObject as? Meeting else { return }
        show(meeting)
    }

    func show(_ meeting: Meeting) {
        let window: SummaryWindow
        if let open = windows[meeting.folder], open.window?.isVisible == true || open.window?.isMiniaturized == true {
            window = open
            window.load()
        } else {
            window = SummaryWindow(meeting: meeting)
            windows[meeting.folder] = window
            NotificationCenter.default.addObserver(self, selector: #selector(closed), name: NSWindow.willCloseNotification, object: window.window)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func closed(_ notification: Notification) {
        windows = windows.filter { $0.value.window !== notification.object as? NSWindow }
    }

    @objc private func openFolder() {
        if !NSWorkspace.shared.open(Meeting.root) {
            alert("There is no meetings folder yet", "\(Meeting.root.path) is created by the first meeting.")
        }
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            alert("Could not change the login item", error.localizedDescription)
            return
        }
        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    private func alert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func quit() { NSApp.terminate(nil) }

    /// A background app shows no menu bar, but its shortcuts still come from one.
    private static func shortcuts() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        let main = NSMenu()
        for submenu in [NSMenu(title: "Meeting Assistant"), edit, window] {
            let item = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
            item.submenu = submenu
            main.addItem(item)
        }
        return main
    }
}
