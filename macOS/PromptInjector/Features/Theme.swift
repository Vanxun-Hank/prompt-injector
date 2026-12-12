import AppKit
import CoreText

enum Theme {
    static let radius: CGFloat = 24
    static let text = NSColor(srgbRed: 244/255, green: 244/255, blue: 242/255, alpha: 1)
    static let secondary = NSColor(srgbRed: 168/255, green: 168/255, blue: 164/255, alpha: 1)
    static let tertiary = NSColor(srgbRed: 146/255, green: 146/255, blue: 143/255, alpha: 1)
    static let accent = NSColor(calibratedWhite: 0.76, alpha: 1)
    static let error = hex(0xFFAA9D)
    static func placeLine(_ field: NSTextField, in rect: NSRect, stableBaseline: Bool = false) {
        guard let font = field.font else { field.frame = rect; return }
        let height = min(rect.height, ceil(field.cell?.cellSize(forBounds: rect).height ?? rect.height))
        field.frame = NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: height)
        let value = NSMutableAttributedString(attributedString: field.attributedStringValue)
        value.addAttribute(.font, value: font, range: NSRange(location: 0, length: value.length))
        let ink = CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(value), .useGlyphPathBounds)
        // Editable text keeps its baseline stable while characters change.
        let middle = stableBaseline || ink.isEmpty ? (font.ascender + font.descender) / 2 : ink.midY
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let lines = field.maximumNumberOfLines > 1 ? max(1, (height / lineHeight).rounded()) : 1
        let fromTop = field.firstBaselineOffsetFromTop - middle + (lines - 1) * lineHeight / 2
        field.frame.origin.y = field.superview?.isFlipped == true ? rect.midY - fromTop : rect.midY - height + fromTop
    }
    static func drawLine(_ text: String, font: NSFont, color: NSColor, in rect: NSRect, alignment: NSTextAlignment = .left) {
        guard let graphics = NSGraphicsContext.current else { return }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]))
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        guard !ink.isEmpty else { return }
        let context = graphics.cgContext
        context.saveGState(); context.clip(to: rect); context.setFillColor(color.cgColor)
        context.translateBy(x: alignment == .right ? rect.maxX - ink.maxX : rect.minX, y: rect.midY)
        if graphics.isFlipped { context.scaleBy(x: 1, y: -1) }
        context.textMatrix = .identity; context.textPosition = NSPoint(x: 0, y: -ink.midY)
        CTLineDraw(line, context); context.restoreGState()
    }
    static func label(_ text: String = "", size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor = Theme.text) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.isSelectable = false
        return label
    }
}

class ActionButton: NSButton {
    var primary = false { didSet { refresh() } }
    var outlined = false { didSet { refresh() } }
    var selectedStyle = false { didSet { refresh() } }
    var ink: NSColor? { didSet { refresh() } }
    var onPress: (() -> Void)? { didSet { if onPress != nil { target = self; action = #selector(press) } } }
    @objc private func press() { onPress?() }
    private var hovered = false
    var segmentStyle = false
    var titleInsets: CGFloat = 0
    override func draw(_ dirtyRect: NSRect) {
        guard titleInsets > 0 else { super.draw(dirtyRect); return }
        Theme.drawLine(title, font: font ?? .systemFont(ofSize: 14), color: isEnabled ? Theme.text : Theme.tertiary,
                       in: bounds.insetBy(dx: titleInsets, dy: 0))
    }
    var includesSubviews = false
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return includesSubviews ? self : hit
    }
    private var copyFeedback: Task<Void, Never>?
    private func setImage(_ symbol: String, label: String) {
        let assets = ["doc.on.doc": "Copy", "arrow.up.right": "Insert", "chevron.left": "Back", "xmark": "Close",
                      "plus": "Plus", "pencil": "Edit", "checkmark": "Check", "chart.bar": "Chart",
                      "square.grid.2x2": "Grid", "list.bullet": "List"]
        image = assets[symbol].flatMap { DesignAssets.image($0) } ?? NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        symbolConfiguration = .init(pointSize: 13, weight: .medium)
    }
    private var iconSymbol: String?
    func icon(_ symbol: String, _ label: String) {
        guard iconSymbol != symbol || toolTip != label || !title.isEmpty else { return }
        iconSymbol = symbol
        title = ""; setImage(symbol, label: label)
        toolTip = label; setAccessibilityLabel(label)
    }
    func textOnly(_ label: String) {
        iconSymbol = nil
        image = nil; imagePosition = .noImage; title = label
        toolTip = nil; setAccessibilityLabel(label)
    }
    func showCopied() {
        copyFeedback?.cancel()
        image = DesignAssets.image("Check"); toolTip = "已复制完整 Prompt"
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: "已复制完整 Prompt", .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        copyFeedback = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 1_200_000_000) } catch { return }
            self?.resetCopied()
        }
    }
    func resetCopied() {
        copyFeedback?.cancel(); copyFeedback = nil
        icon("doc.on.doc", "复制完整 Prompt")
    }
    private var tracking: NSTrackingArea?
    convenience init(title: String, symbol: String? = nil, primary: Bool = false, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        self.title = title
        self.primary = primary
        self.target = target
        self.action = action
        isBordered = false
        bezelStyle = .regularSquare
        font = .systemFont(ofSize: 13, weight: .medium)
        focusRingType = .exterior
        if let symbol { setImage(symbol, label: title) }
        wantsLayer = true
        layer?.cornerRadius = 10
        setAccessibilityRole(.button)
        refresh()
    }
    override var isEnabled: Bool { didSet { refresh() } }
    override var isHighlighted: Bool { didSet { refresh(duration: isHighlighted ? 0 : 0.12) } }
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { keyboardFocus = true; refresh() }
        return accepted
    }
    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { keyboardFocus = false; refresh() }
        return accepted
    }
    private var keyboardFocus = false
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area); tracking = area
    }
    override func mouseEntered(with event: NSEvent) {
        hovered = true; refresh(duration: 0.10)
    }
    override func mouseExited(with event: NSEvent) {
        hovered = false; refresh(duration: 0.12)
    }
    private func refresh(duration: Double = 0) {
        let hot = isEnabled && hovered
        let down = isEnabled && isHighlighted
        let solid = (primary || selectedStyle) && isEnabled
        contentTintColor = !isEnabled ? Theme.tertiary : (segmentStyle && hot ? Theme.text : ink ?? Theme.text)
        let fill: NSColor
        if segmentStyle {
            fill = down ? NSColor(white: 1, alpha: 0.08) : .clear
        } else if solid {
            fill = down ? Theme.hex(0x4B4B4B) : hot ? Theme.hex(0x323232) : Theme.selection
        } else {
            fill = NSColor(white: 1, alpha: down ? 0.20 : hot ? 0.08 : 0)
        }
        let focus = keyboardFocus && isEnabled
        let border: NSColor = focus ? Theme.accent : !segmentStyle && (down || hot) ? Theme.hex(down ? 0x858585 : 0x666666) : outlined ? Theme.border : .clear
        layer?.borderWidth = focus ? 2 : 1
        ControlFeedback.paint(layer, fill: fill, border: border, duration: down || !isEnabled ? 0 : duration)
    }
}

final class DragHeader: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if hit is NSButton { return hit }
        return self
    }
    override var mouseDownCanMoveWindow: Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
}

class MaterialSurface: NSView {
    let material = NSVisualEffectView()
    let tint = NSView()
    let outline = PassiveView()
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = Theme.radius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        material.material = .hudWindow
        material.blendingMode = .behindWindow
        material.state = .active
        material.appearance = NSAppearance(named: .darkAqua)
        material.wantsLayer = true
        addSubview(material)
        tint.wantsLayer = true
        addSubview(tint)
        outline.wantsLayer = true
        outline.layer?.cornerRadius = Theme.radius
        outline.layer?.cornerCurve = .continuous
        outline.layer?.borderWidth = 1
        outline.layer?.borderColor = NSColor(white: 1, alpha: 0.22).cgColor
        updateAccessibilityAppearance()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(updateAccessibilityAppearance), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc func updateAccessibilityAppearance() {
        applyAccessibilityAppearance(reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
                                     increaseContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
    }
    func applyAccessibilityAppearance(reduceTransparency: Bool, increaseContrast: Bool) {
        material.isHidden = reduceTransparency
        tint.layer?.backgroundColor = Theme.shell.withAlphaComponent(reduceTransparency ? 1 : 0.55).cgColor
        outline.layer?.borderColor = (increaseContrast ? Theme.hex(0x727272) : Theme.hex(0x3C3C3C)).cgColor
    }
    override func layout() {
        super.layout()
        material.frame = bounds
        tint.frame = bounds
        outline.frame = bounds.insetBy(dx: 0.5, dy: 0.5)
    }
    func finishOutline() { addSubview(outline) }

    private func edges(at point: NSPoint) -> (left: Bool, right: Bool, bottom: Bool, top: Bool) {
        let corner = (point.x < 22 || point.x > bounds.width - 22) && (point.y < 22 || point.y > bounds.height - 22)
        let margin: CGFloat = corner ? 16 : 5
        return (point.x < margin, point.x > bounds.width - margin, point.y < margin, point.y > bounds.height - margin)
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        let e = edges(at: p)
        if bounds.contains(p), e.left || e.right || e.bottom || e.top { return self }
        return super.hitTest(point)
    }
    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let edge = edges(at: convert(event.locationInWindow, from: nil))
        guard edge.left || edge.right || edge.bottom || edge.top else { return }
        let initial = window.frame
        let origin = NSEvent.mouseLocation
        while true {
            guard let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: Date(timeIntervalSinceNow: 0.05), inMode: .eventTracking, dequeue: true) else {
                if NSEvent.pressedMouseButtons & 1 == 0 { break }
                continue
            }
            if next.type == .leftMouseUp { break }
            let mouse = NSEvent.mouseLocation
            let dx = mouse.x - origin.x, dy = mouse.y - origin.y
            var rect = initial
            if edge.right { rect.size.width = max(window.minSize.width, initial.width + dx) }
            if edge.left {
                rect.size.width = max(window.minSize.width, initial.width - dx)
                rect.origin.x = initial.maxX - rect.width
            }
            if edge.top { rect.size.height = max(window.minSize.height, initial.height + dy) }
            if edge.bottom {
                rect.size.height = max(window.minSize.height, initial.height - dy)
                rect.origin.y = initial.maxY - rect.height
            }
            window.setFrame(rect, display: true)
        }
    }
    override func resetCursorRects() {
        addCursorRect(NSRect(x: 0, y: 20, width: 5, height: max(0, bounds.height - 40)), cursor: .resizeLeftRight)
        addCursorRect(NSRect(x: bounds.width - 5, y: 20, width: 5, height: max(0, bounds.height - 40)), cursor: .resizeLeftRight)
        addCursorRect(NSRect(x: 20, y: 0, width: max(0, bounds.width - 40), height: 5), cursor: .resizeUpDown)
        addCursorRect(NSRect(x: 20, y: bounds.height - 5, width: max(0, bounds.width - 40), height: 5), cursor: .resizeUpDown)
    }
}

/// A decorative view must never intercept text selection, clicks, or window resizing.
final class PassiveView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
