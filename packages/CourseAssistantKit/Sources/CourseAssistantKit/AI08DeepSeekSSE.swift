import Foundation

/// Incremental byte framing: never decode a partial UTF-8 scalar or buffer an unbounded line.
struct AI08DeepSeekSSE {
    private var line = Data(), fields: [String] = []
    private var skipLF = false, errorEvent = false, stopped = false, readable = false
    private var processed = 0, eventBytes = 0, outputBytes = 0
    private(set) var done = false
    private(set) var receivedText = false
    private static func isVisible(_ s: Unicode.Scalar) -> Bool {
        if s.properties.isDefaultIgnorableCodePoint || s.value == 0x2800 { return false }
        switch s.properties.generalCategory {
        case .control, .format, .spaceSeparator, .lineSeparator, .paragraphSeparator,
             .nonspacingMark, .spacingMark, .enclosingMark, .surrogate, .unassigned, .privateUse: return false
        default: return true
        }
    }

    mutating func feed(_ bytes: Data, emit: (String) throws -> Void) throws {
        for b in bytes {
            if done { return }
            processed += 1
            guard processed <= 256 * 1024 else { throw AI08ProviderError.limit }
            if skipLF { skipLF = false; if b == 10 { continue } }
            if b == 13 || b == 10 {
                skipLF = b == 13
                guard let s = String(data: line, encoding: .utf8) else { throw AI08ProviderError.malformed }
                line.removeAll(keepingCapacity: true)
                if s.isEmpty {
                    if errorEvent { throw AI08ProviderError.service }
                    if !fields.isEmpty { try event(fields.joined(separator: "\n"), emit: emit) }
                    fields.removeAll(keepingCapacity: true); eventBytes = 0; errorEvent = false
                } else if s.hasPrefix("data:") {
                    var value = s.dropFirst(5)
                    if value.first == " " { value = value.dropFirst() }
                    eventBytes += value.utf8.count + 1
                    guard eventBytes <= 32768 else { throw AI08ProviderError.limit }
                    fields.append(String(value))
                } else if s == "event: error" || s == "event:error" { errorEvent = true }
            } else {
                guard line.count < 32768 else { throw AI08ProviderError.limit }
                line.append(b)
            }
        }
    }
    private mutating func event(_ text: String, emit: (String) throws -> Void) throws {
        if text == "[DONE]" {
            guard stopped && readable else { throw AI08ProviderError.interrupted }
            done = true; return
        }
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { throw AI08ProviderError.malformed }
        if object["error"] != nil { throw AI08ProviderError.service }
        guard let choices = object["choices"] as? [[String: Any]] else { throw AI08ProviderError.malformed }
        if stopped && choices.isEmpty && object["usage"] != nil { return }
        guard !stopped, choices.count == 1, let choice = choices.first,
              (choice["index"] as? Int) == 0, let delta = choice["delta"] as? [String: Any] else { throw AI08ProviderError.malformed }
        if let raw = delta["content"], !(raw is NSNull) {
            guard let content = raw as? String else { throw AI08ProviderError.malformed }
            outputBytes += content.utf8.count
            guard outputBytes <= 16384 else { throw AI08ProviderError.limit }
            if !content.isEmpty {
                receivedText = true
                if content.unicodeScalars.contains(where: Self.isVisible) { readable = true }
                try emit(content)
            }
        }
        if let raw = choice["finish_reason"], !(raw is NSNull) {
            guard let reason = raw as? String, reason == "stop" else { throw AI08ProviderError.interrupted }
            stopped = true
        }
    }
    func requireComplete() throws { if !done { throw AI08ProviderError.interrupted } }
}
