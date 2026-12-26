import Foundation

/// AI output is data, never navigation, markup, a migration or a database identifier.
public enum AI08KnowledgeError: Error, Equatable {
    case invalidContent, unknownFormat, oversized, missingCard, staleEdit, unavailable, damaged
}

public struct AI08CardContent: Equatable, Hashable, Sendable {
    public let title: String
    public let explanation: String
    public let word: String?
    public let phrase: String?
    public let example: String?
    public let caveat: String?

    public init(title: String, explanation: String, word: String? = nil, phrase: String? = nil,
                example: String? = nil, caveat: String? = nil) throws {
        self.title = try Self.text(title, max: 100)
        self.explanation = try Self.text(explanation, max: 600)
        self.word = try word.map { try Self.text($0, max: 80) }
        self.phrase = try phrase.map { try Self.text($0, max: 180) }
        self.example = try example.map { try Self.text($0, max: 320) }
        self.caveat = try caveat.map { try Self.text($0, max: 300) }
    }

    // Plain visible text. Renderers use Text(verbatim:), never attributed HTML,
    // URL previews, markdown resource loaders or command interpretation.
    internal static func text(_ raw: String, max: Int) throws -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        guard !value.isEmpty, value.count <= max, value.utf8.count <= max * 4,
              !raw.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) ||
                  (0x202A...0x202E).contains($0.value) || (0x2066...0x2069).contains($0.value) }),
              !value.contains("<"), !value.contains(">"), !value.contains("]("),
              !value.localizedCaseInsensitiveContains("://"),
              !value.localizedCaseInsensitiveContains("data:"),
              !value.localizedCaseInsensitiveContains("javascript:") else { throw AI08KnowledgeError.invalidContent }
        return value
    }
}

public enum AI08ExtractionValidator {
    /// Only a completed extraction response may enter this boundary. Never include
    /// questions, messages, provider errors, reasoning, keys or raw response in diagnostics.
    public static func cards(from response: Data) throws -> [AI08CardContent] {
        guard response.count <= 32_768 else { throw AI08KnowledgeError.oversized }
        guard String(data: response, encoding: .utf8) != nil,
              let json = try? JSONSerialization.jsonObject(with: response),
              let envelope = json as? [String: Any], Set(envelope.keys) == Set(["cards"]),
              let rows = envelope["cards"] as? [Any], rows.count <= 3 else { throw AI08KnowledgeError.unknownFormat }
        let allowed = Set(["title", "explanation", "word", "phrase", "example", "caveat"])
        return try rows.map { raw in
            guard let row = raw as? [String: Any], Set(row.keys).isSubset(of: allowed),
                  row.values.allSatisfy({ $0 is String }),
                  let title = row["title"] as? String, let explanation = row["explanation"] as? String else {
                throw AI08KnowledgeError.unknownFormat
            }
            return try AI08CardContent(title: title, explanation: explanation, word: row["word"] as? String,
                                       phrase: row["phrase"] as? String, example: row["example"] as? String,
                                       caveat: row["caveat"] as? String)
        }
    }
}

public struct AI08KnowledgeContext: Sendable {
    public static let none = Self(source: nil)
    private let source: KnowledgeSourceV1?
    private let visibleExcerpt: String?
    // Built solely by a trusted local matcher against an already displayed item.
    // No matching by spelling and no ability for model output to supply an ID.
    private let trustedMatches: [AI08CardContent: String]
    public init(source: KnowledgeSourceV1?, visibleExcerpt: String? = nil,
                trustedMatches: [AI08CardContent: String] = [:]) {
        self.source = source
        self.visibleExcerpt = visibleExcerpt.flatMap { try? AI08CardContent.text($0, max: 600) }
        self.trustedMatches = trustedMatches
    }
    internal func provenance(for content: AI08CardContent) -> (KnowledgeSourceV1?, String?) {
        guard let s = source else { return (nil, nil) }
        let verifiedID = trustedMatches[content].flatMap { match in match == s.knowledgeID ? match : nil }
        return (KnowledgeSourceV1(courseID: s.courseID, courseVersion: s.courseVersion,
                                  sceneID: s.sceneID, knowledgeID: verifiedID), visibleExcerpt)
    }
}

public enum AI08SaveOutcome: Equatable, Sendable {
    case saved(Int), noNewCards, alreadyHandled
}

@MainActor public protocol AI08ExtractionSink: AnyObject {
    var canPersistExtraction: Bool { get }
    func acceptExtraction(sessionID: UUID, response: Data, context: AI08KnowledgeContext,
                          createdAt: Date) throws -> AI08SaveOutcome
}

public extension AI08ExtractionSink {
    var canPersistExtraction: Bool { true }
}
