import Foundation
import GRDB
import StudioDomain
@testable import StudioData
import XCTest

final class AudioRepositoryTests: XCTestCase {
    private let cap = "capture-1"
    private let fixedID = "01234567-89ab-4cde-8fab-0123456789ab"

    /// Tiny original 10 ms mono PCM WAV (8 kHz); no microphone or user files.
    private func wave(_ value: UInt8 = 126) -> Data {
        func le(_ n: UInt32, _ count: Int) -> [UInt8] {
            (0..<count).map { UInt8(truncatingIfNeeded: n >> (8 * $0)) }
        }
        var d = Data("RIFF".utf8)
        d.append(contentsOf: le(36 + 80,4)); d.append(Data("WAVEfmt ".utf8))
        d.append(contentsOf: le(16,4) + le(1,2) + le(1,2))
        d.append(contentsOf: le(8000,4) + le(8000,4) + le(1,2) + le(8,2))
        d.append(Data("data".utf8)); d.append(contentsOf: le(80,4))
        d.append(Data(repeating:value,count:80))
        return d
    }

    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory:true)
        try FileManager.default.createDirectory(at:d,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:d) }
        try body(d)
    }

    private func fixture(_ root: URL) throws -> (StudioDatabase, StudioAudioRepository, URL) {
        let db = try StudioDatabase(fileURL:root.appendingPathComponent("studio.sqlite"))
        try db.insert(LearningProfile(id:"p",displayName:"Test",goal:"local",locale:"en-US",createdAt:1,updatedAt:1))
        try db.insert(CaptureRecord(id:cap,profileID:"p",inputMode:.mixed,rawText:"original",createdAt:1,updatedAt:1))
        let media = root.appendingPathComponent("P2Media",isDirectory:true)
        return (db,StudioAudioRepository(database:db,mediaRoot:media),media)
    }

    private func attach(_ repo: any AudioRepository, _ kind: StudioAudioKind = .original) throws -> AudioAsset {
        try repo.attach(bytes:wave(),to:cap,kind:kind,format:.wav,durationMillis:10,now:100)
    }

    func testRelativeIndexReopensAfterWholeWorkspaceMoves() throws {
        try withDirectory { temp in
            let a = temp.appendingPathComponent("old-home",isDirectory:true)
            let b = temp.appendingPathComponent("new-home",isDirectory:true)
            try FileManager.default.createDirectory(at:a,withIntermediateDirectories:false)
            let saved: AudioAsset
            do {
                let (_,repo,_) = try fixture(a)
                saved = try attach(repo)
                XCTAssertEqual(saved.relativePath, "Audio/original/" + saved.id + ".wav")
                XCTAssertEqual(saved.byteCount,124)
                XCTAssertEqual(saved.createdAt,100)
                XCTAssertEqual(saved.durationMillis,10)
                XCTAssertEqual(try repo.assets(for:cap),[saved])
            }
            try FileManager.default.moveItem(at:a,to:b)
            let reopened = try StudioDatabase(fileURL:b.appendingPathComponent("studio.sqlite"))
            let relocated = StudioAudioRepository(database:reopened,mediaRoot:b.appendingPathComponent("P2Media"))
            XCTAssertEqual(try relocated.assets(for:cap),[saved])
            XCTAssertEqual(try relocated.verifiedBytes(id:saved.id),wave())
        }
    }

    func testOriginalRetryIsIdempotentAndConflictPreservesFirstCopy() throws {
        try withDirectory { root in
            let (db,repo,_) = try fixture(root)
            let original = try attach(repo)
            let again = try repo.attach(bytes:wave(),to:cap,kind:.original,format:.wav,durationMillis:10,now:900)
            XCTAssertEqual(again,original)
            XCTAssertThrowsError(try repo.attach(bytes:wave(128),to:cap,kind:.original,format:.wav,durationMillis:10,now:200)) {
                XCTAssertEqual($0 as? AudioStoreError,.conflict)
            }
            let practice = try attach(repo,.practice)
            XCTAssertNotEqual(original.id,practice.id)
            try repo.remove(id:original.id)
            XCTAssertEqual(try repo.assets(for:cap),[practice])
            XCTAssertEqual(try repo.verifiedBytes(id:practice.id),wave())
            XCTAssertEqual(try db.captureRecord(id:cap)?.rawText,"original")
        }
    }

    func testMissingAndCorruptedFilesRemainDistinguishable() throws {
        try withDirectory { root in
            let (_,repo,media) = try fixture(root)
            let original = try attach(repo)
            let url = media.appendingPathComponent(original.relativePath)
            try FileManager.default.removeItem(at:url)
            XCTAssertThrowsError(try repo.verifiedBytes(id:original.id)) {
                XCTAssertEqual($0 as? AudioStoreError,.missingFile)
            }
            try wave(128).write(to:url)
            XCTAssertThrowsError(try repo.verifiedBytes(id:original.id)) {
                XCTAssertEqual($0 as? AudioStoreError,.damagedFile)
            }
            XCTAssertThrowsError(try repo.remove(id:original.id)) {
                XCTAssertEqual($0 as? AudioStoreError,.damagedFile)
            }
            XCTAssertTrue(try repo.assets(for:cap).isEmpty)
            XCTAssertEqual(try repo.reconcile().blocked,1)
            XCTAssertEqual(try Data(contentsOf:url),wave(128))
        }
    }

    func testOriginalCopyLookupIsReadOnlyAndNeverFallsBack() throws {
        try withDirectory { root in
            let fm = FileManager.default
            let (db,writer,media) = try fixture(root)
            let databaseURL = root.appendingPathComponent("studio.sqlite")
            let sourceFolder = root.appendingPathComponent("AudioProbe/clips")
            try fm.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
            let original = sourceFolder.appendingPathComponent(cap + ".m4a")
            let sourceBytes = wave(132)
            try sourceBytes.write(to: original)
            let reader = StudioAudioRepository(database: try StudioDatabase(readOnlyFileURL: databaseURL), mediaRoot: media)

            XCTAssertEqual(try reader.originalCopy(captureID: cap), .unassociated)
            XCTAssertFalse(fm.fileExists(atPath: media.path))
            let practice = try attach(writer, .practice)
            try db.insert(CaptureRecord(id:"other",profileID:"p",inputMode:.audio,rawText:nil,createdAt:1,updatedAt:1))
            let other = try writer.attach(bytes: wave(138), to: "other", kind: .original,
                                         format: .wav, durationMillis: 10, now: 100)
            XCTAssertEqual(try reader.originalCopy(captureID: cap), .unassociated)

            // Simulate a process ending after valid bytes are linked, but before
            // claiming that association was committed. A reader must not recover it.
            let id = try XCTUnwrap(UUID(uuidString: fixedID))
            let interrupted = StudioAudioRepository(database: db, mediaRoot: media, makeID: { id }, step: {
                if $0 == .afterLink { throw AudioStoreError.unavailable }
            })
            XCTAssertThrowsError(try attach(interrupted))
            let staged = media.appendingPathComponent("Audio/Staging/" + fixedID + ".part")
            let copy = media.appendingPathComponent("Audio/original/" + fixedID + ".wav")
            XCTAssertEqual(try Data(contentsOf: staged), wave())
            XCTAssertEqual(try Data(contentsOf: copy), wave())
            let pendingDB = try Data(contentsOf: databaseURL)
            XCTAssertEqual(try reader.originalCopy(captureID: cap), .pending)
            XCTAssertEqual(try Data(contentsOf: databaseURL), pendingDB)
            XCTAssertEqual(try Data(contentsOf: staged), wave())
            XCTAssertEqual(try Data(contentsOf: copy), wave())

            let asset = try attach(writer)
            XCTAssertEqual(asset.id, fixedID)
            let hiddenSource = sourceFolder.appendingPathComponent("temporarily-hidden")
            try fm.moveItem(at: original, to: hiddenSource)
            XCTAssertEqual(try reader.originalCopy(captureID: cap), .verified(asset, wave()))
            try fm.moveItem(at: hiddenSource, to: original)
            let readyDB = try Data(contentsOf: databaseURL)

            try fm.removeItem(at: copy)
            XCTAssertEqual(try reader.originalCopy(captureID: cap), .missing)
            XCTAssertFalse(fm.fileExists(atPath: copy.path))
            let sameSizeCorruption = wave(140)
            try sameSizeCorruption.write(to: copy)
            XCTAssertEqual(try reader.originalCopy(captureID: cap), .damaged)
            XCTAssertEqual(try Data(contentsOf: copy), sameSizeCorruption)
            XCTAssertEqual(try Data(contentsOf: databaseURL), readyDB)
            XCTAssertEqual(try Data(contentsOf: original), sourceBytes)
            XCTAssertEqual(try reader.verifiedBytes(id: practice.id), wave())
            XCTAssertEqual(try reader.originalCopy(captureID: "other"), .verified(other, wave(138)))
        }
    }

    func testFailureBeforeReservationLeavesNoFilesAndCollisionNeverOverwrites() throws {
        try withDirectory { root in
            let (db,_,media) = try fixture(root)
            let id = try XCTUnwrap(UUID(uuidString:fixedID))
            let repo = StudioAudioRepository(database:db,mediaRoot:media,makeID:{id},step:{ _ in })
            XCTAssertThrowsError(try repo.attach(bytes:wave(),to:"absent",kind:.original,format:.wav,durationMillis:10,now:1)) {
                XCTAssertEqual($0 as? AudioStoreError,.notFound)
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath:media.path))
            let dir = media.appendingPathComponent("Audio/original")
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            let foreign = dir.appendingPathComponent(fixedID+".wav")
            let original = Data("not owned by the repository".utf8)
            try original.write(to:foreign)
            XCTAssertThrowsError(try attach(repo)) {
                XCTAssertEqual($0 as? AudioStoreError,.unsafePath)
            }
            XCTAssertEqual(try Data(contentsOf:foreign),original)
            XCTAssertTrue(try repo.assets(for:cap).isEmpty)
            XCTAssertEqual(try repo.reconcile(),AudioRecoveryReport())
        }
    }

    func testInterruptedStagingLinkAndFinalCommitReconcileAfterReopen() throws {
        for crash in [AudioStep.afterStaging,.afterLink,.beforeReadyCommit] {
            try withDirectory { root in
                let id = try XCTUnwrap(UUID(uuidString:fixedID))
                do {
                    let (db,_,media) = try fixture(root)
                    let faulty = StudioAudioRepository(database:db,mediaRoot:media,makeID:{id},step:{ current in
                        if current == crash { throw AudioStoreError.unavailable }
                    })
                    XCTAssertThrowsError(try attach(faulty))
                    XCTAssertTrue(try faulty.assets(for:cap).isEmpty)
                }
                let db = try StudioDatabase(fileURL:root.appendingPathComponent("studio.sqlite"))
                let recovered = StudioAudioRepository(database:db,mediaRoot:root.appendingPathComponent("P2Media"))
                XCTAssertEqual(try recovered.reconcile().published,1)
                XCTAssertEqual(try recovered.assets(for:cap).map(\.id),[fixedID])
                XCTAssertEqual(try recovered.verifiedBytes(id:fixedID),wave())
                XCTAssertEqual(try recovered.reconcile(),AudioRecoveryReport())
            }
        }
    }

    func testDiskFullKeepsCaptureAndRetryUsesSameReservation() throws {
        try withDirectory { root in
            let (db,repo,media) = try fixture(root)
            let id = try XCTUnwrap(UUID(uuidString:fixedID))
            let faulty = StudioAudioRepository(database:db,mediaRoot:media,makeID:{id},step:{ step in
                if step == .duringScratchWrite { throw NSError(domain:NSPOSIXErrorDomain,code:28) }
            })
            XCTAssertThrowsError(try attach(faulty)) { XCTAssertEqual($0 as? AudioStoreError,.outOfSpace) }
            XCTAssertTrue(try repo.assets(for:cap).isEmpty)
            XCTAssertNotNil(try db.captureRecord(id:cap))
            XCTAssertFalse(FileManager.default.fileExists(atPath:media.appendingPathComponent("Audio/Staging/"+fixedID+".part").path))
            XCTAssertFalse(FileManager.default.fileExists(atPath:media.appendingPathComponent("Audio/original/"+fixedID+".wav").path))
            XCTAssertEqual(try repo.reconcile().blocked,1)
            XCTAssertEqual(try attach(repo).id,fixedID)
            XCTAssertEqual(try repo.verifiedBytes(id:fixedID),wave())
            XCTAssertEqual(try repo.reconcile(),AudioRecoveryReport())
        }
    }

    func testCaptureDeletionAndInterruptedCleanupAreRetryable() throws {
        try withDirectory { root in
            let (db,repo,media) = try fixture(root)
            let first = try attach(repo)
            let second = try attach(repo,.practice)
            let flaky = StudioAudioRepository(database:db,mediaRoot:media,makeID:{UUID()},step:{ s in
                if s == .afterDeletingBytes { throw AudioStoreError.unavailable }
            })
            XCTAssertThrowsError(try flaky.remove(id:first.id))
            XCTAssertEqual(try repo.assets(for:cap),[second])
            XCTAssertNotNil(try db.captureRecord(id:cap))
            try db.deleteCapture(id:cap)
            XCTAssertTrue(try repo.assets(for:cap).isEmpty)
            XCTAssertTrue(FileManager.default.fileExists(atPath:media.appendingPathComponent(second.relativePath).path))
            let readOnly = try StudioDatabase(readOnlyFileURL: root.appendingPathComponent("studio.sqlite"))
            let reader = StudioAudioRepository(database:readOnly,mediaRoot:media)
            XCTAssertThrowsError(try reader.reconcile())
            XCTAssertEqual(try Data(contentsOf:media.appendingPathComponent(second.relativePath)),wave())
            XCTAssertEqual(try repo.reconcile().removed,2)
            XCTAssertFalse(FileManager.default.fileExists(atPath:media.appendingPathComponent(second.relativePath).path))
            XCTAssertEqual(try repo.reconcile(),AudioRecoveryReport())
        }
    }

    func testLinksOutsideMediaNeverReadOrRemoved() throws {
        for hard in [false,true] {
            try withDirectory { root in
                let (_,repo,media) = try fixture(root)
                let a = try attach(repo)
                let file = media.appendingPathComponent(a.relativePath)
                let external = root.appendingPathComponent("unrelated-file")
                try wave().write(to:external)
                try FileManager.default.removeItem(at:file)
                if hard { try FileManager.default.linkItem(at:external,to:file) }
                else { try FileManager.default.createSymbolicLink(at:file,withDestinationURL:external) }
                XCTAssertThrowsError(try repo.verifiedBytes(id:a.id)) {
                    XCTAssertEqual($0 as? AudioStoreError,.unsafePath)
                }
                XCTAssertThrowsError(try repo.remove(id:a.id)) {
                    XCTAssertEqual($0 as? AudioStoreError,.unsafePath)
                }
                XCTAssertEqual(try repo.reconcile().blocked,1)
                XCTAssertEqual(try Data(contentsOf:external),wave())
                XCTAssertTrue(FileManager.default.fileExists(atPath:file.path))
            }
        }
    }
}
