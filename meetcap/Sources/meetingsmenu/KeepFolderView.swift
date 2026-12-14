import AppKit

/// Below the folder picker: whether to keep the folder in the Start Meeting menu, and under what name.
final class KeepFolderView: NSView {
    let keep = NSButton(checkboxWithTitle: "Keep in the Start Meeting menu", target: nil, action: nil)
    let field = NSTextField(string: "")

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 460, height: 44))
        keep.target = self
        keep.action = #selector(toggle)
        field.placeholderString = "Name, if not the folder's"
        field.isEnabled = false
        field.widthAnchor.constraint(equalToConstant: 200).isActive = true
        let row = NSStackView(views: [keep, field])
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: centerXAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func toggle() {
        field.isEnabled = keep.state == .on
        if field.isEnabled { window?.makeFirstResponder(field) }
    }

    /// Nil if the folder is not to be kept.
    func name(for folder: URL) -> String? {
        guard keep.state == .on else { return nil }
        let typed = field.stringValue.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return typed.isEmpty ? folder.lastPathComponent : typed
    }
}
