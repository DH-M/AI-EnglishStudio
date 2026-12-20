import Foundation
import CryptoKit
import StudioDomain

struct PackManifest: Decodable {
    let schemaVersion, version: Int
    let id, title, language, accent, level, sourceID: String
    let sources: [Source], assets: [Asset], lessons: [Lesson]
    let itemAliases: [Alias]?
    let knowledge: [Knowledge]?
    struct Knowledge: Decodable { let id, content, meaning: String; let kind: KnowledgeKind }
    struct Source: Decodable { let id, creator, license, origin: String }
    struct Asset: Decodable { let id, path, kind, sha256, sourceID: String }
    struct Lesson: Decodable {
        let id, sceneID, sceneTitle, title: String
        let goal: String?
        let items: [OfflineCourseItem]
        func domain(packID: String, accent: String, version: Int = 1) -> OfflineCourseLesson {
            OfflineCourseLesson(packID: packID, id: id, sceneID: sceneID, sceneTitle: sceneTitle, title: title, accent: accent, goal: goal, items: items, version: version)
        }
    }
    struct Alias: Decodable { let fromLesson, fromItem, toLesson, toItem: String }
    static func decode(_ bytes: Data) throws -> Self {
        do { return try JSONDecoder().decode(Self.self, from: bytes) }
        catch let error as DecodingError {
            let path: [CodingKey]
            switch error {
            case let .keyNotFound(key, c): path = c.codingPath + [key]
            case let .typeMismatch(_, c), let .valueNotFound(_, c), let .dataCorrupted(c): path = c.codingPath
            @unknown default: path = []
            }
            let suffix = path.prefix(12).map { $0.intValue.map { "[\($0)]" } ?? String($0.stringValue.prefix(40)) }.joined(separator: ".")
            throw CoursePackIssue("invalid JSON or field", suffix.isEmpty ? "manifest" : "manifest." + suffix)
        }
    }
}

struct CourseItemKey: Hashable {
    let lesson, item: String
    init(_ lesson: String, _ item: String) { self.lesson = lesson; self.item = item }
}
struct CheckedPack {
    let manifest: PackManifest, bytes: Data, digest: String
    let media: [String: Data]
    static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    static func idOK(_ s: String) -> Bool {
        guard let first = s.utf8.first, !s.isEmpty, s.utf8.count <= 80 else { return false }
        func alnum(_ c: UInt8) -> Bool { (97...122).contains(c) || (48...57).contains(c) }
        return alnum(first) && s.utf8.allSatisfy { alnum($0) || [45,46,95].contains($0) }
    }
    static func words(_ s: String, limit: Int = 2048) -> Bool {
        !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && s.utf8.count <= limit &&
            !s.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
    static func read(_ root: URL) throws -> Self {
        let bytes = try CoursePackFiles.read(root: root, path: "manifest.json", limit: 1_048_576, at: "manifest")
        let m = try PackManifest.decode(bytes)
        func require(_ ok: Bool, _ msg: String, _ whereAt: String) throws {
            if !ok { throw CoursePackIssue(msg, whereAt) }
        }
        try require([1, 2].contains(m.schemaVersion) && m.version > 0 && m.version <= 2_147_483_647, "unsupported schema or version", "manifest")
        try require(idOK(m.id), "invalid pack ID", "manifest.id")
        let p = m.id
        try require(words(m.title) && m.language == "en" && ["en-US","en-GB"].contains(m.accent) && words(m.level, limit: 64), "invalid course metadata", p)
        try require((1...128).contains(m.sources.count) && m.assets.count <= 512 && (1...256).contains(m.lessons.count), "invalid package size", p)
        var sources = Set<String>(), paths = Set<String>(), assetKinds: [String: String] = [:]
        for (i, s) in m.sources.enumerated() {
            let loc = "\(p).sources[\(i)]"
            try require(idOK(s.id) && sources.insert(s.id).inserted && words(s.creator) && words(s.origin) && ["original", "CC0-1.0", "CC-BY-4.0", "Public-Domain-US"].contains(s.license), "invalid or duplicate source", loc)
        }
        try require(sources.contains(m.sourceID), "missing pack source", p)
        var data: [String: Data] = [:], budget = 24 * 1024 * 1024
        for (i, a) in m.assets.enumerated() {
            let loc = "\(p).assets[\(i)]"
            try require(idOK(a.id) && assetKinds[a.id] == nil && sources.contains(a.sourceID) && paths.insert(a.path.lowercased()).inserted, "invalid asset, duplicate or unknown source", loc)
            try require(["image", "audio"].contains(a.kind) && a.sha256.utf8.count == 64 && a.sha256.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }, "invalid media type or checksum", loc)
            let body = try CoursePackFiles.read(root: root, path: a.path, limit: min(budget, 8 * 1024 * 1024), at: loc)
            try require(hash(body) == a.sha256 && CoursePackFiles.signature(body, path: a.path, kind: a.kind), "media checksum or format mismatch", loc)
            budget -= body.count; data[a.id] = body; assetKinds[a.id] = a.kind
        }
        try CourseLearningMap.validate(m)
        var lessons = Set<String>(), scenes: [String: String] = [:], keys = Set<CourseItemKey>()
        let kinds = ["visual","listening","speaking","phonics","ipa","pattern","scene"]
        for (li, l) in m.lessons.enumerated() {
            try require(idOK(l.id) && idOK(l.sceneID) && lessons.insert(l.id).inserted, "invalid or duplicate lesson ID", "\(p).lessons[\(li)]")
            let loc = "\(p)/\(l.sceneID)/\(l.id)"
            try require(words(l.title) && words(l.sceneTitle) && (scenes[l.sceneID] == nil || scenes[l.sceneID] == l.sceneTitle) && (l.goal.map { words($0) } ?? true), "inconsistent unit or lesson", loc)
            scenes[l.sceneID] = l.sceneTitle
            try require((1...256).contains(l.items.count), "empty or oversized lesson", loc)
            for (i, b) in l.items.enumerated() {
                try require(idOK(b.id) && keys.insert(.init(l.id,b.id)).inserted, "duplicate or invalid block ID", "\(loc).items[\(i)]")
                let at = loc + "/" + b.id
                try require(kinds.contains(b.kind) && words(b.english) && words(b.helpZH) && (b.prompt.map { words($0) } ?? true), "unknown type or invalid text", at)
                try require((b.imageID.map { assetKinds[$0] == "image" } ?? true) && (b.audioID.map { assetKinds[$0] == "audio" } ?? true), "unknown or wrong media reference", at)
                try require((b.kind != "visual" || b.imageID != nil) && (b.kind != "listening" || b.prompt != nil), "missing visual image or listening prompt", at)
                if let options = b.options {
                    try require((2...8).contains(options.count) && options.allSatisfy { words($0, limit: 240) } &&
                        Set(options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }).count == options.count &&
                        b.answer.map(options.contains) == true && b.prompt != nil, "choice requires a prompt, distinct options and exactly one answer", at)
                } else { try require(b.answer == nil, "answer without options", at) }
            }
        }
        var from = Set<CourseItemKey>(), to = Set<CourseItemKey>()
        let aliases = m.itemAliases ?? []
        try require(aliases.count <= 4096, "too many aliases", p)
        for (i, a) in aliases.enumerated() {
            let old = CourseItemKey(a.fromLesson,a.fromItem), new = CourseItemKey(a.toLesson,a.toItem)
            try require(idOK(a.fromLesson) && idOK(a.fromItem) && !keys.contains(old) && keys.contains(new) &&
                from.insert(old).inserted && to.insert(new).inserted, "invalid or ambiguous rename", "\(p).itemAliases[\(i)]")
        }
        return Self(manifest: m, bytes: bytes, digest: hash(bytes), media: data)
    }
}
