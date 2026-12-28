import AVFoundation
import Darwin
import Foundation
import StudioData
import StudioDomain

/// Only this composition adapter knows both app-private paths. No database is
/// opened, directory created, permission requested or learner data enumerated by init.
actor StudioWorkspace {
    enum Issue: Error { case unsafeLocation, missing, invalidClip, conflictingCopy, fixture }
    struct Report: Equatable, Sendable {
        let profiles, knowledge, courses, captures, events, assessments, reviews: Int
        let dimensions: [String]
        let checkedAudioBytes: Int
        var complete: Bool {
            profiles == 1 && knowledge == 3 && courses == 1 && captures == 1 && events == 6 &&
                assessments == 6 && reviews == 1 &&
                Set(dimensions) == Set(["visualComprehension", "readingComprehension", "listeningComprehension",
                                        "speaking", "spelling", "sceneUse"]) && checkedAudioBytes > 0
        }
    }

    private let support: @Sendable () throws -> URL
    private let sample: @Sendable () throws -> Data
    init(support: @escaping @Sendable () throws -> URL = {
        guard let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { throw Issue.unsafeLocation }
        return u
    }, sample: @escaping @Sendable () throws -> Data = {
        guard let u = Bundle.main.url(forResource: "tone", withExtension: "m4a", subdirectory: "Courses/p1-probe")
        else { throw Issue.fixture }
        return try Data(contentsOf: u)
    }) {
        self.support = support
        self.sample = sample
    }

    private var courses: StudioDatabase?
    private var seenStarter = false

    // Lazy access: presenting another feature does not open or migrate the user's store.
    private func courseStore() throws -> StudioDatabase {
        if let courses { return courses }
        guard let root = try folder(fixture: false, create: true) else { throw Issue.unsafeLocation }
        let db = try StudioDatabase(fileURL: root.appendingPathComponent("studio.sqlite"), courseOnly: true)
        courses = db
        return db
    }

    /// User-initiated AI configuration only. Keeps the product's own metadata away
    /// from the isolated configuration probe, exports and learner transcripts.
    func assistantConfigurationDirectory() throws -> URL {
        guard let root = try folder(fixture: false, create: true) else { throw Issue.unsafeLocation }
        return root
    }

    func personalKnowledgeDatabase() throws -> StudioDatabase {
        let db = try courseStore()
        try db.enablePersonalKnowledge()
        return db
    }

    func speakingReadStore() throws -> StudioDatabase? {try listeningReadStore()}
    func speakingStore() throws -> StudioDatabase {
        let db=try courseStore();try db.enableSpeaking();return db
    }
    func speakingMediaDirectory(create:Bool=true) throws -> URL {
        guard let root=try folder(fixture:false,create:create) else {throw Issue.unsafeLocation}
        return root.appendingPathComponent("SpeakingMedia",isDirectory:true)
    }
    struct Catalog: Sendable {
        let lessons: [OfflineCourseLesson]
        let notice: String?
    }

    func courseCatalog() throws -> Catalog {
        let db = try courseStore()
        var notice: String?
        if !seenStarter {
            do {
                guard let url = Bundle.main.url(forResource: "manifest", withExtension: "json",
                                                subdirectory: "Courses/starter-en") else { throw Issue.fixture }
                _ = try db.importCoursePack(at: url.deletingLastPathComponent())
                seenStarter = true
            } catch {
                // A newer installed pack always wins. A broken bundled upgrade must
                // neither remove nor hide an already usable previous version.
                if let issue = error as? CoursePackIssue, issue.code == "downgrade" {
                    seenStarter = true
                } else {
                    notice = "Could not load the built-in course. Existing lessons were kept."
                }
            }
        }
        let catalog = try db.courseCatalog()
        // Cap diagnostic text from imported packs; do not show filenames, paths or SQLite errors.
        let firstIssues = catalog.issues.prefix(3).map { "\($0.location): \($0.code)." }
        let more = catalog.issues.count > firstIssues.count ? " Other course packs also need attention." : ""
        let packNotice = firstIssues.isEmpty ? nil :
            firstIssues.joined(separator: " ") + more + " Reimport the exact same course release to repair local media."
        let messages = [notice, packNotice].compactMap { $0 }
        return Catalog(lessons: catalog.lessons, notice: messages.isEmpty ? nil : messages.joined(separator: " "))
    }

    func importLocalCourse(at directory: URL) throws -> CourseImportResult {
        // URL is selected explicitly with Files; permission is transient.
        let granted = directory.startAccessingSecurityScopedResource()
        defer { if granted { directory.stopAccessingSecurityScopedResource() } }
        return try courseStore().importCoursePack(at: directory)
    }
    func completedCourseItems(pack: String, lesson: String) throws -> Set<String> {
        try courseStore().lessonProgress(packID: pack, lessonID: lesson)
    }
    func completeCourseItem(pack: String, lesson: String, item: String) throws {
        try courseStore().markCourseItemComplete(packID: pack, lessonID: lesson, itemID: item)
    }
    func recordCourseFact(_ fact: CourseFact) throws {
        try courseStore().recordCourseFact(fact)
    }
    func courseMedia(pack: String, id: String) throws -> Data {
        try courseStore().courseAsset(packID: pack, id: id).data
    }

    // Merely reading formal listening never creates or migrates storage. Reuse an
    // already-open store when available; otherwise preflight a read-only connection.
    private func listeningReadStore() throws -> StudioDatabase? {
        if let courses { return courses }
        guard let root = try folder(fixture: false, create: false) else { return nil }
        let url = root.appendingPathComponent("studio.sqlite")
        guard try Self.attributes(url) != nil else { return nil }
        return try StudioDatabase(readOnlyFileURL: url)
    }

    func listeningLoad() throws -> ListeningCheckpoint? {
        try listeningReadStore()?.listeningLoad()
    }

    func listeningSave(expected: Int, sessionID: UUID, courseVersion: Int, payload: Data,
                       facts: [ListeningFact]) throws -> Int {
        try courseStore().listeningSave(expected: expected, sessionID: sessionID,
                                       courseVersion: courseVersion, payload: payload, facts: facts)
    }

    func listeningPracticedTaskIDs(validTaskIDs: Set<String>) throws -> Set<String> {
        try listeningReadStore()?.listeningPracticedTaskIDs(validTaskIDs: validTaskIDs) ?? []
    }

    func recordRoomExploration(objectID:String,courseVersion:Int,at:Date,eventID:UUID) throws {
        try courseStore().recordRoomExploration(objectID:objectID,courseVersion:courseVersion,at:at,eventID:eventID)
    }

    func listeningReviewQueue(validTaskIDs: Set<String>) throws -> [ListeningReviewItem] {
        try listeningReadStore()?.listeningReviewQueue(validTaskIDs: validTaskIDs) ?? []
    }

    func listeningGrowth(sessionID: UUID, day: String) throws -> ListeningGrowth {
        try listeningReadStore()?.listeningGrowth(sessionID: sessionID, day: day) ?? .empty
    }

    /// Distinct durable store; never put synthetic profile/event data in production.
    private func folder(fixture: Bool, create: Bool) throws -> URL? {
        let base = try support().standardizedFileURL
        guard base.isFileURL else { throw Issue.unsafeLocation }
        let r = base.appendingPathComponent(fixture ? "EnglishStudioP2Validation" : "EnglishStudio", isDirectory: true)
        for u in [base, r] {
            if let attributes = try Self.attributes(u) {
                guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw Issue.unsafeLocation }
            } else if create {
                try FileManager.default.createDirectory(at: u, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700, .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            } else { return nil }
        }
        if create {
            var url = r
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
            guard try URL(fileURLWithPath: r.path).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
            else { throw Issue.unsafeLocation }
        }
        return r
    }

    private static func attributes(_ url: URL) throws -> [FileAttributeKey: Any]? {
        do { return try FileManager.default.attributesOfItem(atPath: url.path) }
        catch let e as CocoaError where e.code == .fileNoSuchFile || e.code == .fileReadNoSuchFile {
            return nil
        }
    }

    /// This only writes/reuses reserved keys in the *separate* validation store.
    func seedFixture() throws -> Report {
        guard let r = try folder(fixture: true, create: true) else { throw Issue.unsafeLocation }
        let db = try StudioDatabase(fileURL: r.appendingPathComponent("studio.sqlite"))
        try db.writeValidationFixture()
        let media = StudioAudioRepository(database: db, mediaRoot: r.appendingPathComponent("P2Media"))
        _ = try media.reconcile()
        let bytes = try sample()
        let originals = try media.assets(for: "fixture-capture").filter { $0.kind == .original }
        if originals.isEmpty {
            _ = try media.attach(bytes: bytes, to: "fixture-capture", kind: .original, format: .m4a,
                                 durationMillis: 500, now: 1_700_000_000_000)
        } else {
            guard originals.count == 1, try media.verifiedBytes(id: originals[0].id) == bytes else { throw Issue.fixture }
        }
        guard let report = try readFixture(), report.complete else { throw Issue.fixture }
        return report
    }

    /// Strict read path on a fresh install: do not create a DB or seed missing evidence.
    func readFixture() throws -> Report? {
        guard let r = try folder(fixture: true, create: false) else { return nil }
        let path = r.appendingPathComponent("studio.sqlite")
        guard let a = try Self.attributes(path) else { return nil }
        guard a[.type] as? FileAttributeType == .typeRegular else { throw Issue.unsafeLocation }
        let db = try StudioDatabase(readOnlyFileURL: path)
        let s = try db.validationSnapshot()
        guard let capture = try db.captureRecord(id: "fixture-capture"),
              capture.profileID == "fixture-profile", capture.rawText == "Synthetic original",
              try db.revisions(forCapture: capture.id).map(\.text) == ["Synthetic revision"]
        else { throw Issue.fixture }
        let media = StudioAudioRepository(database: db, mediaRoot: r.appendingPathComponent("P2Media"))
        let items = try media.assets(for: "fixture-capture")
        guard items.count == 1, items[0].kind == .original else { throw Issue.fixture }
        let bytes = try media.verifiedBytes(id: items[0].id)
        guard bytes == (try sample()) else { throw Issue.fixture }
        return Report(profiles: s.profiles, knowledge: s.knowledge, courses: s.courses, captures: s.captures,
                      events: s.events, assessments: s.assessments, reviews: s.reviews,
                      dimensions: s.dimensions.sorted(), checkedAudioBytes: bytes.count)
    }

    /// Copy exactly one explicitly selected P0/P1 UUID recording into production.
    /// Never adopt caller-provided free-form paths, move, delete, or silently scan originals.
    func indexRecording(_ id: String) throws -> Bool {
        guard let uuid = UUID(uuidString: id), uuid.uuidString.lowercased() == id else { throw Issue.invalidClip }
        let dir = try support().appendingPathComponent("AudioProbe")
        let clips = dir.appendingPathComponent("clips")
        for path in [dir, clips] {
            guard try Self.attributes(path)?[.type] as? FileAttributeType == .typeDirectory else { throw Issue.missing }
        }
        let original = clips.appendingPathComponent(id + ".m4a")
        // Open once, never follow the leaf symlink. Both bytes and duration are
        // obtained from this snapshot, not by reopening the source path.
        let fd = Darwin.open(original.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw Issue.missing }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var before = stat()
        guard fstat(fd, &before) == 0, (UInt32(before.st_mode) & UInt32(S_IFMT)) == UInt32(S_IFREG), before.st_nlink == 1,
              before.st_size > 0, before.st_size <= 32 * 1024 * 1024 else { throw Issue.invalidClip }
        let count = Int(before.st_size)
        guard let bytes = try handle.read(upToCount: count + 1), bytes.count == count else { throw Issue.invalidClip }
        var after = stat()
        guard fstat(fd, &after) == 0, before.st_size == after.st_size, after.st_nlink == 1,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else { throw Issue.invalidClip }
        let audio = try AVAudioPlayer(data: bytes)   // metadata only: never call play/prepareToPlay
        let duration = (audio.duration * 1000).rounded()
        guard duration.isFinite, duration > 0, duration <= 65_000 else { throw Issue.invalidClip }
        let createdMillis = Int64(before.st_birthtimespec.tv_sec) * 1000 + Int64(before.st_birthtimespec.tv_nsec) / 1_000_000
        guard let r = try folder(fixture: false, create: true) else { throw Issue.unsafeLocation }
        let db = try courseStore()
        let cap = try db.ensureRecordingCapture(id: uuid, originalCreatedAt: createdMillis)
        let media = StudioAudioRepository(database: db, mediaRoot: r.appendingPathComponent("P2Media"))
        // Never reconcile unrelated learner files during a single-clip import.
        let items = try media.assets(for: cap).filter { $0.kind == .original }
        guard items.count <= 1 else { throw Issue.conflictingCopy }
        let result = try media.attach(bytes: bytes, to: cap, kind: .original, format: .m4a,
                                      durationMillis: Int64(duration), now: Int64(Date().timeIntervalSince1970 * 1000))
        guard try media.verifiedBytes(id: result.id) == bytes else { throw Issue.conflictingCopy }
        return items.isEmpty
    }

    /// An explicit check never creates or migrates a database, nor opens the
    /// P0 recording. Only a database row and the P2 file can satisfy playback.
    func originalCopy(for id: String) throws -> StudioOriginalCopy {
        guard let uuid = UUID(uuidString: id), uuid.uuidString.lowercased() == id else { throw Issue.invalidClip }
        guard let root = try folder(fixture: false, create: false) else { return .unassociated }
        let path = root.appendingPathComponent("studio.sqlite")
        guard let a = try Self.attributes(path) else { return .unassociated }
        guard a[.type] as? FileAttributeType == .typeRegular else { throw Issue.unsafeLocation }
        let db = try StudioDatabase(readOnlyFileURL: path)
        let captureID = "p0-audio:" + id
        guard let capture = try db.captureRecord(id: captureID) else { return .unassociated }
        guard capture.profileID == "local-owner", capture.inputMode == .audio, capture.rawText == nil
        else { throw Issue.conflictingCopy }
        let media = StudioAudioRepository(database: db, mediaRoot: root.appendingPathComponent("P2Media"))
        return try media.originalCopy(captureID: captureID)
    }

    nonisolated static func publicMessage(_ error: Error) -> String {
        if let e = error as? AudioStoreError {
            switch e {
            case .conflict: return "已有不同内容的关联，未覆盖。"
            case .outOfSpace: return "空间不足。请腾出空间后重试；原录音未删除。"
            case .missingFile, .damagedFile: return "关联文件缺失或校验失败。未修改原录音。"
            default: break
            }
        }
        if let e = error as? StoreError {
            switch e {
            case .unsupportedSchema: return "这个数据库版本不兼容，未迁移或覆盖。请保留数据并使用相匹配的新版本。"
            case .insufficientSpace: return "可用空间不足，未重置数据库。请释放空间后重试。"
            case .busy: return "数据库正被使用，请稍后重试。"
            case .damaged: return "数据库完整性检查未通过；请保留原文件，不要卸载。"
            default: break
            }
        }
        if let e = error as? Issue {
            switch e {
            case .missing: return "找不到选中录音。请重新选择并重试。"
            case .invalidClip: return "录音格式、时长或大小不符合要求；原文件未修改。"
            case .conflictingCopy: return "已存在其他内容的关联。为保护数据，未覆盖。"
            default: break
            }
        }
        return "数据校验未通过，未重置数据库。请保留原数据，重开后重试。"
    }
}
