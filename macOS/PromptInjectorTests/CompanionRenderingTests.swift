import XCTest
@testable import PromptInjector

final class CompanionRenderingTests: XCTestCase {
    func testFramesStayInsideScreenAndRestoreCenter() {
        let external = CGRect(x: -1920, y: -180, width: 1920, height: 1024)
        let large = CompanionGeometry.clamp(CGRect(x: -2600, y: -420, width: 2010, height: 1620), to: external, compact: false)
        XCTAssertEqual(large.size, CompanionGeometry.maximum)
        XCTAssertTrue(external.contains(large))
        let tiny = CompanionGeometry.clamp(CGRect(x: 100, y: 0, width: 300, height: 200), to: external, compact: false)
        XCTAssertEqual(tiny.size, CompanionGeometry.minimum)
        XCTAssertTrue(external.contains(tiny))
        let bar = CompanionGeometry.centered(.init(width: 440, height: 96), on: external, visible: external, compact: true)
        let expanded = CompanionGeometry.centered(.init(width: 620, height: 520), on: bar, visible: external, compact: false)
        XCTAssertEqual(expanded.midX, bar.midX)
        XCTAssertEqual(expanded.midY, bar.midY)
        XCTAssertEqual(expanded.width, 620)
    }

    func testStreamingCodePreservesIndentationAndIgnoresNestedFences() {
        let input = "片段\n````swift\n  let x = 1\n```"
        let code = CompanionMarkdown.Block.code(language: "swift", body: "  let x = 1\n```")
        XCTAssertEqual(CompanionMarkdown.blocks(input), [.text("片段"), code])
        XCTAssertEqual(CompanionMarkdown.blocks(input + "\n````\n结束"), [.text("片段"), code, .text("结束")])
    }

    func testTableAndNonTableDoNotDropTokens() {
        let input = "| A | B |\n|:--|--:|\n| 中🎯 | x\\|y |\n下一行"
        XCTAssertEqual(CompanionMarkdown.blocks(input), [.table([["A", "B"], ["中🎯", "x|y"]]), .text("下一行")])
        let partial = "A | B\n-- |"
        XCTAssertEqual(CompanionMarkdown.blocks(partial), [.text(partial)])
    }
}
