import Foundation
import CryptoKit
import Darwin
import StudioDomain

/// Owns only app-generated, typed paths below this explicitly supplied root.
/// Nothing here traverses the P0 recorder or enumerates unknown files.
struct AudioFiles: Sendable {
    static let limit = 32 * 1024 * 1024
    let root: URL

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func path(id: String, kind: StudioAudioKind, format: StudioAudioFormat) -> String {
        "Audio/" + kind.rawValue + "/" + id + "." + format.rawValue
    }

    static func isID(_ id: String) -> Bool { UUID(uuidString: id)?.uuidString.lowercased() == id }

    /// parent is the trusted, app-selected Application Support (or private test root).
    func paths(_ m: AudioRow, create: Bool) throws -> (stage: URL, final: URL) {
        guard root.isFileURL, root.path.hasPrefix("/"), root.path != "/", !root.pathComponents.contains(".."), !root.pathComponents.contains("."),
              Self.isID(m.id),
              m.relativePath == Self.path(id: m.id, kind: m.kind, format: m.format)
        else { throw AudioStoreError.unsafePath }
        let manager = FileManager.default
        let audio = root.appendingPathComponent("Audio", isDirectory: true)
        let stage = audio.appendingPathComponent("Staging", isDirectory: true)
        let finalDir = audio.appendingPathComponent(m.kind.rawValue, isDirectory: true)
        for dir in [root, audio, stage, finalDir] {
            if let st = try Self.status(dir) {
                guard Self.isType(st, UInt32(S_IFDIR)) else { throw AudioStoreError.unsafePath }
            } else if create {
                do { try manager.createDirectory(at: dir, withIntermediateDirectories: false) }
                catch {
                    guard let st = try Self.status(dir), Self.isType(st, UInt32(S_IFDIR)) else { throw error }
                }
            }
        }
        return (stage.appendingPathComponent(m.id + ".part"), root.appendingPathComponent(m.relativePath))
    }

    static func isType(_ s: stat, _ type: UInt32) -> Bool {
        UInt32(s.st_mode) & UInt32(S_IFMT) == type
    }

    static func status(_ url: URL) throws -> stat? {
        var s = stat()
        if lstat(url.path, &s) == 0 { return s }
        let code = errno
        if code == ENOENT { return nil }
        if code == ELOOP || code == ENOTDIR { throw AudioStoreError.unsafePath }
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
    }

    /// For interrupted publication only, two links to the same inode in the
    /// two expected locations are allowed. Reject an external hard link.
    func read(_ url: URL, peer: URL, row: AudioRow) throws -> Data? {
        guard let before = try Self.status(url) else { return nil }
        guard Self.isType(before, UInt32(S_IFREG)) else { throw AudioStoreError.unsafePath }
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { _ = Darwin.close(fd) }
        var live = stat()
        guard fstat(fd, &live) == 0, Self.isType(live, UInt32(S_IFREG)),
              live.st_dev == before.st_dev, live.st_ino == before.st_ino else { throw AudioStoreError.unsafePath }
        if live.st_nlink != 1 {
            guard live.st_nlink == 2, let other = try Self.status(peer),
                  Self.isType(other, UInt32(S_IFREG)), other.st_ino == live.st_ino, other.st_dev == live.st_dev
            else { throw AudioStoreError.unsafePath }
        }
        guard live.st_size == row.byteCount, live.st_size > 0, live.st_size <= Int64(Self.limit) else {
            throw AudioStoreError.damagedFile
        }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while data.count <= Int(row.byteCount) {
            let count = min(buffer.count, Int(row.byteCount) + 1 - data.count)
            let n = buffer.withUnsafeMutableBytes { raw in Darwin.read(fd, raw.baseAddress, count) }
            if n == 0 { break }
            if n < 0 {
                let code = errno
                if code == EINTR { continue }
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
            }
            data.append(contentsOf: buffer.prefix(n))
        }
        guard data.count == Int(row.byteCount), Self.digest(data) == row.checksum else {
            throw AudioStoreError.damagedFile
        }
        return data
    }

    /// The private scratch name is never authoritative. A process kill during
    /// write can leave only an unpublished scratch inside the OS replacement
    /// area, not a torn canonical stage that would prevent the original's retry.
    private func stage(_ bytes: Data, at target: URL, row: AudioRow,
                       step: @Sendable (AudioStep) throws -> Void) throws {
        let fm = FileManager.default
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                              appropriateFor: target.deletingLastPathComponent(), create: true)
        // The OS chooses a temporary replacement directory on the target volume.
        // rmdir is intentionally nonrecursive and never removes unrelated files.
        defer { _ = Darwin.rmdir(work.path) }
        let scratch = work.appendingPathComponent(UUID().uuidString.lowercased() + ".writing")
        let fd = Darwin.open(scratch.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o600))
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { _ = Darwin.close(fd) }
        var owned = stat()
        guard fstat(fd,&owned) == 0 else { throw NSError(domain:NSPOSIXErrorDomain,code:Int(errno)) }
        defer {
            if let st = try? Self.status(scratch), st.st_dev == owned.st_dev, st.st_ino == owned.st_ino {
                _ = Darwin.unlink(scratch.path)
            }
        }
        #if os(iOS)
        try fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: scratch.path)
        #endif
        func put(_ start: Int, _ end: Int) throws {
            try bytes.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                guard let base = raw.baseAddress else { throw AudioStoreError.invalidInput }
                var pos = start
                while pos < end {
                    let n = Darwin.write(fd, base.advanced(by: pos), end - pos)
                    if n > 0 { pos += n; continue }
                    let code = errno
                    if n < 0, code == EINTR { continue }
                    throw NSError(domain:NSPOSIXErrorDomain,code:Int(n == 0 ? EIO : code))
                }
            }
        }
        let middle = max(1, bytes.count / 2)
        try put(0,middle)
        try step(.duringScratchWrite)
        try put(middle,bytes.count)
        guard fsync(fd) == 0 else { throw NSError(domain:NSPOSIXErrorDomain,code:Int(errno)) }
        guard try read(scratch,peer:target,row:row) != nil else { throw AudioStoreError.missingFile }
        // Darwin same-volume rename with no replacement, not check-then-rename.
        guard renamex_np(scratch.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
            let code = errno
            if code == EEXIST { throw AudioStoreError.unsafePath }
            throw NSError(domain:NSPOSIXErrorDomain,code:Int(code))
        }
    }

    func publish(_ row: AudioRow, bytes: Data?, step: @Sendable (AudioStep) throws -> Void) throws -> Bool {
        let p = try paths(row, create: bytes != nil)
        var final = try read(p.final, peer: p.stage, row: row)
        var staged = try read(p.stage, peer: p.final, row: row)
        if staged == nil && final == nil, let bytes {
            try step(.beforeStaging)
            try stage(bytes, at: p.stage, row: row, step: step)
            try step(.afterStaging)
            staged = try read(p.stage, peer: p.final, row: row)
        }
        if final == nil, staged != nil {
            guard link(p.stage.path, p.final.path) == 0 else {
                let code = errno
                if code == EEXIST { throw AudioStoreError.unsafePath }
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
            }
            try step(.afterLink)
            final = try read(p.final, peer: p.stage, row: row)
        }
        guard final != nil else { return false }
        if staged != nil {
            // Both names are ours only if they are the two links to one file.
            guard let a = try Self.status(p.stage), let b = try Self.status(p.final),
                  a.st_ino == b.st_ino && a.st_dev == b.st_dev else { throw AudioStoreError.unsafePath }
            try Self.unlinkKnown(p.stage)
        }
        try step(.beforeReadyCommit)
        return true
    }

    func erase(_ row: AudioRow) throws {
        let p = try paths(row, create: false)
        // Validate every surviving item before unlinking either name.
        let a = try read(p.stage, peer: p.final, row: row) != nil
        let b = try read(p.final, peer: p.stage, row: row) != nil
        if a && b {
            guard let x = try Self.status(p.stage), let y = try Self.status(p.final),
                  x.st_ino == y.st_ino, x.st_dev == y.st_dev else { throw AudioStoreError.unsafePath }
        }
        if a { try Self.unlinkKnown(p.stage) }
        if b { try Self.unlinkKnown(p.final) }
    }

    static func unlinkKnown(_ url: URL) throws {
        guard unlink(url.path) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    }
}
