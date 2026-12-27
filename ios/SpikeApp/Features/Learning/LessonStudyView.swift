import AVFoundation
import ImageIO
import StudioDomain
import SwiftUI
import UIKit

@MainActor
struct LessonStudyView: View {
    let workspace: StudioWorkspace
    let lesson: OfflineCourseLesson
    @State private var index = 0
    @State private var round = UUID()
    @State private var finished = Set<String>()
    @State private var ready = false
    @State private var status: String?
    @State private var saving = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                let count = lesson.items.filter { finished.contains($0.id) }.count
                Text("\(count) of \(lesson.items.count) studied").accessibilityIdentifier("p3.progress")
                if !lesson.items.isEmpty {
                    ProgressView(value: Double(count), total: Double(lesson.items.count))
                        .accessibilityHidden(true)
                    if count == lesson.items.count {
                        Label("Lesson complete. You can revisit any activity.", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
                if let status { Text(status).font(.callout).foregroundStyle(.secondary) }
                if !ready { Button("Reload progress") { Task { await open() } } }
                if ready, lesson.items.indices.contains(index) {
                    let item = lesson.items[index]
                    Picker("Activity", selection: $index) {
                        ForEach(lesson.items.indices, id: \.self) { n in
                            Text("\(n + 1). \(lesson.items[n].mode?.rawValue.capitalized ?? "Legacy")").tag(n)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("p3.activity")
                    .disabled(saving)
                    Text("Activity \(index + 1) of \(lesson.items.count)")
                        .font(.caption).accessibilityIdentifier("p3.activity.position")
                    LessonCard(workspace: workspace, lesson: lesson, item: item,
                               mode: item.mode ?? Self.legacyPresentation(item),
                               alreadyStudied: finished.contains(item.id), saving: saving,
                               save: { await save(item) }, restart: { round = UUID() })
                        .id(item.id + ":" + round.uuidString)
                    Divider()
                    HStack {
                        Button("Previous") { index -= 1 }.disabled(index == 0 || saving)
                            .accessibilityIdentifier("p3.previous")
                        Spacer()
                        Button("Next") { index += 1 }.disabled(index + 1 >= lesson.items.count || saving)
                            .accessibilityIdentifier("p3.next")
                    }
                }
            }.padding()
        }
        // A lesson title or goal in a user-authored pack can contain the answer.
        .navigationTitle("Scene practice")
        .navigationBarTitleDisplayMode(.inline)
        .task { await open() }
    }
    // Presentation fallback only. Never infer or persist legacy knowledge links,
    // evidence or historical teaching modes from text/kind.
    static func legacyPresentation(_ item: OfflineCourseItem) -> CourseActivityMode {
        if item.kind == "listening" { return .understand }
        if item.options != nil { return item.kind == "visual" ? .discover : .recognize }
        switch item.kind {
        case "speaking": return .imitate
        case "pattern", "scene": return .apply
        default: return .discover
        }
    }
    static func listeningOnlyLegacyProgress(_ item: OfflineCourseItem, heard: Bool) -> Bool? {
        guard item.mode == nil, item.needsCompletedPlayback, item.options == nil else { return nil }
        return heard
    }
    private func open() async {
        do {
            let saved = try await workspace.completedCourseItems(pack: lesson.packID, lesson: lesson.id)
            guard !Task.isCancelled else { return }
            finished = saved
            index = lesson.items.firstIndex { !saved.contains($0.id) } ?? 0
            status = nil
            ready = true
        } catch { status = "Could not read saved progress. Try again before studying." }
    }
    private func save(_ item: OfflineCourseItem) async -> Bool {
        guard !saving else { return false }
        saving = true
        defer { saving = false }
        do {
            try await workspace.completeCourseItem(pack: lesson.packID, lesson: lesson.id, item: item.id)
            finished.insert(item.id)
            status = nil
            return true
        } catch {
            status = "Could not save progress. You can retry without starting over."
            return false
        }
    }
}

@MainActor
private struct LessonCard: View {
    let workspace: StudioWorkspace
    let lesson: OfflineCourseLesson
    let item: OfflineCourseItem
    let mode: CourseActivityMode
    let alreadyStudied: Bool
    let saving: Bool
    let save: () async -> Bool
    let restart: () -> Void
    @StateObject private var attempt: CourseAttempt
    @StateObject private var voice = CourseVoice()
    @Environment(\.scenePhase) private var phase
    @State private var image: UIImage?
    @State private var clip: Data?
    @State private var loaded = false
    @State private var help = false
    @State private var recordingSheet = false
    @State private var savedRound = false
    @State private var activeCard = false

    init(workspace: StudioWorkspace, lesson: OfflineCourseLesson, item: OfflineCourseItem,
         mode: CourseActivityMode, alreadyStudied: Bool, saving: Bool,
         save: @escaping () async -> Bool, restart: @escaping () -> Void) {
        self.workspace = workspace
        self.lesson = lesson
        self.item = item
        self.mode = mode
        self.alreadyStudied = alreadyStudied
        self.saving = saving
        self.save = save
        self.restart = restart
        _attempt = StateObject(wrappedValue: CourseAttempt(pack: lesson.packID, version: lesson.version,
            lesson: lesson.id, item: item.id, store: { fact in
                if item.mode != nil { try await workspace.recordCourseFact(fact) }
            }))
    }
    private var generates: Bool { [.recall, .apply, .transfer, .review].contains(mode) }
    private var needsAudio: Bool {
        item.needsCompletedPlayback
    }
    private var showsTarget: Bool { mode == .imitate || attempt.revealed }
    // For protected production modes an audio example is itself an answer.
    private var canPlayModel: Bool { showsTarget || needsAudio }
    private var allowedToFinish: Bool {
        if let legacy = LessonStudyView.listeningOnlyLegacyProgress(item, heard: attempt.heard) { return legacy }
        if mode == .imitate || generates { return attempt.responded }
        if item.options != nil { return attempt.correct && (!needsAudio || attempt.heard) }
        return mode == .discover && attempt.revealed
    }
    private var instruction: String {
        switch mode {
        case .discover: return "Look around the scene and notice an object."
        case .understand: return "Listen to the whole message, then choose what it means."
        case .imitate: return "Listen to the model, then repeat it aloud."
        case .recognize: return "Recognize a familiar sound or pattern and choose the match."
        case .recall: return "Bring the expression back to mind without the example."
        case .apply: return "Use your own English here, in this familiar situation."
        case .transfer: return "Try the same idea with a different person, object or place."
        case .review: return "Retrieve this again after a break, before comparing."
        }
    }
    // Imported packs can accidentally repeat their model in the prompt. Do not
    // render that text (including for VoiceOver) where the model must be hidden.
    private var safePrompt: String? {
        guard let p = item.prompt else { return nil }
        func norm(_ s: String) -> String {
            s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
        }
        let prompt = " " + norm(p) + " "
        guard showsTarget || ![item.english, item.answer ?? ""].contains(where: {
            !norm($0).isEmpty && prompt.contains(" " + norm($0) + " ")
        }) else { return nil }
        return p
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(item.mode == nil ? "Legacy activity" : mode.rawValue.capitalized).font(.headline).accessibilityIdentifier("p31.mode")
            if item.mode == nil {
                Text("This older pack keeps its audio and saved progress. Practice evidence is not recorded until its author links the activities to knowledge items.").font(.caption)
            }
            Text(instruction).font(.subheadline).accessibilityIdentifier("p31.instruction")
            if alreadyStudied { Text("Previously studied. You can practise again.").font(.caption) }
            if attempt.failed {
                Text("This action has not been saved. Retry to continue this practice.")
                Button("Retry saving this action") { attempt.retry() }.accessibilityIdentifier("p31.retry")
            }
            if savedRound || attempt.skipped {
                Text(attempt.skipped ? "Skipped. This did not complete the activity." : "Practice saved. This is not a mastery score.")
                Button("Practise again") { restart() }.accessibilityIdentifier("p31.repeat")
            } else {
                content
                    .disabled(attempt.locked || saving)
            }
        }
        .courseAssistantSurface(point:{
            guard !recordingSheet else{return nil}
            return StudioCoursePoint(course:"starter-en",version:"1",scene:"study",mode:.listening,phase:.unanswered,title:"离线课程")
        },pause:{voice.stop()})
        .sheet(isPresented: $recordingSheet) {
            NavigationStack {
                AudioProbeView(onPublished: { [attempt] in attempt.didPublishRecording() })
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { recordingSheet = false } } }
            }
        }
        .task {
            let png = await optionalAsset(item.imageID)
            let sound = await optionalAsset(item.audioID)
            guard !Task.isCancelled else { return }
            image = png.flatMap(Self.thumbnail)
            clip = sound
            loaded = true
        }
        .onAppear { activeCard = true }
        .onDisappear { activeCard = false; voice.stop() }
        .onChange(of: phase) { _, state in if state != .active { voice.stop() } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in voice.stop() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)) { _ in voice.stop() }
    }

    @ViewBuilder private var content: some View {
        if !needsAudio || attempt.heard {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 165)
                    .accessibilityLabel("Scene illustration")
            } else if item.imageID != nil && loaded {
                Label("Illustration unavailable", systemImage: "photo").font(.footnote)
            }
            if let p = safePrompt { Text(p).accessibilityIdentifier("p31.prompt") }
        }
        if showsTarget { Text(item.english).font(.title2.bold()).accessibilityIdentifier("p3.english") }
        if canPlayModel {
            Button { play(clip) } label: { Label("Listen", systemImage: "speaker.wave.2") }
                .buttonStyle(.bordered).disabled(!loaded).accessibilityIdentifier("p3.listen")
            if loaded && clip != nil {
                Button("Use device voice instead") { play(nil) }.font(.footnote).accessibilityIdentifier("p3.deviceVoice")
            }
        }
        if mode == .discover && !showsTarget {
            Button("Hear the example (hint)") {
                attempt.hint {
                    guard activeCard, phase == .active else { return }
                    voice.speak(item.english, accent: lesson.accent, clip: clip) { [attempt] in attempt.didFinishModel() }
                }
            }.disabled(!loaded).accessibilityIdentifier("p31.audioHint")
        }
        if let message = voice.message {
            Text(message).font(.caption).accessibilityIdentifier("p3.audioStatus")
        }
        if let options = item.options, !generates, mode != .imitate, !needsAudio || attempt.heard {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                Button(option) { attempt.select(option, at: index, answer: item.answer, requireAudio: needsAudio) }
                    .buttonStyle(.bordered).disabled(attempt.correct)
                    .accessibilityIdentifier("p3.option." + option)
            }
            if attempt.choice != nil {
                Text(attempt.correct ? "That matches." : "Not this one. Try another or ask for help.")
                    .accessibilityIdentifier("p3.feedback")
            }
        }
        if generates {
            if !attempt.startedResponse {
                Button("Try saying it") { attempt.begin() }.accessibilityIdentifier("p31.begin")
            } else if !attempt.responded {
                Button("I said my response") { attempt.confirm(mode) }.accessibilityIdentifier("p31.expressed")
            }
        } else if mode == .imitate {
            Button("I repeated the model") { attempt.confirm(mode) }
                .disabled(!attempt.heard || attempt.responded).accessibilityIdentifier("p31.imitated")
        }
        if generates || mode == .imitate {
            Button("Open optional local recorder") { voice.stop(); recordingSheet = true }
                .accessibilityIdentifier("p31.record")
            if attempt.recordedCount > 0 {
                Text("Recording saved on this device. This does not rate your speech.").font(.caption)
            }
        }
        if attempt.responded { Text("Response noted (self-report, not graded).").font(.caption) }
        // A listening transcript can be explicitly revealed even if audio is
        // unavailable, but that never unlocks a choice or confirms listening.
        if !showsTarget {
            Button(needsAudio ? "Reveal transcript (help)" : "Reveal example (help)") { attempt.reveal() }
                .accessibilityIdentifier("p31.reveal")
        }
        Button(help ? "Hide Chinese hint" : "Show Chinese hint") {
            if help { help = false } else { attempt.hint { help = true } }
        }.accessibilityIdentifier("p3.hintButton")
        if help { Text(item.helpZH).accessibilityIdentifier("p3.hint") }
        if attempt.revealed || attempt.usedHelp {
            Text("Support used for this practice. Asking for help is not a mistake.")
                .font(.caption).accessibilityIdentifier("p31.support")
        }
        Button("Save studied progress") {
            voice.stop()
            Task { savedRound = await save() }
        }
        .buttonStyle(.borderedProminent).disabled(!allowedToFinish).accessibilityIdentifier("p3.complete")
        Button("Skip this practice") { voice.stop(); attempt.skip() }.accessibilityIdentifier("p31.skip")
    }
    private func play(_ bytes: Data?) {
        guard !attempt.locked, !savedRound, !attempt.skipped, canPlayModel else { return }
        voice.speak(item.english, accent: lesson.accent, clip: bytes) { [attempt] in attempt.didFinishModel() }
    }
    // Bound decoded memory even for a compressed, very large image in a
    // user-selected pack. Read metadata before making a preview; never eagerly
    // materialize the original full-size bitmap on this screen.
    private static func thumbnail(_ bytes: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 12000, height <= 12000,
              width <= 48_000_000 / height else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceShouldCacheImmediately: true,
                       kCGImageSourceThumbnailMaxPixelSize: 1280] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options).map { UIImage(cgImage: $0) }
    }
    private func optionalAsset(_ id: String?) async -> Data? {
        guard let id else { return nil }
        return try? await workspace.courseMedia(pack: lesson.packID, id: id)
    }
}
