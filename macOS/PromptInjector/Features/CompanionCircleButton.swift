import AppKit

/// Keep both directions and the stop state aligned on the same circular target.
@MainActor final class CompanionCircleButton: NSButton {
    enum Glyph { case send, stop, bottom }

    var onPress: (() -> Void)?
    private(set) var glyph: Glyph
    private var hovered = false
    private var hoverArea: NSTrackingArea?
    override var isEnabled: Bool { didSet { needsDisplay = true } }
    override var isHighlighted: Bool { didSet { needsDisplay = true } }

    init(_ glyph: Glyph) {
        self.glyph = glyph
        super.init(frame: .zero)
        title = ""
        isBordered = false
        focusRingType = .exterior
        target = self
        action = #selector(press)
        setAccessibilityRole(.button)
        updateLabel()
    }
    required init?(coder: NSCoder) { fatalError() }

    func display(_ next: Glyph) {
        guard glyph != next else { return }
        glyph = next
        updateLabel()
        needsDisplay = true
    }

    private func updateLabel() {
        let name: String
        switch glyph {
        case .send: name = "发送"
        case .stop: name = "停止生成"
        case .bottom: name = "回到底部"
        }
        toolTip = name
        setAccessibilityLabel(name)
    }

    @objc private func press() { onPress?() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(ovalIn: bounds).fill() }

    override func draw(_ dirtyRect: NSRect) {
        let down = isEnabled && isHighlighted
        let background = isEnabled ? NSColor(white: down ? 0.76 : hovered ? 0.91 : 1, alpha: 1)
                                   : NSColor(white: 1, alpha: 0.18)
        let ink = isEnabled ? Theme.shell : NSColor(white: 1, alpha: 0.47)
        background.setFill()
        NSBezierPath(ovalIn: down ? bounds.insetBy(dx: 1, dy: 1) : bounds).fill()
        let x = bounds.midX, y = bounds.midY
        if glyph == .stop {
            ink.setFill()
            NSBezierPath(roundedRect: .init(x: x - 6, y: y - 6, width: 12, height: 12), xRadius: 2, yRadius: 2).fill()
            return
        }
        let sign: CGFloat = (glyph == .send) == isFlipped ? -1 : 1
        let length: CGFloat = glyph == .send ? 6.5 : 5.5
        let head: CGFloat = glyph == .send ? 5.5 : 4.5
        let arrow = NSBezierPath()
        arrow.lineWidth = glyph == .send ? 2.25 : 1.75
        arrow.lineCapStyle = .round
        arrow.lineJoinStyle = .round
        arrow.move(to: .init(x: x, y: y - sign * length))
        arrow.line(to: .init(x: x, y: y + sign * length))
        arrow.move(to: .init(x: x - head, y: y + sign * (length - head)))
        arrow.line(to: .init(x: x, y: y + sign * length))
        arrow.line(to: .init(x: x + head, y: y + sign * (length - head)))
        ink.setStroke()
        arrow.stroke()
    }
}
