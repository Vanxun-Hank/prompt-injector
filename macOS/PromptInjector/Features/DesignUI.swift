import AppKit

enum DesignAssets {
    static func categoryDot(_ id: String, in categories: [PromptCategory]) -> NSImage {
        let index = categories.firstIndex { $0.id == id }
        if let index, index % 15 < 5, let image = image("Dot-" + PromptCategory.initial[index % 15].id, template: false) { return image }
        return NSImage(size: NSSize(width: 27, height: 27), flipped: false) { _ in
            let color = Theme.categoryColor(id, in: categories)
            let shadow = NSShadow(); shadow.shadowColor = color.withAlphaComponent(0.6); shadow.shadowBlurRadius = 7; shadow.shadowOffset = .zero; shadow.set()
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: 10, y: 10, width: 7, height: 7)).fill()
            return true
        }
    }
    private static var cache: [String: NSImage] = [:]
    static func image(_ name: String, template: Bool = true) -> NSImage? {
        if cache[name] == nil {
            // AppKit's SVG renderer omits Figma blur filters; PNG exports preserve the authored glow.
            let bundle = Bundle.main.url(forResource: "Design", withExtension: nil) == nil ? Bundle.module : Bundle.main
            let url = bundle.url(forResource: name, withExtension: "png", subdirectory: "Design")
                ?? bundle.url(forResource: name, withExtension: "svg", subdirectory: "Design")
            if let url, let image = NSImage(contentsOf: url) {
                if url.pathExtension == "png", name == "Logo" || name.hasPrefix("Dot-") {
                    if let pixels = image.representations.first {
                        image.size = NSSize(width: CGFloat(pixels.pixelsWide) / 3, height: CGFloat(pixels.pixelsHigh) / 3)
                    }
                }
                cache[name] = image
            }
        }
        guard let copy = cache[name]?.copy() as? NSImage else { return nil }
        copy.isTemplate = template
        return copy
    }
}

class FlippedView: NSView { override var isFlipped: Bool { true } }

class SurfaceView: FlippedView {
    init(color: NSColor = Theme.panel, radius: CGFloat = 16, border: NSColor? = Theme.border) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = color.cgColor
        layer?.cornerRadius = radius
        layer?.borderWidth = border == nil ? 0 : 1
        layer?.borderColor = border?.cgColor
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

final class LogoView: FlippedView {
    private let image = NSImageView()
    override var wantsDefaultClipping: Bool { false }
    override init(frame: NSRect) {
        super.init(frame: frame)
        image.image = DesignAssets.image("Logo", template: false)
        image.imageScaling = .scaleProportionallyUpOrDown
        addSubview(image)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() {
        super.layout()
        let scale = bounds.width / 32
        // Figma's raster render bounds relative to the logical 32pt slot, including its halo.
        image.frame = NSRect(x: 0, y: -5.261 * scale, width: (112 / 3.0) * scale, height: (124 / 3.0) * scale)
    }
}

final class CategoryDot: FlippedView {
    private let image = NSImageView()
    override var wantsDefaultClipping: Bool { false }
    init(category: String, categories: [PromptCategory]) {
        super.init(frame: NSRect(x: 0, y: 0, width: 7, height: 7))
        image.image = DesignAssets.categoryDot(category, in: categories)
        image.imageScaling = .scaleNone
        addSubview(image)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    /// The seven-point core and the glyph ink share a center, independent of the halo.
    func place(beside label: NSTextField, x: CGFloat, gap: CGFloat, in line: NSRect) {
        frame = NSRect(x: x, y: line.midY - 3.5, width: 7, height: 7)
        let left = frame.maxX + gap
        Theme.placeLine(label, in: NSRect(x: left, y: line.minY, width: max(0, line.maxX - left), height: line.height))
    }
    override func layout() { super.layout(); image.frame = NSRect(x: -10, y: -10, width: 27, height: 27) }
}

final class ChoiceSegments: SurfaceView {
    var onSelect: ((Int) -> Void)?
    // Only the indicator moves. Text, hit targets and the accessibility tree stay in place.
    private let indicator = PassiveView()
    var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var selectedIndex = 0 {
        didSet {
            guard selectedIndex != oldValue else { return }
            update()
            positionIndicator(animated: true)
        }
    }
    var indicatorX: CGFloat { indicator.layer?.presentation()?.frame.midX ?? indicator.frame.midX }
    var sliding: Bool { indicator.layer?.animation(forKey: "segment-slide") != nil }

    private func positionIndicator(animated: Bool) {
        guard buttons.indices.contains(selectedIndex), let layer = indicator.layer else { return }
        let target = buttons[selectedIndex].frame
        guard target.width > 0, target.height > 0 else { return }
        let start = indicatorX
        let animate = animated && !reduceMotion() && window?.isVisible == true && !isHiddenOrHasHiddenAncestor &&
            indicator.frame.size == target.size && abs(start - target.midX) > 0.25
        if !animated && indicator.frame == target && !reduceMotion() { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: "segment-slide")
        indicator.frame = target
        if animate {
            let slide = CABasicAnimation(keyPath: "position.x")
            // AppKit-backed layers can use a (0,0) anchor. Convert the observed
            // center to layer coordinates, including when reversing mid-flight.
            let anchorOffset = target.width * (layer.anchorPoint.x - 0.5)
            slide.fromValue = start + anchorOffset
            slide.toValue = target.midX + anchorOffset
            slide.duration = 0.20
            slide.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.8, 0.32, 1)
            layer.add(slide, forKey: "segment-slide")
        }
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { indicator.layer?.removeAnimation(forKey: "segment-slide") }
    }
    private(set) var buttons: [ActionButton] = []
    init(_ labels: [String]) {
        super.init(color: Theme.band, radius: 10, border: nil)
        indicator.wantsLayer = true
        indicator.layer?.backgroundColor = Theme.hex(0x383838).cgColor
        indicator.layer?.cornerRadius = 7
        indicator.setAccessibilityElement(false)
        addSubview(indicator)
        for (i, label) in labels.enumerated() {
            let button = ActionButton(title: label, symbol: nil, target: nil, action: nil)
            button.segmentStyle = true
            button.font = .systemFont(ofSize: 12)
            button.onPress = { [weak self] in
                guard let self, self.selectedIndex != i else { return }
                self.selectedIndex = i; self.onSelect?(i)
            }
            addSubview(button); buttons.append(button)
        }
        update()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func update() {
        for (i, button) in buttons.enumerated() {
            button.selectedStyle = i == selectedIndex
            button.ink = i == selectedIndex ? Theme.text : Theme.secondary
            button.setAccessibilityValue(i == selectedIndex ? 1 : 0)
        }
    }
    override func layout() {
        super.layout()
        let w = max(0, (bounds.width - 8 - CGFloat(max(0, buttons.count - 1)) * 4) / CGFloat(max(1, buttons.count)))
        for (i, button) in buttons.enumerated() {
            button.frame = NSRect(x: 4 + CGFloat(i) * (w + 4), y: 4, width: w, height: max(0, bounds.height - 8))
            button.layer?.cornerRadius = 7
        }
        positionIndicator(animated: false)
    }
}

@MainActor struct TextDocument {
    let scroll = ReviewSession.isolated ? ReviewTextView.scrollableTextView() : NSTextView.scrollableTextView()
    var text: NSTextView { scroll.documentView as! NSTextView }

    init() {
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        text.isEditable = false; text.isSelectable = true; text.drawsBackground = false
        text.textContainerInset = .zero; text.textContainer?.lineFragmentPadding = 0
        text.focusRingType = .none
    }
}

extension Theme {
    static func hex(_ value: UInt32) -> NSColor { NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1) }
    static let canvas = hex(0x0B0B0B), shell = hex(0x101010), panel = hex(0x151515)
    static let band = hex(0x1D1D1D), selection = hex(0x292929), border = hex(0x2B2B2B)
    static func categoryColor(_ id: String, in categories: [PromptCategory]) -> NSColor {
        let palette: [UInt32] = [0xF5D975, 0x99A8FF, 0xFFAA85, 0xC5A0FF, 0xF699C8, 0x74D5A8, 0x71CDD9, 0xBEDA7B, 0xD8B279, 0x79B7EE, 0xD999AF, 0x9EBBA6, 0xB9A58F, 0xCED1A3, 0xAAAFCB]
        guard let index = categories.firstIndex(where: { $0.id == id }) else { return Theme.text }
        return hex(palette[index % palette.count])
    }
    static func categoryName(_ id: String, in categories: [PromptCategory]) -> String { categories.first { $0.id == id }?.name ?? id }
    static func glow(_ label: NSTextField, color: NSColor) {
        label.textColor = color; label.wantsLayer = true
        let shadow = NSShadow(); shadow.shadowColor = color.withAlphaComponent(0.55); shadow.shadowBlurRadius = 3; shadow.shadowOffset = .zero
        label.attributedStringValue = NSAttributedString(string: label.stringValue, attributes: [.font: label.font ?? NSFont.systemFont(ofSize: 14), .foregroundColor: color, .shadow: shadow])
        label.layer?.shadowColor = color.cgColor; label.layer?.shadowOpacity = 0.28; label.layer?.shadowRadius = 9; label.layer?.shadowOffset = .zero
    }
    static func body(_ value: String, size: CGFloat = 13, color: NSColor = Theme.text, lineHeight: CGFloat = 22, weight: NSFont.Weight = .regular) -> NSAttributedString {
        let p = NSMutableParagraphStyle(); p.minimumLineHeight = lineHeight; p.maximumLineHeight = lineHeight; p.lineBreakMode = .byCharWrapping
        return NSAttributedString(string: value, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: p])
    }
}
