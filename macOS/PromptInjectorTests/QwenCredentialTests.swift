import XCTest
@testable import PromptInjector

final class QwenCredentialTests: XCTestCase {
    private let host = "ws-sample.cn-beijing.maas.aliyuncs.com"
    private let key = "sk-ws-A.example.only.fixturekeylength"

    func testOnlyBeijingWorkspaceAndSingleKey() throws {
        for value in [host + ".example.com", "https://" + host, host + ":443", host + "/uploads",
                      "attacker@" + host, host.replacingOccurrences(of: "beijing", with: "shanghai")] {
            XCTAssertThrowsError(try QwenCredential(host: value, key: key))
        }
        XCTAssertThrowsError(try QwenCredential(host: host, key: key + "\nsecond"))
        XCTAssertThrowsError(try QwenCredential(host: host, key: ""))
    }

    func testImportOnlyClearsVerifiedUnchangedPrivateFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("input")
        let bytes = Data((key + "\n").utf8)
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: bytes, attributes: [.posixPermissions: 0o600]))
        let link = dir.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        XCTAssertThrowsError(try QwenCredential.importFile(link, host: host) { $0 })
        XCTAssertThrowsError(try QwenCredential.importFile(url, host: host) { _ in throw GenerationFailure.missingKey })
        XCTAssertThrowsError(try QwenCredential.importFile(url, host: host) { _ in try QwenCredential(host: host, key: key + "x") })
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        XCTAssertThrowsError(try QwenCredential.importFile(url, host: host) { value in
            try Data(key.utf8).write(to: url)
            return value
        })
        XCTAssertEqual(try Data(contentsOf: url), Data(key.utf8))
        try QwenCredential.importFile(url, host: host) { $0 }
        XCTAssertTrue(try Data(contentsOf: url).isEmpty)
    }
}
