import Foundation

enum P43LayoutID: String, CaseIterable, Codable {
    case morning, afternoon
    case underDesk = "under-desk-drill", writing = "writing-corner", school = "school-prep", evening = "evening-reading"
}
enum P43Strength: String, CaseIterable, Codable { case follow, trySpeaking, independent }
enum P43FreeStyle: String, CaseIterable, Codable { case solo, inspiration, rehearsal }
enum P43Length: String, CaseIterable, Codable { case word, sentence, sequence }
enum P43Node: String, Codable { case landing, s06a, s06b, s06Transfer, s07a, s07d, s07c, s07f, s08a, s08b, s08Thanks, exercise, free, recap }
enum P43Help: String, CaseIterable, Codable { case question, translation, word, starter, phrase, example, usage }
enum P43Intent: Equatable, Codable {
    case location(String), confirmLocation(String, String), requestHelp, thank
}
struct P43Scope: Equatable, Codable {
    let pageID: UUID, sessionID: UUID, attemptID: UUID
    let taskID: String, layout: P43LayoutID, layoutRevision: Int
}
struct P43Fact: Equatable, Codable, Identifiable {
    let id: UUID, scope: P43Scope, activityID: String, source: String, kind: String, phase: String
    let objectID: String?, lineID: String?, helpKind: String?, clipRef: UUID?
    let revealed: Bool, knowledgeIDs: [String], dimensions: [String]
    let occurredAtUTC: Date, learningDay: String
    var eventID: UUID { id }
}
struct P43Play: Equatable {
    let id: UUID, scope: P43Scope, lineID: String, role: String, rate: Double
}
struct P43Display: Equatable {
    let id: UUID, scope: P43Scope, lineID: String, role: String, help: P43Help?, reveals: Bool
}
struct P43Snapshot: Codable, Equatable {
    let edition: String, sessionID: UUID, attemptID: UUID, node: P43Node
    let exerciseID: String?, layout: P43LayoutID, layoutRevision: Int, objectID: String?
    let found: Bool, strength: P43Strength, source: String, facts: [P43Fact]
}
struct P43Bookmark: Codable, Equatable {
    let edition: String, topicID: String?, startIndex: Int, objectID: String?, layout: P43LayoutID, direction: Int
}
enum P43Action {
    case enterVoice, voice(P43VoiceEvent, P43Scope)
    case selectPair([String], P43Scope), previewWord(String, P43Scope)
    case startStory(P43Node), startExercise(String), startFree(topic: String?, start: Int)
    case setStrength(P43Strength), setStyle(P43FreeStyle), setLength(P43Length)
    case selectObject(String), find(String), changeLayout(P43LayoutID)
    case openHelp, help(P43Help, object: String?), closeHelp, hideExample, retry
    case continueStep, selfReport, skippedLine, skippedAct, finish
    case propose(P43Intent), confirm, repeatLast, playDemo(String), stop, setSlow(Bool)
    case beginListenOnly, playPerformance, nextPerformance, endListenOnly
    case inspire, nextSentence, saveBookmark, clearBookmark
    case carryRevealedLine(String), presented(UUID), presentedWordUsage(String,P43Scope), playModelSequence
    case linkedExample(String,P43Scope,String,UUID)
    case playbackStarted(UUID), playbackCompleted(UUID), playbackFailed(UUID)
    case clipSaved(UUID, P43Scope), clipHeard(UUID, P43Scope)
    case interrupt, leave, restoreStory(P43Snapshot), restoreBookmark(P43Bookmark)
}
enum P43Effect {
    case stop, play(P43Play), event(P43Fact), checkpoint(P43Snapshot?), bookmark(P43Bookmark?)
}
