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
    let wordTasks: [Node]
    let placementFeedback: [String:[String:String]]
    let translations: [String:String]
    var allNodes: [Node] { tasks + wordTasks }
    var core: [Node] { tasks.filter { $0.group == "core" } }
    var practice: [Node] { tasks.filter { $0.group == "extension" } }
    /// Credit only actual card/clip exposure on this attempt. A location (e.g. the desk
    /// in S05) can disclose the answer just as much as the moved object (the book).
    func textApplies(_ english:String,to t:Node) -> Bool {
        let words = Set(english.lowercased().split(whereSeparator:{ !$0.isLetter }).map(String.init))
        return words.contains(t.target) || t.destination.map { words.contains($0) } == true
    }
    func cardApplies(_ objectID:String,to node:Node?) -> Bool {
        guard let t=node else { return false }
        if objectID == t.target || objectID == t.destination { return true }
        guard let card=cards.first(where:{ $0.objectID == objectID }) else { return false }
        let material=[card.word,card.example]+card.chunkIDs.compactMap { chunk($0)?.text }
        return material.contains(where:{ textApplies($0,to:t) })
    }
    func item(_ id: String) -> Item? { objects.first { $0.id == id } }
    func clip(_ id: String) -> Clip? { audio.first { $0.id == id } }
    func chunk(_ id: String) -> Chunk? { chunks.first { $0.id == id } }
    static func load(bundle: Bundle = .main) throws -> Self {
        guard let url = bundle.url(forResource: "course", withExtension: "json", subdirectory: "Courses/p42-formal")
        else { throw Issue.resource }
        let c = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard c.schemaVersion == 1, c.version > 0, c.core.map(\.id) == ["S04a","S04b","S04c","S05"],
              Set(c.allNodes.map(\.id)).count == c.allNodes.count,
              Set(c.wordTasks.map(\.target)) == Set(c.objects.map(\.id)), c.wordTasks.count == 6,
              c.wordTasks.allSatisfy({ $0.group == "word" && $0.action == "find" && $0.instruction.lowercased().trimmingCharacters(in: .punctuationCharacters) == $0.target && c.clip($0.audioID)?.voice.lowercased().contains("sam") == true }),
              c.allNodes.allSatisfy({ c.item($0.target) != nil && c.clip($0.audioID)?.text == $0.instruction &&
                  ["find","pickup","place"].contains($0.action) }) else { throw Issue.unsupported }
        return c
    }
    /// Challenge eligibility is stricter than general playback, which may offer an explicit
    /// installed-voice fallback. Check each required bundled clip once per deck request.
    func availableChallengeIDs(_ known:Set<String>, bundle:Bundle = .main) -> Set<String> {
        var cache:[String:Bool] = [:]
        func installed(_ id:String) -> Bool {
            if let hit=cache[id] {return hit}
            let ok = clip(id).flatMap { bytes(for:$0,bundle:bundle) } != nil
            cache[id]=ok; return ok
        }
        guard objects.allSatisfy({installed($0.feedbackAudioID)}) else {return []}
        return Set(allNodes.filter{ t in
            known.contains(t.id) && installed(t.audioID) && installed(t.correctFeedbackAudioID) &&
            t.chunkIDs.allSatisfy { id in chunk(id).map { installed($0.audioID) } == true }
        }.map(\.id))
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
