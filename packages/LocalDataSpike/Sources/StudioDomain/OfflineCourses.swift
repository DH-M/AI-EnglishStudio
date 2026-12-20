import Foundation

/// Stable IDs are scoped to their pack and lesson; text, translations and positions are not identities.
public struct OfflineCourseItem: Codable, Equatable, Sendable, Identifiable {
    public let id, kind, english, helpZH: String
    // nil only for legacy schema-1 packs; never infer historical knowledge from text.
    public let mode: CourseActivityMode?
    public let knowledgeIds: [String]?
    public let dimensions: [AbilityDimension]?
    public let requiresPlayback: Bool?
    public var needsCompletedPlayback: Bool {
        if requiresPlayback == true || kind == "listening" { return true }
        guard mode == .understand || mode == .recognize else { return false }
        return dimensions?.contains(where: { $0 == .listeningComprehension || $0 == .soundDiscrimination }) == true
    }
    public let prompt, imageID, audioID: String?
    public let options: [String]?
    public let answer: String?
}

public struct OfflineCourseLesson: Equatable, Sendable, Identifiable {
    public let packID, id, sceneID, sceneTitle, title, accent: String
    public let version: Int
    public let goal: String?
    public let items: [OfflineCourseItem]
    public init(packID: String, id: String, sceneID: String, sceneTitle: String, title: String, accent: String, goal: String?, items: [OfflineCourseItem], version: Int = 1) {
        self.version = version
        self.packID = packID; self.id = id; self.sceneID = sceneID; self.sceneTitle = sceneTitle
        self.title = title; self.accent = accent; self.goal = goal; self.items = items
    }
}
public enum CourseImportResult: Equatable, Sendable { case installed, updated, unchanged, repaired }

public struct OfflineCourseCatalog: Sendable {
    public let lessons: [OfflineCourseLesson]
    public let issues: [CoursePackIssue]
    public init(lessons: [OfflineCourseLesson], issues: [CoursePackIssue]) {
        self.lessons = lessons; self.issues = issues
    }
}

/// A bounded, validated snapshot of authored media. Never a personal recording or network URL.
public struct CourseAssetData: Sendable {
    public let kind: String
    public let data: Data
    public init(kind: String, data: Data) { self.kind = kind; self.data = data }
}
public struct CoursePackIssue: Error, LocalizedError, Equatable, Sendable {
    public let code, location: String
    public init(_ code: String, _ location: String) { self.code = code; self.location = location }
    public var errorDescription: String? { "\(location): \(code)" }
}
public protocol OfflineCourseRepository: CourseEvidenceRepository {
    @discardableResult func importCoursePack(at root: URL) throws -> CourseImportResult
    func courseLessons() throws -> [OfflineCourseLesson]
    func courseCatalog() throws -> OfflineCourseCatalog
    func courseAsset(packID: String, id: String) throws -> CourseAssetData
    func lessonProgress(packID: String, lessonID: String) throws -> Set<String>
    func markCourseItemComplete(packID: String, lessonID: String, itemID: String) throws
}
