import XCTest
import AppKit
@testable import PromptInjector

final class InterfaceLayoutTests: XCTestCase {
    func testReadingProportionsStayContinuous() {
        XCTAssertEqual(InterfaceLayout.listWidth(820), 280)
        XCTAssertEqual(InterfaceLayout.listWidth(1099), 330)
        XCTAssertEqual(InterfaceLayout.listWidth(1100), 330)
        XCTAssertEqual(InterfaceLayout.listWidth(1800), 352)
        for width in 820...1500 {
            let a = InterfaceLayout.listWidth(CGFloat(width))
            let b = InterfaceLayout.listWidth(CGFloat(width + 1))
            XCTAssertTrue((0...1).contains(b - a))
        }
        XCTAssertEqual(InterfaceLayout.compression(720), 1)
        XCTAssertEqual(InterfaceLayout.compression(840), 0.5)
        XCTAssertEqual(InterfaceLayout.compression(960), 0)
    }

    func testSegmentsRestoreClampAndReset() {
        var state = ReadingPositions()
        state.select("first")
        XCTAssertEqual(state.switchTo(1, leaving: 236), 0)
        XCTAssertEqual(state.switchTo(2, leaving: 77), 0)
        XCTAssertEqual(state.switchTo(0, leaving: 121), 236)
        state.select("first")
        XCTAssertEqual(state.switchTo(1, leaving: 15), 77)
        state.select("second")
        XCTAssertEqual(state.switchTo(2, leaving: 0), 0)
        XCTAssertEqual(ReadingPositions.clamped(77, document: 200, viewport: 240), 0)
        XCTAssertEqual(ReadingPositions.clamped(104, document: 290, viewport: 200), 90)
    }

    @MainActor func testRowCanChangeSelectionBeforeColumnInstallation() {
        let row = PromptRow(frame: NSRect(x: 0, y: 0, width: 280, height: 44))
        row.isSelected = true
        row.hovered = true
        row.pressed = true
        row.pressed = false
        row.hovered = false
        XCTAssertTrue(row.isSelected)
        XCTAssertEqual(row.layer?.backgroundColor, Theme.selection.cgColor)
    }

    @MainActor func testActionIconsAndDisabledState() {
        let button = ActionButton(title: "保存", symbol: "checkmark", primary: true, target: nil, action: nil)
        button.icon("checkmark", "保存修改")
        XCTAssertTrue(button.title.isEmpty)
        XCTAssertEqual(button.toolTip, "保存修改")
        XCTAssertNotNil(button.image)
        button.isHighlighted = true
        XCTAssertEqual(button.layer?.backgroundColor, Theme.hex(0x4B4B4B).cgColor)
        button.isEnabled = false
        XCTAssertEqual(button.layer?.backgroundColor?.alpha, 0)
        button.textOnly("保存已确认 3 条")
        XCTAssertNil(button.image)
        XCTAssertNil(button.toolTip)
    }
}
