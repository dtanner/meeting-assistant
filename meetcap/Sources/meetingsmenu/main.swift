import AppKit

// "Meeting Assistant Menu.app", inside "Meeting Assistant.app". It is its own process because the menu stays up between
// meetings, while meetcap runs only during one, and so that nothing here can disturb a recording.
let controller = MenuController()
NSApplication.shared.delegate = controller
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
