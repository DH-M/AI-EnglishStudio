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
    @State private var finished = Set<String>()
    @State private var ready = false
    @State private var status: String?
    @State private var saving = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(lesson.sceneTitle).font(.headline).foregroundStyle(.secondary)
                if let goal = lesson.goal { Text(goal).font(.subheadline) }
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
                            Text("\(n + 1). \(Self.label(lesson.items[n].kind))").tag(n)
                        }
                    }.accessibilityIdentifier("p3.activity").disabled(saving)
                    LessonCard(workspace: workspace, pack: lesson.packID, accent: lesson.accent, item: item,
                               done: finished.contains(item.id), saving: saving) {
                        await save(item)
                    }
                    .id(item.id)
                    Divider()
                    HStack {
                        Button("Previous") { index -= 1 }.disabled(index == 0 || saving)
                        Spacer()
                        Button("Next") { index += 1 }.disabled(index + 1 >= lesson.items.count || saving)
                            .accessibilityIdentifier("p3.next")
                    }
                }
            }.padding()
        }
        .navigationTitle(lesson.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await open() }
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
    private func save(_ item: OfflineCourseItem) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            try await workspace.completeCourseItem(pack: lesson.packID, lesson: lesson.id, item: item.id)
            finished.insert(item.id)
            status = nil
        } catch { status = "Could not save progress. You can retry without starting over." }
    }
    static func label(_ kind: String) -> String {
        switch kind {
        case "visual": "Look and notice"
        case "listening": "Listen and choose"
        case "speaking": "Say it aloud"
        case "phonics": "Spelling and sounds"
        case "ipa": "Pronunciation guide"
        case "pattern": "Use a phrase"
        case "scene": "In this scene"
        default: "Activity"
        }
    }
}

@MainActor
private struct LessonCard: View {
    let workspace: StudioWorkspace
    let pack: String
    let accent: String
    let item: OfflineCourseItem
    let done: Bool
    let saving: Bool
    let save: () async -> Void
    @StateObject private var voice = CourseVoice()
    @Environment(\.scenePhase) private var phase
    @State private var image: UIImage?
    @State private var clip: Data?
    @State private var loaded = false
    @State private var help = false
    @State private var guide = false
    @State private var choice: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let img = image {
                Image(uiImage: img).resizable().scaledToFit().frame(maxHeight: 180)
                    .accessibilityLabel("Scene illustration")
            } else if item.imageID != nil && loaded {
                Label("Illustration unavailable", systemImage: "photo").font(.footnote)
            }
            if item.kind == "ipa" {
                Button(guide ? "Hide sound guide" : "Show sound guide") { guide.toggle() }
                if guide, let prompt = item.prompt { Text(prompt) }
            } else if let prompt = item.prompt { Text(prompt) }
            if item.options == nil || (choice != nil && choice == item.answer) {
                Text(item.english).font(.title2.bold()).accessibilityIdentifier("p3.english")
            }
            Button {
                voice.speak(item.english, accent: accent, clip: clip)
            } label: {
                Label(item.kind == "visual" && choice != item.answer ? "Hear the word (hint)" : "Listen", systemImage: "speaker.wave.2")
            }.buttonStyle(.bordered).disabled(!loaded).accessibilityIdentifier("p3.listen")
            if loaded && clip != nil {
                Button(item.kind == "visual" && choice != item.answer ? "Hear the word with device voice (hint)" : "Use device voice instead") { voice.speak(item.english, accent: accent, clip: nil) }
                    .font(.footnote).accessibilityIdentifier("p3.deviceVoice")
            }
            if let message = voice.message {
                Text(message).font(.caption).accessibilityIdentifier("p3.audioStatus")
            }
            if let options = item.options {
                ForEach(options, id: \.self) { option in
                    Button(option) { choice = option }.buttonStyle(.bordered)
                        .accessibilityIdentifier("p3.option." + option)
                }
                if let choice {
                    Text(choice == item.answer ? "That's right." : "Try again. You can listen once more.")
                        .accessibilityIdentifier("p3.feedback")
                }
            }
            Button(help ? "Hide Chinese hint" : "Show Chinese hint") { help.toggle() }
                .accessibilityIdentifier("p3.hintButton")
            if help { Text(item.helpZH).accessibilityIdentifier("p3.hint") }
            Button(done ? "Studied" : "Mark as studied") { Task { await save() } }
                .buttonStyle(.borderedProminent)
                .disabled(done || saving || (item.options != nil && choice != item.answer))
                .accessibilityIdentifier("p3.complete")
        }
        .task {
            let png = await optionalAsset(item.imageID)
            let sound = await optionalAsset(item.audioID)
            guard !Task.isCancelled else { return }
            image = png.flatMap(Self.thumbnail)
            clip = sound
            loaded = true
        }
        .onDisappear { voice.stop() }
        .onChange(of: phase) { _, state in if state != .active { voice.stop() } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in
            voice.stop()
        }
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
        return try? await workspace.courseMedia(pack: pack, id: id)
    }
}
