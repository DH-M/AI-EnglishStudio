import Foundation

/// One observed change, not a language assessment. Do not put recordings or learner text in detail.
public struct ListeningFact: Sendable, Equatable {
    public let id, attemptID: UUID
    public let taskID, kind, detail, localDay, zoneID: String
    public let occurredAt: Date
    public init(id: UUID = UUID(), attemptID: UUID, taskID: String, kind: String, detail: String = "",
                occurredAt: Date = Date(), timeZone: TimeZone = .current) {
        self.id = id; self.attemptID = attemptID; self.taskID = taskID
        self.kind = kind; self.detail = detail; self.occurredAt = occurredAt
        localDay = Self.day(at: occurredAt, timeZone: timeZone); zoneID = timeZone.identifier
    }
    public static func day(at date: Date, timeZone: TimeZone = .current) -> String {
        guard date.timeIntervalSince1970.isFinite, (0..<253402300800).contains(date.timeIntervalSince1970) else { return "" }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = timeZone
        let p = cal.dateComponents([.year,.month,.day], from: date)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }
}

public struct ListeningCheckpoint: Sendable, Equatable {
    public let revision, courseVersion: Int
    public let sessionID: UUID
    public let payload: Data
    public init(revision: Int, courseVersion: Int, sessionID: UUID, payload: Data) {
        self.revision = revision; self.courseVersion = courseVersion; self.sessionID = sessionID; self.payload = payload
    }
}
public struct ListeningGrowth: Sendable, Equatable {
    public let totalXP, todayXP, sessionXP, dayNodeCount, extensionCount: Int
    public let badges, newBadges: Set<String>
    public var practiceLevel: Int { 1 + totalXP / 50 }
    public static let empty = ListeningGrowth(totalXP: 0, todayXP: 0, sessionXP: 0, dayNodeCount: 0,
                                              extensionCount: 0, badges: [], newBadges: [])
    public init(totalXP: Int, todayXP: Int, sessionXP: Int, dayNodeCount: Int, extensionCount: Int,
                badges: Set<String>, newBadges: Set<String>) {
        self.totalXP = totalXP; self.todayXP = todayXP; self.sessionXP = sessionXP
        self.dayNodeCount = dayNodeCount; self.extensionCount = extensionCount
        self.badges = badges; self.newBadges = newBadges
    }
}

public protocol ListeningRepository: Sendable {
    func listeningLoad(profileID: String) throws -> ListeningCheckpoint?
    func listeningSave(profileID: String, expected: Int, sessionID: UUID, courseVersion: Int,
                       payload: Data, facts: [ListeningFact]) throws -> Int
    func listeningGrowth(profileID: String, sessionID: UUID, day: String) throws -> ListeningGrowth
}
