import Foundation

struct V2EXWeeklySource: WeeklyCandidateSource {
    var session: URLSession = .shared

    func collect() async throws -> [WeeklyCandidate] {
        async let openAI = feed("openai")
        async let claude = feed("claude")
        return try await openAI + claude
    }

    private func feed(_ node: String) async throws -> [WeeklyCandidate] {
        let request = URLRequest(url: URL(string: "https://www.v2ex.com/feed/\(node).xml")!, timeoutInterval: 15)
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              response.url?.host == "www.v2ex.com" || response.url?.host == "v2ex.com" else {
            throw WeeklyDigestFailure.unreadableFeed
        }
        return try Self.parse(data)
    }

    static func parse(_ data: Data) throws -> [WeeklyCandidate] {
        guard data.count <= 2_000_000 else { throw WeeklyDigestFailure.unreadableFeed }
        let parser = XMLParser(data: data)
        let feed = Feed()
        parser.delegate = feed
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), feed.isAtom else { throw WeeklyDigestFailure.unreadableFeed }
        return feed.candidates
    }

    private final class Feed: NSObject, XMLParserDelegate {
        var isAtom = false
        var candidates: [WeeklyCandidate] = []
        private var depth = 0
        private var fields: [String: String] = [:]
        private var field: String?
        private var href: String?
        private let date = ISO8601DateFormatter()

        func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            depth += 1
            if depth == 1 { isAtom = element == "feed" && attributes["xmlns"] == "http://www.w3.org/2005/Atom" }
            if depth == 2, element == "entry" { fields = [:]; href = nil }
            guard depth == 3 else { return }
            if ["title", "published", "content"].contains(element) {
                field = element
            } else if element == "link", attributes["rel"] == nil || attributes["rel"] == "alternate" {
                href = attributes["href"]
            }
        }

        func parser(_ parser: XMLParser, foundCharacters text: String) {
            if let field { fields[field, default: ""] += text }
        }

        func parser(_ parser: XMLParser, foundCDATA data: Data) {
            self.parser(parser, foundCharacters: String(decoding: data, as: UTF8.self))
        }

        func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
            if depth == 3 { field = nil }
            if depth == 2, element == "entry", let candidate = candidate() { candidates.append(candidate) }
            depth -= 1
        }

        private func candidate() -> WeeklyCandidate? {
            guard let href, let link = URL(string: href), link.scheme == "https",
                  ["www.v2ex.com", "v2ex.com"].contains(link.host ?? ""),
                  link.user == nil, link.password == nil, link.port == nil,
                  link.path.range(of: #"^/t/[0-9]+$"#, options: .regularExpression) != nil,
                  let published = fields["published"].flatMap(date.date(from:)),
                  let title = fields["title"], !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let content = fields["content"] else { return nil }
            let body = Self.plainText(content)
            guard !body.isEmpty, let url = URL(string: "https://www.v2ex.com" + link.path) else { return nil }
            return .init(id: "v2ex:" + link.lastPathComponent, url: url, published: published,
                         platform: "V2EX", title: String(title.prefix(240)), body: String(body.prefix(1_800)))
        }

        private static func plainText(_ html: String) -> String {
            html.replacingOccurrences(of: #"(?is)<(script|style)\b[^>]*>.*?</\1\s*>"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
                .replacingOccurrences(of: "&amp;", with: "&")
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
    }
}
