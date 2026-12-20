import SwiftUI
import StudioData
import StudioDomain
import UniformTypeIdentifiers

@MainActor
struct LearningFeature: View {
    let workspace: StudioWorkspace
    @State private var lessons: [OfflineCourseLesson] = []
    @State private var note: String?
    @State private var busy = true
    @State private var selectingFolder = false

    var body: some View {
        List {
            Section {
                Text("Choose a scene. Listen and look first; open a Chinese hint only when you want one.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if busy { ProgressView("Opening local courses…") }
            if let note { Text(note).accessibilityIdentifier("p3.libraryNotice") }
            ForEach(lessons, id: \.catalogKey) { lesson in
                NavigationLink {
                    LessonStudyView(workspace: workspace, lesson: lesson)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(lesson.sceneTitle).font(.headline)
                        Text(lesson.title).foregroundStyle(.secondary)
                    }
                }.accessibilityIdentifier("p3.lesson." + lesson.id)
            }
            if !busy && lessons.isEmpty {
                Button("Retry built-in courses") { Task { await refresh() } }
            }
            Section("Local course packs") {
                Button("Import a course folder…") { selectingFolder = true }
                    .disabled(busy)
                Text("Choose a folder containing manifest.json. Valid updates keep existing progress.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Offline courses")
        .task { await refresh() }
        .fileImporter(isPresented: $selectingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): Task { await install(url) }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { note = "Could not open that folder." }
            }
        }
    }

    private func refresh(_ importMessage: String? = nil) async {
        busy = true
        defer { busy = false }
        do {
            let catalog = try await workspace.courseCatalog()
            lessons = catalog.lessons
            note = [importMessage, catalog.notice].compactMap { $0 }.joined(separator: " ")
            if note?.isEmpty == true { note = nil }
        } catch { note = "Could not read local courses. Your existing data has not been erased." }
    }
    private func install(_ url: URL) async {
        busy = true
        do {
            let result = try await workspace.importLocalCourse(at: url)
            let message: String
            switch result {
            case .installed: message = "Course installed."
            case .updated: message = "Course updated. Existing progress was kept."
            case .unchanged: message = "This version is already installed."
            case .repaired: message = "Course files repaired. Existing progress was kept."
            }
            await refresh(message)
        } catch {
            busy = false
            if let issue = error as? CoursePackIssue {
                note = "Could not import (\(issue.code)). " + issue.localizedDescription
            } else {
                note = "Could not read this course folder. Existing lessons were kept."
            }
        }
    }
}
private extension OfflineCourseLesson {
    var catalogKey: String { packID + ":" + id }
}
