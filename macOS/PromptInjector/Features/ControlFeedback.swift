import AppKit

enum InterfaceLayout {
    static func listWidth(_ main: CGFloat) -> CGFloat { min(352, max(280, (main * 0.30).rounded())) }
    static func readingInset(_ main: CGFloat) -> CGFloat { min(32, max(24, 24 + (main - 820) * 8 / 340)) }
    static func compression(_ height: CGFloat) -> CGFloat { min(1, max(0, (960 - height) / 240)) }
}

/// Animate presentation colors only. Hit targets and layout are always final.
@MainActor enum ControlFeedback {
    static func paint(_ layer: CALayer?, fill: NSColor, border: NSColor, duration: Double) {
        guard let layer else { return }
        for (key, color) in [("backgroundColor", fill.cgColor), ("borderColor", border.cgColor)] {
            if let old = layer.value(forKey: key), CFEqual(old as CFTypeRef, color) { continue }
            let from = (layer.presentation() ?? layer).value(forKey: key)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.removeAnimation(forKey: key)
            layer.setValue(color, forKey: key)
            if duration > 0, let from, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let change = CABasicAnimation(keyPath: key)
                change.fromValue = from; change.toValue = color; change.duration = duration
                change.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.add(change, forKey: key)
            }
            CATransaction.commit()
        }
    }
}

/// Tracks focus in both the shared NSTextField field editor and embedded NSTextViews.
/// An independent ring never replaces the validation border.
class InputSurface: SurfaceView {
    private let ring = CALayer()
    var focused: Bool { !ring.isHidden }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didUpdateNotification, object: nil)
        guard let window else { return }
        ring.isHidden = true
        ring.borderWidth = 2
        ring.borderColor = Theme.accent.cgColor
        ring.zPosition = 10
        layer?.addSublayer(ring)
        center.addObserver(self, selector: #selector(updateFocus), name: NSWindow.didUpdateNotification, object: window)
    }
    @objc func updateFocus() {
        let responder = window?.firstResponder as? NSView
        let field = (responder as? NSTextView)?.delegate as? NSTextField
        let on = window?.isKeyWindow == true && (field ?? responder)?.isDescendant(of: self) == true
        if ring.isHidden == on {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            ring.isHidden = !on
            CATransaction.commit()
        }
    }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ring.frame = bounds.insetBy(dx: 1, dy: 1)
        ring.cornerRadius = max(0, (layer?.cornerRadius ?? 0) - 1)
        CATransaction.commit()
    }
}

/// Store offsets only for the current stable entry, independently for each segment.
struct ReadingPositions {
    private var identity: String?
    private var offsets: [Int: CGFloat] = [:]
    private(set) var segment = 0
    mutating func select(_ id: String?) {
        if identity != id { offsets.removeAll(); segment = 0; identity = id }
    }
    mutating func switchTo(_ next: Int, leaving y: CGFloat) -> CGFloat {
        offsets[segment] = y; segment = next
        return offsets[next] ?? 0
    }
    static func clamped(_ y: CGFloat, document: CGFloat, viewport: CGFloat) -> CGFloat {
        max(0, min(y, document - viewport))
    }
}

extension NSScrollView {
    func restoreReadingPosition(_ y: CGFloat) {
        guard let documentView else { return }
        documentView.layoutSubtreeIfNeeded()
        let target = ReadingPositions.clamped(y, document: documentView.frame.height, viewport: contentView.bounds.height)
        contentView.scroll(to: NSPoint(x: 0, y: target))
        reflectScrolledClipView(contentView)
    }
}
