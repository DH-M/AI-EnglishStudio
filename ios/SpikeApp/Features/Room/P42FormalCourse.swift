import Foundation
import CryptoKit

/// Read-only, offline lesson contract shared with the standalone browser experience.
struct P42FormalCourse: Decodable {
    struct Item: Decodable, Identifiable {
        let id, label, feedbackAudioID: String
        let layer: Int
        let x, y, w, h: Double
        let movable: Bool
    }
    struct Zone: Decodable, Identifiable {
        let id, destination, relation: String
        let x, y, w, h, anchorX, anchorY: Double
    }
    struct Node: Decodable, Identifiable {
        let id, group, action, target, instruction, audioID: String
        let destination, relation: String?
        let chunkIDs: [String]
        let englishHelp, chineseHelp, rangeHelp, keyword, correctFeedbackAudioID: String
    }
    struct Card: Decodable, Identifiable {
        let id, objectID, word, ipa, phonics, chinese, example, wordAudioID, exampleAudioID, knowledgeID: String
        let chunkIDs: [String]
    }
    struct Chunk: Decodable, Identifiable {
        let id, text, chinese, audioID, kind: String
    }
    struct Clip: Decodable, Identifiable {
        let id, text, path, voice, sha256: String
    }
    enum Issue: Error { case unsupported, resource }
    let schemaVersion, version: Int
    let courseID: String
    struct Preset: Decodable { let id: String, placements: [String:String] }
    let layoutPresets: [Preset]
    let objects: [Item], zones: [Zone], tasks: [Node], cards: [Card], chunks: [Chunk], audio: [Clip]
    var core: [Node] { tasks.filter { $0.group == "core" } }
    var practice: [Node] { tasks.filter { $0.group == "extension" } }
    func item(_ id: String) -> Item? { objects.first { $0.id == id } }
    func clip(_ id: String) -> Clip? { audio.first { $0.id == id } }
    func chunk(_ id: String) -> Chunk? { chunks.first { $0.id == id } }
    static func load(bundle: Bundle = .main) throws -> Self {
        guard let url = bundle.url(forResource: "course", withExtension: "json", subdirectory: "Courses/p42-formal")
        else { throw Issue.resource }
        let c = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard c.schemaVersion == 1, c.version > 0, c.core.map(\.id) == ["S04a","S04b","S04c","S05"],
              Set(c.tasks.map(\.id)).count == c.tasks.count,
              c.tasks.allSatisfy({ c.item($0.target) != nil && c.clip($0.audioID)?.text == $0.instruction &&
                  ["find","pickup","place"].contains($0.action) }) else { throw Issue.unsupported }
        return c
    }
    func bytes(for clip: Clip, bundle: Bundle = .main) -> Data? {
        let components = clip.path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count >= 2, components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\\") }),
              let last = components.last, last.hasSuffix(".m4a"),
              let url = bundle.url(forResource: String(last.dropLast(4)), withExtension:"m4a",
                  subdirectory: "Courses/" + components.dropLast().joined(separator:"/")),
              let bytes = try? Data(contentsOf:url),
              SHA256.hash(data:bytes).map({String(format:"%02x",$0)}).joined() == clip.sha256.lowercased()
        else { return nil }
        return bytes
    }
}
