import AppKit

@MainActor final class VoiceIndicator: NSView {
    private let label = Theme.label("", size: 14, color: Theme.secondary)
    private let spinner = NSProgressIndicator()
    private var samples = Array(repeating: Float(0), count: 9)
    private var listening = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        addSubview(spinner)
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }

    func display(_ phase: CompanionVoice.Phase) {
        listening = phase == .listening
        isHidden = phase == .idle
        if isHidden || listening {
            spinner.stopAnimation(nil)
            samples = Array(repeating: 0, count: 9)
        } else { spinner.startAnimation(nil) }
        label.stringValue = listening ? "正在聆听" : phase == .requesting ? "正在准备" : "正在转写"
        needsLayout = true
        needsDisplay = true
    }

    func push(_ level: Float) {
        guard listening else { return }
        samples.removeFirst()
        samples.append(level)
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        spinner.frame = NSRect(x: bounds.midX - 40, y: bounds.midY - 8, width: 16, height: 16)
        label.frame = NSRect(x: bounds.midX - 14, y: bounds.midY - 10, width: 72, height: 20)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard listening else { return }
        Theme.secondary.setFill()
        for (index, sample) in samples.enumerated() {
            let height = 3 + CGFloat(sample) * 20
            let bar = NSRect(x: bounds.midX - 49 + CGFloat(index) * 3, y: bounds.midY - height/2, width: 2, height: height)
            NSBezierPath(roundedRect: bar, xRadius: 1, yRadius: 1).fill()
        }
    }
}
