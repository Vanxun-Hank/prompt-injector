import Foundation
import Darwin

/// Bind the endpoint and secret in a single device-local item. Never infer a host from key text.
struct QwenCredential: Equatable, Sendable {
    private static let service = "com.promptinjector.qwen"
    let host: String
    let key: String

    init(host: String, key: String) throws {
        guard host.wholeMatch(of: #/ws-[a-z0-9]{1,60}\.cn-beijing\.maas\.aliyuncs\.com/#) != nil,
              key.wholeMatch(of: #/sk-[A-Za-z0-9_.=-]{16,509}/#) != nil else {
            throw GenerationFailure.missingKey
        }
        self.host = host
        self.key = key
    }

    static func load() throws -> Self {
        let text = try APIKeychain.read(service: service, missing: GenerationFailure.missingKey, interactive: false)
        let parts = text.components(separatedBy: "\n")
        guard parts.count == 2 else { throw GenerationFailure.missingKey }
        return try Self(host: parts[0], key: parts[1])
    }

    static func install(host: String) throws {
        let url = OpenAIKeychain.setupFile.deletingLastPathComponent().appendingPathComponent("qwen-api-key.txt")
        try importFile(url, host: host) { credential in
            try APIKeychain.addIfAbsent(Data((credential.host + "\n" + credential.key).utf8), service: service)
            return try load()
        }
    }

    static func importFile(_ url: URL, host: String, storeAndRead: (Self) throws -> Self) throws {
        let fd = Darwin.open(url.path, O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw GenerationFailure.missingKey }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard flock(fd, LOCK_EX | LOCK_NB) == 0, fstat(fd, &info) == 0,
              info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_nlink == 1,
              info.st_mode & 0o077 == 0, (1...1024).contains(info.st_size),
              let bytes = try file.read(upToCount: 1025), bytes.count == info.st_size,
              let value = String(data: bytes, encoding: .utf8) else { throw GenerationFailure.missingKey }
        let expected = try Self(host: host, key: value.trimmingCharacters(in: .whitespacesAndNewlines))
        guard try storeAndRead(expected) == expected else { throw GenerationFailure.missingKey }
        try file.seek(toOffset: 0)
        var current = stat()
        guard lstat(url.path, &current) == 0, current.st_ino == info.st_ino, current.st_dev == info.st_dev,
              current.st_nlink == 1, try file.read(upToCount: 1025) == bytes else { throw GenerationFailure.missingKey }
        try file.truncate(atOffset: 0)
    }
}
