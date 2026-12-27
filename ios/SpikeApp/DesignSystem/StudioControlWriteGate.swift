import SwiftUI

/// Admission is checked at dispatch, including activations from a keyboard or
/// assistive technology. Check the live store lock, not a copy from layout.
struct StudioWriteAdmission {
    let locked: @MainActor () -> Bool

    @MainActor func perform(_ action: () -> Void) {
        if !locked() { action() }
    }

    @MainActor func binding<Value>(_ source: Binding<Value>) -> Binding<Value> {
        Binding(get: { source.wrappedValue }, set: { value, transaction in
            perform { source.transaction(transaction).wrappedValue = value }
        })
    }
}

private struct StudioWriteLockKey: EnvironmentKey {
    static let defaultValue = StudioWriteAdmission { false }
}
extension EnvironmentValues {
    var studioWriteAdmission: StudioWriteAdmission {
        get { self[StudioWriteLockKey.self] }
        set { self[StudioWriteLockKey.self] = newValue }
    }
}

@MainActor struct StudioControlWriteGate: ViewModifier {
    let busy: Bool
    let admission: StudioWriteAdmission
    private let waitForLongWrite: @MainActor () async throws -> Void
    @State private var showLongWrite = false

    init(busy: Bool, admission: StudioWriteAdmission,
         waitForLongWrite: @escaping @MainActor () async throws -> Void = {
             try await Task.sleep(for: .milliseconds(250))
         }) {
        self.busy = busy
        self.admission = admission
        self.waitForLongWrite = waitForLongWrite
    }

    func body(content: Content) -> some View {
        content
            .environment(\.studioWriteAdmission, admission)
            .allowsHitTesting(!busy)
            // A sustained save is still shown/announced as unavailable.
            // Other semantic disable conditions are never overridden.
            .disabled(busy && showLongWrite)
            .onChange(of: busy) { _, now in if !now { showLongWrite = false } }
            .task(id: busy) {
                showLongWrite = false
                guard busy else { return }
                do { try await waitForLongWrite() } catch { return }
                guard !Task.isCancelled, busy, admission.locked() else { return }
                showLongWrite = true
            }
    }
}
extension View {
    @MainActor func studioControlWriteGate(busy: Bool, locked: @escaping @MainActor () -> Bool) -> some View {
        modifier(StudioControlWriteGate(busy: busy, admission: .init(locked: locked)))
    }
}

@MainActor struct StudioGatedButton<Label: View>: View {
    @Environment(\.studioWriteAdmission) private var admission
    let action: () -> Void
    let label: Label

    init(action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.action = action
        self.label = label()
    }
    var body: some View {
        Button(action: { admission.perform(action) }) { label }.assistantAvoid12()
    }
}
extension StudioGatedButton where Label == Text {
    init(_ title: String, action: @escaping () -> Void) {
        self.init(action: action) { Text(title) }
    }
}

/// The native toggle retains its switch style, activation and accessibility.
@MainActor struct StudioGatedToggle: View {
    @Environment(\.studioWriteAdmission) private var admission
    private let title: LocalizedStringKey
    private let value: Binding<Bool>
    init(_ title: LocalizedStringKey, isOn: Binding<Bool>) {
        self.title = title
        value = isOn
    }
    var body: some View { Toggle(title, isOn: admission.binding(value)).assistantAvoid12() }
}

@MainActor struct StudioGatedDisclosure<Content: View>: View {
    @Environment(\.studioWriteAdmission) private var admission
    @State private var expanded = false
    private let title: LocalizedStringKey
    private let content: () -> Content
    init(_ title: LocalizedStringKey, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }
    var body: some View { DisclosureGroup(title, isExpanded: admission.binding($expanded), content: content) }
}
