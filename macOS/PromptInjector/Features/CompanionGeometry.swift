import Foundation

enum CompanionGeometry {
    static let minimum = CGSize(width: 360, height: 300)
    static let maximum = CGSize(width: 920, height: 900)
    static let compactMinimum = CGSize(width: 360, height: 96)
    static let compactMaximum = CGSize(width: 920, height: 200)

    static func clamp(_ proposed: CGRect, to visible: CGRect, compact: Bool) -> CGRect {
        let minSize = compact ? compactMinimum : minimum
        let maxSize = compact ? compactMaximum : maximum
        let size = CGSize(width: min(visible.width, maxSize.width, max(minSize.width, proposed.width)),
                          height: min(visible.height, maxSize.height, max(minSize.height, proposed.height)))
        return CGRect(origin: CGPoint(x: max(visible.minX, min(proposed.minX, visible.maxX - size.width)),
                                      y: max(visible.minY, min(proposed.minY, visible.maxY - size.height))), size: size)
    }

    static func centered(_ size: CGSize, on anchor: CGRect, visible: CGRect, compact: Bool) -> CGRect {
        clamp(CGRect(x: (anchor.midX - size.width / 2).rounded(),
                     y: (anchor.midY - size.height / 2).rounded(), width: size.width, height: size.height),
              to: visible, compact: compact)
    }
}
