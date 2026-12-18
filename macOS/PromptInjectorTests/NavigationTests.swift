import XCTest
import AppKit
import CoreText
@testable import PromptInjector

final class NavigationTests: XCTestCase {
    @MainActor func testAppIconHasTransparentCanvasOutsideDarkTile() throws {
        let image = try XCTUnwrap(DesignAssets.image("AppIcon", template: false))
        let bitmap = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        for (x, y) in [(0, 0), (0.5, 0), (1, 0), (0, 0.5), (1, 0.5), (0, 1), (0.5, 1), (1, 1)] {
            let color = try XCTUnwrap(bitmap.colorAt(x: Int(x * Double(bitmap.pixelsWide - 1)), y: Int(y * Double(bitmap.pixelsHigh - 1))))
            XCTAssertLessThan(color.alphaComponent, 0.01, "Outer canvas must be transparent")
        }
        XCTAssertGreaterThan(try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)).alphaComponent, 0.95)
    }

    @MainActor func testIconAndVisibleTextShareCenterline() {
        func inkCenter(_ field: NSTextField, in parent: NSView, text: String) -> CGFloat {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: field.font!]))
            let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            let fromTop = field.firstBaselineOffsetFromTop - ink.midY
            return parent.isFlipped ? field.frame.minY + fromTop : field.frame.maxY - fromTop
        }
        let row = PromptCell(frame: NSRect(x: 0, y: 0, width: 326, height: 44))
        row.category = true; row.title.stringValue = "需求对接"; row.count.stringValue = "12"; row.layout()
        XCTAssertEqual(inkCenter(row.title, in: row, text: row.title.stringValue), row.chevron.frame.midY, accuracy: 1)
        XCTAssertEqual(inkCenter(row.count, in: row, text: row.count.stringValue), row.chevron.frame.midY, accuracy: 1)
        let search = SearchBox(); search.frame = NSRect(x: 0, y: 0, width: 360, height: 40); search.layout()
        let icon = search.subviews.compactMap { $0 as? NSImageView }.first!
        XCTAssertEqual(inkCenter(search.field, in: search, text: "搜索标题和简述"), icon.frame.midY, accuracy: 1)
    }

    @MainActor func testRowSpacingDoesNotSelectCompactTextLayout() {
        let row = PromptCell(frame: NSRect(x: 0, y: 0, width: 570, height: 72))
        row.title.stringValue = "标题"; row.summary.stringValue = "简述"; row.layout()
        XCTAssertEqual(row.summary.maximumNumberOfLines, 1)
        func inkRect(_ field: NSTextField) -> NSRect {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: field.stringValue, attributes: [.font: field.font!]))
            let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            return ink.offsetBy(dx: field.frame.minX, dy: field.frame.maxY - field.firstBaselineOffsetFromTop)
        }
        XCTAssertEqual(inkRect(row.title).union(inkRect(row.summary)).midY, row.chevron.frame.midY, accuracy: 1)
    }

    @MainActor func testDrawnLabelsCenterVisibleInkInBothCoordinateDirections() throws {
        for flipped in [false, true] {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 160, pixelsHigh: 44, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 640, bitsPerPixel: 32))
            let graphics = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
            graphics.cgContext.clear(NSRect(x: 0, y: 0, width: 160, height: 44))
            NSGraphicsContext.saveGraphicsState()
            if flipped { graphics.cgContext.translateBy(x: 0, y: 44); graphics.cgContext.scaleBy(x: 1, y: -1) }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: graphics.cgContext, flipped: flipped)
            Theme.drawLine("需求对接 12", font: .systemFont(ofSize: 13), color: .white, in: NSRect(x: 10, y: 0, width: 140, height: 44))
            NSGraphicsContext.restoreGraphicsState()
            let rows = (0..<44).filter { y in (0..<160).contains { x in (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 } }
            XCTAssertFalse(rows.isEmpty)
            if let first = rows.first, let last = rows.last { XCTAssertEqual(CGFloat(first + last + 1) / 2, 22, accuracy: 1) }
        }
    }

    @MainActor func testLongReadingDocumentCanScrollToEndAndReflowAtMinimumWidth() throws {
        let view = ManagementLibraryView(frame: NSRect(x: 0, y: 0, width: 1160, height: 816))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        view.presentation = .detail
        view.layoutSubtreeIfNeeded()
        let prompt = String(repeating: "长文与换行\n", count: 1500) + "最后一行😀"
        let entry = PromptEntry(id: "long", categoryID: "coding", title: "阅读", summary: "",
                                originalExperience: "", source: "", explanation: "", prompt: prompt)
        view.setEntry(entry)
        let text = view.document.text
        XCTAssertTrue(text.isSelectable)
        XCTAssertFalse(text.isEditable)
        text.scrollToEndOfDocument(nil)
        XCTAssertGreaterThan(view.scroll.contentView.bounds.minY, 0)
        text.selectAll(nil)
        XCTAssertEqual(text.selectedRange().length, prompt.utf16.count)
        view.frame.size.width = 820
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(text.frame.width, view.scroll.contentSize.width, accuracy: 1)
        XCTAssertEqual(text.string, prompt)
    }

    @MainActor func testManagementReadingLayersKeepVerbatimFieldsAndControlsVisible() {
        let entry = PromptEntry(id: "reading", categoryID: "coding", title: String(repeating: "长标题", count: 30), summary: String(repeating: "使用条件", count: 60), originalExperience: "作者原句\n保留空格 😀", source: "作者 https://example.com/original", explanation: "仅在原条件内适用。", prompt: "完整 Prompt\n\n不改换行😀")
        for size in [NSSize(width: 1160, height: 816), NSSize(width: 820, height: 576)] {
            let view = ManagementLibraryView(frame: NSRect(origin: .zero, size: size)); view.categories = PromptCategory.initial
            view.setEntry(entry); view.layoutSubtreeIfNeeded()
            XCTAssertEqual(view.document.text.string, entry.prompt)
            XCTAssertLessThanOrEqual(view.heading.frame.height, 64)
            XCTAssertGreaterThanOrEqual(view.segments.frame.minY, view.summary.frame.maxY + 24)
            XCTAssertLessThanOrEqual(view.scroll.frame.maxY + 24, view.copyButton.frame.minY)
            XCTAssertLessThanOrEqual(view.document.text.frame.width, 640)
            view.segments.buttons[1].performClick(nil)
            XCTAssertEqual(view.document.text.string, entry.source + "\n\n" + entry.originalExperience)
            let source = view.document.text.attributedString()
            XCTAssertNotNil(source.attribute(.link, at: (source.string as NSString).range(of: "https").location, effectiveRange: nil))
            view.segments.buttons[2].performClick(nil)
            XCTAssertEqual(view.document.text.string, entry.explanation)
            view.setEntry(entry)
            XCTAssertEqual(view.segments.selectedIndex, 2)
            view.setEntry(nil)
            XCTAssertEqual(view.segments.selectedIndex, 0)
            XCTAssertFalse(view.copyButton.isEnabled)
        }
    }

    @MainActor func testGrowingCategoriesCycleColorsAndScrollWithoutMovingNavigation() throws {
        let categories = PromptCategory.initial + (6...26).map { PromptCategory(id: "category-\($0)", name: "新增分类 \($0)", symbol: "folder") }
        for i in categories.indices { XCTAssertEqual(Theme.categoryColor(categories[i].id, in: categories), Theme.categoryColor(categories[i % 15].id, in: categories)) }
        XCTAssertEqual(DesignAssets.categoryDot(categories[15].id, in: categories).tiffRepresentation, DesignAssets.categoryDot(categories[0].id, in: categories).tiffRepresentation)
        let root = ManagementRoot(frame: NSRect(x: 0, y: 0, width: 1100, height: 720))
        root.setCategories(categories); root.layoutSubtreeIfNeeded()
        let navigation = root.all.frame
        let last = try XCTUnwrap(root.categoryItems.last), scroll = try XCTUnwrap(last.enclosingScrollView)
        last.scrollToVisible(last.bounds)
        XCTAssertGreaterThan(scroll.contentView.bounds.minY, 0)
        XCTAssertEqual(root.all.frame, navigation)
        XCTAssertTrue(scroll.documentVisibleRect.contains(last.frame))
        XCTAssertLessThan(root.stats.frame.maxY, scroll.frame.minY)
    }

    func testBackRestoresIndependentSelectionAndScroll() {
        var state = NavigationState()
        state.remember(selection: 2, scrollY: 40)
        state.open(.entries("debugging"))
        state.remember(selection: 1, scrollY: 88)
        state.open(.detail("debugging", "debug-hypotheses"))
        state.remember(selection: 0, scrollY: 250)
        XCTAssertTrue(state.back())
        XCTAssertEqual(state.restored.selection, 1)
        XCTAssertEqual(state.restored.scrollY, 88)
        XCTAssertTrue(state.back())
        XCTAssertEqual(state.restored.selection, 2)
        XCTAssertEqual(state.restored.scrollY, 40)
        XCTAssertFalse(state.back())
    }

    func testSeedContentHasDistinctIDsAndRequiredFields() throws {
        let entries = try PromptSeed.entries()
        XCTAssertEqual(Set(entries.map(\.id)).count, entries.count)
        for category in PromptCategory.initial { XCTAssertFalse(entries.filter { $0.categoryID == category.id }.isEmpty) }
        for entry in entries {
            XCTAssertFalse(entry.summary.isEmpty)
            XCTAssertFalse(entry.originalExperience.isEmpty)
            XCTAssertFalse(entry.source.isEmpty)
            XCTAssertFalse(entry.prompt.isEmpty)
        }
    }

    @MainActor func testLauncherTintAllowsBackdropUntilTransparencyIsReduced() throws {
        let surface = MaterialSurface(frame: .zero)
        for contrast in [false, true] {
            surface.applyAccessibilityAppearance(reduceTransparency: true, increaseContrast: contrast)
            XCTAssertTrue(surface.material.isHidden)
            XCTAssertEqual(surface.tint.layer?.backgroundColor?.alpha, 1)
            surface.applyAccessibilityAppearance(reduceTransparency: false, increaseContrast: contrast)
            XCTAssertFalse(surface.material.isHidden)
            XCTAssertEqual(surface.material.blendingMode, .behindWindow)
            XCTAssertLessThan(try XCTUnwrap(surface.tint.layer?.backgroundColor?.alpha), 1)
        }
    }

    @MainActor func testDetailFormatsOnlyTheVisibleSegmentAndReloadsEdits() {
        func entry(_ experience: String) -> PromptEntry {
            PromptEntry(id: "same", categoryID: "coding", title: "标题", summary: "", originalExperience: experience,
                        source: "来源", explanation: "", prompt: "第一行\n\n最后一行\n")
        }
        let view = DetailDocument(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        view.setEntry(entry("旧原文"))
        XCTAssertEqual(view.activeTextView.string, entry("").prompt)
        view.segments.buttons[1].performClick(nil)
        XCTAssertEqual(view.activeTextView.string, "旧原文")
        XCTAssertTrue(view.promptTextView.string.isEmpty)
        view.setEntry(entry("更新原文"))
        XCTAssertEqual(view.activeTextView.string, "更新原文")
        let experience = view.activeTextView
        view.segments.buttons[0].performClick(nil)
        XCTAssertTrue(experience.string.isEmpty)
        XCTAssertEqual(view.promptTextView.string, entry("").prompt)
    }

    @MainActor func testSegmentMeasurementTracksWidthTypographyAndEdits() throws {
        let text = String(repeating: "一段要折行的正文，\(String(repeating: "宽", count: 30))。\n", count: 120)
        func entry(_ prompt: String) -> PromptEntry {
            .init(id: "same", categoryID: "coding", title: "标题", summary: "",
                  originalExperience: "另一段", source: "", explanation: "", prompt: prompt)
        }
        let detail = DetailDocument(frame: NSRect(x: 0, y: 0, width: 560, height: 380))
        detail.setEntry(entry(text))
        let wide = detail.promptTextView.frame.height
        let promptLayout = try XCTUnwrap(detail.promptTextView.layoutManager)
        let scroll = detail.bodyScroll
        scroll.restoreReadingPosition(215)
        func toggle(_ i: Int) {
            detail.segments.selectedIndex = i
            detail.segments.onSelect?(i)
        }
        toggle(1)
        XCTAssertEqual(detail.activeTextView.string, "另一段")
        toggle(0)
        XCTAssertTrue(detail.promptTextView.layoutManager === promptLayout)
        XCTAssertTrue(detail.promptTextView.isSelectable)
        XCTAssertFalse(detail.promptTextView.isEditable)
        XCTAssertEqual(detail.promptTextView.frame.height, wide)
        XCTAssertEqual(scroll.contentView.bounds.minY, 215, accuracy: 1)
        toggle(1)
        detail.arrange(width: 310, height: 240)
        toggle(0)
        XCTAssertGreaterThan(detail.promptTextView.frame.height, wide)
        detail.compact = true
        let reference = DetailDocument(frame: detail.frame)
        reference.compact = true
        reference.setEntry(entry(text))
        XCTAssertEqual(detail.promptTextView.frame.height, reference.promptTextView.frame.height)
        let view = detail.promptTextView
        let layout = try XCTUnwrap(view.layoutManager)
        let container = try XCTUnwrap(view.textContainer)
        layout.ensureLayout(for: container)
        XCTAssertEqual(view.frame.height, ceil(layout.usedRect(for: container).height) + 2, accuracy: 1)
        toggle(1)
        detail.setEntry(entry("已编辑"))
        toggle(0)
        XCTAssertEqual(view.string, "已编辑")
        XCTAssertLessThan(view.frame.height, 40)
        XCTAssertEqual(scroll.contentView.bounds.minY, 0)
    }

    @MainActor func testOnlyFencedCodeUsesMonospacedFont() {
        let entry = PromptEntry(id: "test", categoryID: "coding", title: "中文标题", summary: "说明", originalExperience: "原文", source: "测试", explanation: "解释", prompt: "普通文字\n```swift\nlet value = 1\n```\n继续说明")
        let view = DetailDocument(frame: NSRect(x: 0, y: 0, width: 360, height: 300))
        view.setEntry(entry)
        let rendered = view.promptTextView.attributedString()
        let text = rendered.string as NSString
        for sample in ["普通文字", "继续说明"] {
            let font = rendered.attribute(.font, at: text.range(of: sample).location, effectiveRange: nil) as! NSFont
            XCTAssertFalse(font.fontDescriptor.symbolicTraits.contains(.monoSpace))
        }
        let font = rendered.attribute(.font, at: text.range(of: "let value").location, effectiveRange: nil) as! NSFont
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.monoSpace))
    }

    @MainActor func testLongTitleDoesNotPaintBehindDetailControls() {
        let entry = PromptEntry(id: "long", categoryID: "coding", title: String(repeating: "中文长标题与 Identifier 边界检查", count: 10), summary: "", originalExperience: "原文", source: "来源", explanation: "解释", prompt: "正文")
        let view = DetailDocument(frame: NSRect(x: 0, y: 0, width: 326, height: 170))
        view.setEntry(entry); view.arrange(width: 326, height: 170)
        let container = view.heading.textContainer!
        view.heading.layoutManager?.ensureLayout(for: container)
        XCTAssertLessThanOrEqual(view.heading.layoutManager!.usedRect(for: container).height, view.heading.bounds.height)
        XCTAssertGreaterThanOrEqual(view.segments.frame.minY, view.heading.frame.maxY + 8)
    }

    @MainActor func testPermissionFailureDisablesInsertionAndPreservesCopy() {
        let view = LauncherView(library: PromptLibrary(entries: []))
        view.showFeedback("需要辅助功能权限。", error: true, permission: true, persist: true)
        XCTAssertFalse(view.insertButton.isEnabled)
        XCTAssertTrue(view.copyButton.isEnabled)
        view.showFeedback("复制失败，请重试。", error: true)
        XCTAssertFalse(view.insertButton.isEnabled)
        view.setInsertionFailure(nil)
        XCTAssertTrue(view.feedback.isHidden)
        view.showFeedback("使用记录未保存。", error: true)
        XCTAssertTrue(view.insertButton.isEnabled)
        view.setInsertionFailure(.targetLost)
        XCTAssertFalse(view.insertButton.isEnabled)
        view.setInsertionFailure(nil)
        XCTAssertTrue(view.insertButton.isEnabled)
    }
}
