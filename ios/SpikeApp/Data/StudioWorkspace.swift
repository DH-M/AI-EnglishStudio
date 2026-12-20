import AVFoundation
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
            profiles > 0 && knowledge > 0 && courses > 0 && captures > 0 && events > 0 &&
                assessments > 0 && reviews > 0 && dimensions.count >= 6 && checkedAudioBytes > 0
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
        guard let a = try Self.attributes(original), a[.type] as? FileAttributeType == .typeRegular,
              let count = (a[.size] as? NSNumber)?.intValue, count > 0, count <= 32 * 1024 * 1024,
              let created = a[.creationDate] as? Date else { throw Issue.invalidClip }
        let handle = try FileHandle(forReadingFrom: original)
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount: count + 1), bytes.count == count else { throw Issue.invalidClip }
        let file = try AVAudioFile(forReading: original)
        let rate = file.processingFormat.sampleRate
        guard rate.isFinite, rate > 0, file.length > 0 else { throw Issue.invalidClip }
        let duration = (Double(file.length) * 1000 / rate).rounded()
        guard duration.isFinite, duration > 0, duration <= 65_000 else { throw Issue.invalidClip }
        guard let r = try folder(fixture: false, create: true) else { throw Issue.unsafeLocation }
        let db = try StudioDatabase(fileURL: r.appendingPathComponent("studio.sqlite"))
        let cap = try db.ensureRecordingCapture(id: uuid, originalCreatedAt: Int64(created.timeIntervalSince1970 * 1000))
        let media = StudioAudioRepository(database: db, mediaRoot: r.appendingPathComponent("P2Media"))
        // Never reconcile unrelated learner files during a single-clip import.
        let items = try media.assets(for: cap).filter { $0.kind == .original }
        if !items.isEmpty {
            guard items.count == 1, try media.verifiedBytes(id: items[0].id) == bytes else { throw Issue.conflictingCopy }
            return false
        }
        let result = try media.attach(bytes: bytes, to: cap, kind: .original, format: .m4a,
                                      durationMillis: Int64(duration), now: Int64(Date().timeIntervalSince1970 * 1000))
        guard try media.verifiedBytes(id: result.id) == bytes else { throw Issue.conflictingCopy }
        return true
    }

    nonisolated static func publicMessage(_ error: Error) -> String {
        if let e = error as? AudioStoreError {
            switch e {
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
