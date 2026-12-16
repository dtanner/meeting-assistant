// ABOUTME: The menu bar icons: an outlined bubble in the menu bar's own color, and
// ABOUTME: while a meeting is recorded a white bubble and the time so far on a red block.

import AppKit

enum RecordingIcon {
    private static let symbol = "text.bubble"

    static var idle: NSImage? { NSImage(systemSymbolName: symbol, accessibilityDescription: "Otto") }

    private static let units = [("y", 31_536_000), ("w", 604_800), ("d", 86_400), ("h", 3600), ("m", 60)]

    /// Only the largest unit, which keeps the icon narrow: "42s", "24m", "1h".
    static func label(since start: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        guard let (unit, length) = units.first(where: { seconds >= $0.1 }) else { return "\(seconds)s" }
        return "\(seconds / length)\(unit)"
    }

    /// Drawn into a plain image, because the menu bar would show a symbol or template in its own color.
    static func recording(_ label: String) -> NSImage {
        let style = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium).applying(.init(paletteColors: [.white]))
        let bubble = NSImage(systemSymbolName: symbol + ".fill", accessibilityDescription: nil)?.withSymbolConfiguration(style) ?? NSImage()
        let text = NSAttributedString(string: label, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white,
        ])
        let margin: CGFloat = 7, gap: CGFloat = 4, textSize = text.size()
        let size = NSSize(width: margin + bubble.size.width + gap + ceil(textSize.width) + margin, height: 18)
        let image = NSImage(size: size, flipped: false) { block in
            NSColor(srgbRed: 1, green: 0.23, blue: 0.19, alpha: 1).setFill()
            NSBezierPath(roundedRect: block, xRadius: 5, yRadius: 5).fill()
            bubble.draw(in: NSRect(origin: NSPoint(x: margin, y: (block.height - bubble.size.height) / 2), size: bubble.size))
            text.draw(at: NSPoint(x: margin + bubble.size.width + gap, y: (block.height - textSize.height) / 2))
            return true
        }
        image.accessibilityDescription = "Otto, recording for \(label)"
        return image
    }
}
