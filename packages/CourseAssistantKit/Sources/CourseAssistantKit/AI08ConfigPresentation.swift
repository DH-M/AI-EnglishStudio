import Foundation

/// Screen-only state. No key material, network calls, persistent selection or automatic verification.
struct AI08ConfigPresentation: Equatable {
    enum Editor: Equatable, Identifiable {
        case add
        case edit(AI08ProviderBinding)
        var id: String {
            switch self {
            case .add: return "add"
            case .edit(let b): return "edit.\(b.configID.uuidString).\(b.revision)"
            }
        }
    }
    enum Operation: Equatable { case catalog, question }
    struct Active: Equatable {
        let id: UUID
        let binding: AI08ProviderBinding
        let kind: Operation
    }
    private(set) var selectedID: UUID?
    var editor: Editor?
    private(set) var active: Active?
    init(defaultID: UUID?) { selectedID = defaultID }

    mutating func select(_ id: UUID?) {
        selectedID = id; editor = nil; active = nil
    }
    mutating func edit(_ b: AI08ProviderBinding) {
        guard selectedID == b.configID else { return }; editor = .edit(b)
    }
    mutating func begin(_ kind: Operation, for b: AI08ProviderBinding) -> Active? {
        guard active == nil, editor == nil, b.configID == selectedID else { return nil }
        let ticket = Active(id: UUID(), binding: b, kind: kind); active = ticket; return ticket
    }
    mutating func finish(_ ticket: Active) { if active == ticket { active = nil } }
    mutating func stop() { active = nil }
    func busy(_ kind: Operation, for b: AI08ProviderBinding) -> Bool {
        active?.binding == b && active?.kind == kind
    }

    static func status(_ c: AI08Config) -> String {
        if !c.enabled { return "已停用" }
        switch c.verification {
        case .verified: return "已验证"
        case .invalid: return "验证失效"
        case .unverified: return "已保存，未验证"
        }
    }
    static func verificationTime(_ date: Date, locale: Locale, calendar: Calendar, timeZone: TimeZone) -> String {
        // Use region/calendar/clock settings of the environment, not device-language literals or an English month.
        let f = DateFormatter()
        f.locale = locale; f.calendar = calendar; f.timeZone = timeZone
        f.dateStyle = .short; f.timeStyle = .short
        return f.string(from: date)
    }
}
