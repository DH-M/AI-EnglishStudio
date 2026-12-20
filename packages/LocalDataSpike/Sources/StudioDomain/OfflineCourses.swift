import Foundation

/// Stable IDs are scoped to their pack and lesson; text, translations and positions are not identities.
public struct OfflineCourseItem: Codable, Equatable, Sendable, Identifiable {
    public let id, kind, english, helpZH: String
    public let prompt, imageID, audioID: String?
    public let options: [String]?
    public let answer: String?
}

public struct OfflineCourseLesson: Equatable, Sendable, Identifiable {
    public let packID, id, sceneID, sceneTitle, title, accent: String
    public let goal: String?
    public let items: [OfflineCourseItem]
    public init(packID: String, id: String, sceneID: String, sceneTitle: String, title: String, accent: String, goal: String?, items: [OfflineCourseItem]) {
        self.packID = packID; self.id = id; self.sceneID = sceneID; self.sceneTitle = sceneTitle
        self.title = title; self.accent = accent; self.goal = goal; self.items = items
    }
}
public enum CourseImportResult: Equatable, Sendable { case installed, updated, unchanged }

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
public protocol OfflineCourseRepository: Sendable {
    @discardableResult func importCoursePack(at root: URL) throws -> CourseImportResult
    func courseLessons() throws -> [OfflineCourseLesson]
    func courseAsset(packID: String, id: String) throws -> CourseAssetData
    func lessonProgress(packID: String, lessonID: String) throws -> Set<String>
    func markCourseItemComplete(packID: String, lessonID: String, itemID: String) throws
}
