import AppKit
import XCTest
@testable import PromptInjector

final class CategoryAlignmentTests: XCTestCase {
    @MainActor func testCardDotMatchesVisibleGlyphs() throws {
        _ = NSApplication.shared
        let card = ManagementCard()
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 376, height: 178),
                            styleMask: .borderless, backing: .buffered, defer: false)
        for category in PromptCategory.initial {
            let value = PromptSummary(id: "fixture", categoryID: category.id, title: "标题", summary: "简述")
            card.set(.init(summary: value, source: ""), categories: PromptCategory.initial)
            host.contentView = card.view
            card.viewDidLayout()
            card.view.layoutSubtreeIfNeeded()
            let rect = NSRect(x: 0, y: 0, width: 152, height: 40)
            let bitmap = try XCTUnwrap(card.view.bitmapImageRepForCachingDisplay(in: rect))
            card.view.cacheDisplay(in: rect, to: bitmap)
            let scale = CGFloat(bitmap.pixelsWide) / rect.width
            // Compare ink to the bright core, excluding the diffuse halo and the card border.
            func center(_ range: Range<Int>, threshold: CGFloat) throws -> CGFloat {
                let columns = Int(CGFloat(range.lowerBound) * scale)..<Int(CGFloat(range.upperBound) * scale)
                let rows = (0..<bitmap.pixelsHigh).filter { y in
                    columns.contains { x in
                        guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                        return max(c.redComponent, c.greenComponent, c.blueComponent) > threshold
                    }
                }
                return CGFloat(try XCTUnwrap(rows.first) + XCTUnwrap(rows.last) + 1) / (2 * scale)
            }
            let core = try center(19..<31, threshold: 0.73)
            let ink = try center(36..<120, threshold: 0.42)
            XCTAssertEqual(core, ink, accuracy: 1, category.id)
        }
    }
}
