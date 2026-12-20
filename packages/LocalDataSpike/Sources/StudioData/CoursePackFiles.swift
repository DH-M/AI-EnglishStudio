import Foundation
import Darwin
import StudioDomain

enum CoursePackFiles {
    /// Walk relative to open directory handles. No "..", schemes, links, special files,
    /// aliases, absolute names or unbounded reads. Renaming a parent cannot redirect the walk.
    static func read(root: URL, path: String, limit: Int, at location: String) throws -> Data {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard limit > 0, root.isFileURL, path.utf8.count <= 240, (1...8).contains(parts.count),
              parts.allSatisfy(CheckedPack.idOK) else { throw CoursePackIssue("invalid local asset path or size", location) }
        let flags = O_RDONLY | O_CLOEXEC | O_NOFOLLOW
        var fd = open(root.path, flags | O_DIRECTORY)
        guard fd >= 0 else { throw CoursePackIssue("unreadable package directory", location) }
        defer { _ = close(fd) }
        for (i, part) in parts.enumerated() {
            let last = i == parts.count - 1
            let next = openat(fd, part, flags | (last ? O_NONBLOCK : O_DIRECTORY))
            guard next >= 0 else { throw CoursePackIssue("missing or inaccessible file", location) }
            _ = close(fd); fd = next
        }
        var state = stat()
        guard fstat(fd, &state) == 0, UInt32(state.st_mode) & UInt32(S_IFMT) == UInt32(S_IFREG), state.st_size > 0,
              state.st_size <= Int64(limit) else { throw CoursePackIssue("not a bounded regular file", location) }
        var data = Data(); data.reserveCapacity(Int(state.st_size))
        var block = [UInt8](repeating: 0, count: 32768)
        while true {
            let count = block.withUnsafeMutableBytes { raw in Darwin.read(fd, raw.baseAddress!, raw.count) }
            if count < 0 && errno == EINTR { continue }
            guard count >= 0, count <= limit - data.count else { throw CoursePackIssue("unreadable or oversized media", location) }
            if count == 0 { break }
            data.append(contentsOf: block.prefix(count))
        }
        guard data.count == Int(state.st_size) else { throw CoursePackIssue("file changed while reading", location) }
        return data
    }
    static func signature(_ data: Data, path: String, kind: String) -> Bool {
        let ext = (path as NSString).pathExtension
        func ascii(_ offset: Int, _ value: String) -> Bool {
            let b = Array(value.utf8)
            return data.count >= offset + b.count && data[offset..<offset+b.count].elementsEqual(b)
        }
        switch (kind,ext) {
        case ("image","png"): return data.count >= 24 && data.starts(with: [137,80,78,71,13,10,26,10]) && ascii(12,"IHDR")
        case ("image","jpg"), ("image","jpeg"): return data.count > 8 && data.starts(with: [255,216,255])
        case ("audio","wav"): return data.count >= 44 && ascii(0,"RIFF") && ascii(8,"WAVE")
        case ("audio","m4a"): return data.count >= 24 && ascii(4,"ftyp")
        default: return false
        }
    }
}
