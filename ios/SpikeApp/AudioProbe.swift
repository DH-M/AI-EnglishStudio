import AVFoundation
import Combine
import Foundation
import SwiftUI
import StudioDomain
import UIKit

private struct P41RecordingDiagnosticsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var p41RecordingDiagnostics: Bool {
        get { self[P41RecordingDiagnosticsKey.self] }
        set { self[P41RecordingDiagnosticsKey.self] = newValue }
    }
}

/// P0 recording and P2 explicit copy validation; never initiated at launch.
@MainActor
struct AudioProbeView: View {
    @Environment(\.studioCourseAssistant) private var courseAI
    let indexRecording: ((String) async throws -> Bool)?
    let originalCopy: ((String) async throws -> StudioOriginalCopy)?
    init(indexRecording: ((String) async throws -> Bool)? = nil,
         originalCopy: ((String) async throws -> StudioOriginalCopy)? = nil, support: URL? = nil,
         onPublished: (() -> Void)? = nil) {
        self.indexRecording = indexRecording
        self.originalCopy = originalCopy
        _audio = StateObject(wrappedValue: AudioProbeController(support: support, onPublished: onPublished))
    }
    @Environment(\.p41RecordingDiagnostics) private var showsValidation
    @State private var indexing = false
    @State private var indexStatus = ""
    @State private var copyStatus = "请选择录音后手动验证。"
    @State private var copyRequest: UUID?
    @State private var copyTask: Task<Void, Never>?
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var audio: AudioProbeController
    @StateObject private var speech = OfflineSpeechProbe()

    var body: some View {
        Form {
            Section(showsValidation ? "本机音频验证" : "录一段英语") {
                Text("录音最多 60 秒。片段只保存在此 App 内，不上传、不加入系统备份。")
                    .foregroundStyle(.secondary)
                Text(audio.status)
                    .accessibilityIdentifier("audio-probe.status")
                    .accessibilityAddTraits(.updatesFrequently)
                if audio.mode == .recording {
                    Button("停止并保存") { audio.stopRecording() }
                } else {
                    Button("开始录音") { audio.recordTapped() }
                        .disabled(!audio.canStart || speech.isBusy || copyRequest != nil)
                }
                if courseAI != nil && [.requesting,.preparing,.recording,.saving].contains(audio.mode) {
                    Text("本地课程录音优先，AI 收音已暂停。").font(.footnote).accessibilityIdentifier("courseAI.recordingBusy")
                }
            }
            Section("已保存录音") {
                if audio.clips.isEmpty {
                    Text("还没有保存的录音。").foregroundStyle(.secondary)
                }
                if !audio.clips.isEmpty {
                    Picker("片段", selection: Binding(get: { audio.selectedID }, set: { audio.select($0) })) {
                        ForEach(audio.clips) { clip in
                            Text(clip.title).tag(Optional(clip.id))
                        }
                    }
                    .disabled(audio.mode != .idle || speech.isBusy)
                    if audio.mode == .playing {
                        Button("停止播放") { audio.stopPlayback() }
                    } else {
                        Button("播放选中片段") { audio.play() }
                            .accessibilityIdentifier("p0.playOriginal")
                            .disabled(!audio.canStart || audio.selected == nil || speech.isBusy || copyRequest != nil)
                    }
                }
            }
            if showsValidation, let indexRecording {
                Section("P2 本地录音关联") {
                    Button("关联选中录音到本地语料") {
                        guard !indexing, let id = audio.selectedID else { return }
                        indexing = true
                        Task {
                            defer { indexing = false }
                            do {
                                let added = try await indexRecording(id)
                                guard audio.selectedID == id else { return }
                                indexStatus = added ? "已关联，原录音保留在原位置。" : "已有相同的完整副本，未重复写入。"
                                copyStatus = "关联操作已完成，可独立验证副本。"
                            } catch {
                                if audio.selectedID == id { indexStatus = StudioWorkspace.publicMessage(error) }
                            }
                        }
                    }
                    .disabled(!audio.canStart || audio.selectedID == nil || speech.isBusy || indexing || copyRequest != nil)
                    .accessibilityIdentifier("p2.linkRecording")
                    Text(indexStatus.isEmpty ? "仅在你点按后复制当前录音，不扫描其他录音，不转写、不上传。" : indexStatus)
                }
            }
            if showsValidation, let originalCopy {
                Section("P2 副本校验与回放") {
                    Button("验证关联副本") { checkCopy(play: false, lookup: originalCopy) }
                        .accessibilityIdentifier("p2.verifyRecording")
                        .disabled(!canCheckCopy)
                    Button("播放 P2 副本") { checkCopy(play: true, lookup: originalCopy) }
                        .accessibilityIdentifier("p2.playRecordingCopy")
                        .disabled(!canCheckCopy)
                    Text(copyStatus).accessibilityIdentifier("p2.recordingCopyStatus")
                    Text("这里不会播放原录音。验证时不重新关联；播放前会再校验一次。").foregroundStyle(.secondary)
                }
            }
            Section("离线英文识别") {
                Button("试一下离线英文识别") {
                    if let clip = audio.selected { speech.start(fileURL: clip.url) }
                }
                .disabled(!audio.canStart || audio.selected == nil || speech.isBusy || copyRequest != nil)
                if speech.isBusy {
                    Button("取消识别") { speech.cancel() }
                }
                Text(speechStatus)
            }
        }
        .navigationTitle(showsValidation ? "录音与副本验证" : "录音与回听")
        .onAppear {
            audio.captureUse = courseAI?.capture
            audio.enter(foreground: scenePhase == .active)
        }
        .onDisappear {
            cancelCopyCheck()
            audio.leave()
            speech.reset()
        }
        .onChange(of: audio.selectedID) { _, _ in
            cancelCopyCheck(resetStatus: true)
            indexStatus = ""
            speech.reset()
        }
        .onChange(of: scenePhase) { _, phase in
            audio.setForeground(phase == .active)
            if phase != .active { cancelCopyCheck() }
            if phase == .background { speech.cancel() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { event in
            if let raw = (event.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue,
               AVAudioSession.InterruptionType(rawValue: raw) == .began {
                cancelCopyCheck()
                audio.systemInterruption()
                speech.cancel()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)) { _ in
            cancelCopyCheck()
            audio.systemInterruption()
            speech.cancel()
        }
    }

    private var canCheckCopy: Bool {
        audio.canStart && audio.selectedID != nil && !speech.isBusy && !indexing && copyRequest == nil
    }

    private func cancelCopyCheck(resetStatus: Bool = false) {
        let pending = copyRequest != nil
        copyTask?.cancel()
        copyTask = nil
        copyRequest = nil
        if resetStatus || pending { copyStatus = "请选择录音后手动验证。" }
    }

    private func checkCopy(play: Bool, lookup: @escaping (String) async throws -> StudioOriginalCopy) {
        guard canCheckCopy, scenePhase == .active, let id = audio.selectedID else { return }
        let request = UUID()
        copyRequest = request
        copyStatus = "正在核对关联和副本。"
        copyTask = Task {
            defer {
                if copyRequest == request { copyRequest = nil; copyTask = nil }
            }
            do {
                let copy = try await lookup(id)
                guard !Task.isCancelled, copyRequest == request, audio.selectedID == id,
                      audio.canStart, scenePhase == .active, UIApplication.shared.applicationState == .active,
                      !speech.isBusy else { return }
                switch copy {
                case .unassociated:
                    copyStatus = "未找到这段录音的 P2 副本关联。未播放原录音。"
                case .pending:
                    copyStatus = "已有关联，副本尚未就绪。未播放原录音。"
                case .missing:
                    copyStatus = "已有关联，P2 副本文件缺失。未播放原录音。"
                case .damaged:
                    copyStatus = "已有关联，P2 副本校验失败。未播放原录音。"
                case let .verified(asset, bytes):
                    let verified = "已有关联：P2 副本完整（\(asset.byteCount) 字节）。"
                    if play, !audio.playVerifiedCopy(bytes, for: id) {
                        copyStatus = verified + " 无法播放副本，未播放原录音。"
                    } else {
                        copyStatus = verified + (play ? " 已从副本开始播放。" : "")
                    }
                }
            } catch {
                guard !Task.isCancelled, copyRequest == request, audio.selectedID == id, audio.canStart else { return }
                copyStatus = "无法校验 P2 关联或副本。未播放原录音。"
            }
        }
    }

    private var speechStatus: String {
        switch speech.state {
        case .idle: "需手动启动；不支持本机识别时不转用网络。"
        case .requestingPermission: "正在请求语音识别权限。"
        case .recognizing: "正在本机识别。"
        case .recognized(let text): text
        case .unavailable: "此设备当前不支持离线英文识别，录音仍可播放。"
        case .permissionDenied: "未获得语音识别权限，录音仍保留。"
        case .failed: "未能识别这段录音，文件未更改。"
        case .timedOut: "识别超时，文件未更改。"
        case .cancelled: "已取消识别，文件未更改。"
        }
    }
}

private struct AudioProbeClip: Identifiable, Sendable {
    let id: String
    let url: URL
    let date: Date
    var title: String { date.formatted(date: .abbreviated, time: .standard) + " · " + String(id.prefix(4)) }
}

private struct AudioProbePaths: Sendable {
    let stage: URL
    let final: URL
}

/// The separate actor owns discovery, decoding and publication, never the view.
private actor AudioProbeStore {
    static let shared = AudioProbeStore()
    private let files = FileManager.default
    private let support: URL?
    init(support: URL? = nil) { self.support = support }
    private var activeStages: Set<String> = []

    func clips() throws -> [AudioProbeClip] {
        let (staging, clips) = try folders()
        // Recover already closed recordings if a previous process ended before publication.
        // Only the exact private UUID names are eligible; don't inspect a live recorder's stage.
        let staged = (try? files.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)) ?? []
        for item in staged.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).prefix(12) {
            let id = item.deletingPathExtension().lastPathComponent
            guard !activeStages.contains(item.path), item.pathExtension == "m4a",
                  UUID(uuidString: id)?.uuidString.lowercased() == id else { continue }
            _ = try? publish(AudioProbePaths(stage: item, final: clips.appendingPathComponent(item.lastPathComponent)))
        }
        return try files.contentsOfDirectory(at: clips,
                                             includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey,
                                                                          .creationDateKey, .isExcludedFromBackupKey])
            .compactMap { url -> AudioProbeClip? in
                let name = url.deletingPathExtension().lastPathComponent
                guard url.pathExtension == "m4a",
                      UUID(uuidString: name)?.uuidString.lowercased() == name,
                      let facts = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey,
                                                                    .creationDateKey, .isExcludedFromBackupKey]),
                      facts.isRegularFile == true, facts.isSymbolicLink == false,
                      facts.isExcludedFromBackup == true
                else { return nil }
                return AudioProbeClip(id: name, url: url, date: facts.creationDate ?? .distantPast)
            }
            .sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    func allocate() throws -> AudioProbePaths {
        let (staging, clips) = try folders()
        let name = UUID().uuidString.lowercased() + ".m4a"
        let stage = staging.appendingPathComponent(name)
        let final = clips.appendingPathComponent(name)
        guard !files.fileExists(atPath: stage.path), !files.fileExists(atPath: final.path) else {
            throw StoreError.unavailable
        }
        activeStages.insert(stage.path)
        return AudioProbePaths(stage: stage, final: final)
    }

    func discardUnrecorded(_ paths: AudioProbePaths) {
        // The caller just allocated this exact UUID; never touch a published file.
        guard activeStages.remove(paths.stage.path) != nil else { return }
        try? files.removeItem(at: paths.stage)
    }

    func publish(_ paths: AudioProbePaths) throws -> AudioProbeClip {
        defer { activeStages.remove(paths.stage.path) }
        let facts = try paths.stage.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard facts.isRegularFile == true, facts.isSymbolicLink == false else { throw StoreError.empty }
        // Fail closed. A transient I/O failure must not erase a potentially valid partial clip.
        try validateAudio(at: paths.stage)
        try Self.excludeFromBackup(paths.stage)
        // Foundation move does not overwrite. Both directories are within the same local container.
        try files.moveItem(at: paths.stage, to: paths.final)
        do {
            try Self.excludeFromBackup(paths.final)
        } catch {
            // Retain a valid recording privately in excluded staging if publication fails.
            try? files.moveItem(at: paths.final, to: paths.stage)
            throw error
        }
        let date = (try? paths.final.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
        return AudioProbeClip(id: paths.final.deletingPathExtension().lastPathComponent, url: paths.final, date: date)
    }

    nonisolated static func excludeFromBackup(_ url: URL) throws {
        var local = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try local.setResourceValues(values)
        let uncached = URL(fileURLWithPath: url.path)
        guard try uncached.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true else {
            throw StoreError.unavailable
        }
    }

    private func folders() throws -> (URL, URL) {
        let support = try self.support ?? files.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        let root = support.appendingPathComponent("AudioProbe", isDirectory: true)
        let staging = root.appendingPathComponent("staging", isDirectory: true)
        let clips = root.appendingPathComponent("clips", isDirectory: true)
        for folder in [root, staging, clips] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true,
                                      attributes: [.posixPermissions: 0o700])
            let facts = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard facts.isDirectory == true, facts.isSymbolicLink == false else { throw StoreError.unavailable }
            try Self.excludeFromBackup(folder)
        }
        return (staging, clips)
    }

    private func validateAudio(at url: URL) throws {
        let audio = try AVAudioFile(forReading: url)
        let length = audio.length
        // Permit encoder padding near the 60-second limit; keep validation work bounded.
        let rate = audio.processingFormat.sampleRate
        guard rate.isFinite, (8_000.0...96_000.0).contains(rate),
              length > 0, length <= AVAudioFramePosition(rate * 65),
              audio.processingFormat.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 4096)
        else { throw StoreError.empty }
        var received: AVAudioFramePosition = 0
        while received < length {
            let limit = AVAudioFrameCount(min(AVAudioFramePosition(buffer.frameCapacity), length - received))
            try audio.read(into: buffer, frameCount: limit)
            guard buffer.frameLength > 0 else { throw StoreError.empty }
            received += AVAudioFramePosition(buffer.frameLength)
        }
    }

    enum StoreError: Error { case empty, unavailable }
}

@MainActor
private final class AudioProbeController: NSObject, ObservableObject, AVAudioRecorderDelegate, AVAudioPlayerDelegate {
    enum Mode: Equatable { case idle, loading, requesting, preparing, recording, saving, playing }
    weak var captureUse: StudioCaptureUse?
    private let captureOwner = UUID()
    private let outputOwner = UUID()
    @Published private(set) var mode: Mode = .idle {
        didSet { captureUse?.set(captureOwner, [.requesting,.preparing,.recording,.saving].contains(mode)) }
    }
    @Published private(set) var clips: [AudioProbeClip] = []
    @Published private(set) var selectedID: String?
    @Published private(set) var status = "准备录音时，请点击「开始录音」。"
    @Published private var foreground = false

    private let io: AudioProbeStore
    private let onPublished: (() -> Void)?
    init(support: URL? = nil, onPublished: (() -> Void)? = nil) {
        self.onPublished = onPublished
        io = if let support { AudioProbeStore(support: support) } else { .shared }
        super.init()
    }
    private var visible = false
    private var permissionRequested = false
    private var preparationGeneration = 0
    private var current: (AVAudioRecorder, AudioProbePaths)?
    private var player: AVAudioPlayer?
    private var playerIsCopy = false

    var canStart: Bool { visible && foreground && mode == .idle }
    var selected: AudioProbeClip? { clips.first { $0.id == selectedID } }

    func enter(foreground: Bool) {
        visible = true
        self.foreground = foreground
        guard mode == .idle else { return }
        mode = .loading
        Task {
            do {
                clips = try await io.clips()
                if selected == nil { selectedID = clips.first?.id }
            } catch {
                status = "无法读取录音目录。"
            }
            mode = .idle
        }
    }

    func leave() {
        visible = false
        setForeground(false)
    }

    func setForeground(_ value: Bool) {
        foreground = value
        if !value {
            preparationGeneration &+= 1
            finishRecording(interrupted: true)
            stopPlayback()
        }
    }

    func select(_ id: String?) {
        guard mode == .idle, clips.contains(where: { $0.id == id }) else { return }
        selectedID = id
    }

    func recordTapped() {
        guard canStart, UIApplication.shared.applicationState == .active else { return }
        guard let usage = Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String,
              !usage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            status = "此构建未配置麦克风用途说明，录音不可用。"
            return
        }
        switch AVAudioApplication.shared.recordPermission {
        case .undetermined:
            // This tap only asks. Even if permission is granted, a second tap starts the mic.
            guard !permissionRequested else { return }
            permissionRequested = true
            mode = .requesting
            Task {
                let granted = await AVAudioApplication.requestRecordPermission()
                permissionRequested = false
                status = granted ? "麦克风权限已允许。再次点击「开始录音」才会录制。"
                                 : "未允许麦克风。可在 iPhone 设置中更改权限。"
                mode = .idle
            }
        case .denied:
            status = "未允许麦克风。可在 iPhone 设置中更改权限。"
        case .granted:
            mode = .preparing
            let generation = preparationGeneration
            Task { await prepareRecording(generation: generation) }
        @unknown default:
            status = "当前无法确认麦克风权限。"
        }
    }

    private func prepareRecording(generation: Int) async {
        var paths: AudioProbePaths?
        var recorder: AVAudioRecorder?
        do {
            let pair = try await io.allocate()
            paths = pair
            guard generation == preparationGeneration, visible, foreground,
                  UIApplication.shared.applicationState == .active else {
                await io.discardUnrecorded(pair)
                mode = .idle
                status = "未开始录音。返回页面后可以重新点击。"
                return
            }
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            let candidate = try AVAudioRecorder(url: pair.stage, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ])
            recorder = candidate
            candidate.delegate = self
            guard candidate.prepareToRecord() else { throw AudioProbeStore.StoreError.unavailable }
            // Set the per-file flag before the recorder accepts any microphone samples.
            try AudioProbeStore.excludeFromBackup(pair.stage)
            guard candidate.record(forDuration: 60) else { throw AudioProbeStore.StoreError.unavailable }
            current = (candidate, pair)
            mode = .recording
            status = "正在录音，最多 60 秒。"
        } catch {
            recorder?.delegate = nil
            recorder?.stop()
            deactivateSession()
            if let paths { await io.discardUnrecorded(paths) }
            mode = .idle
            status = "未能开始录音。请检查麦克风或当前音频设备。"
        }
    }

    func stopRecording() { finishRecording(interrupted: false) }

    func systemInterruption() {
        preparationGeneration &+= 1
        finishRecording(interrupted: true)
        stopPlayback()
    }

    private func finishRecording(interrupted: Bool) {
        guard let (recorder, paths) = current else { return }
        current = nil   // The interruption/finish callbacks can both arrive; publish only once.
        recorder.delegate = nil
        recorder.stop() // Closes/finalizes the AAC file, including any playable interrupted portion.
        deactivateSession()
        mode = .saving
        status = "正在检查录音能否播放。"
        Task {
            do {
                let clip = try await io.publish(paths)
                // Only a newly validated, published local file counts, never a mic tap,
                // an existing clip, its playback, or speech recognition success.
                onPublished?()
                clips.insert(clip, at: 0)
                selectedID = clip.id
                status = interrupted ? "录音被中断；已保留可播放的部分。" : "录音已保存，可本机回放。"
            } catch AudioProbeStore.StoreError.empty {
                status = "未得到可播放的片段。已保存的录音不受影响。"
            } catch {
                status = "录音校验或保存未完成。已保存的录音不受影响。"
            }
            mode = .idle
        }
    }

    func play() {
        guard canStart, UIApplication.shared.applicationState == .active, let clip = selected else { return }
        _ = playSource(isCopy: false) { try AVAudioPlayer(contentsOf: clip.url) }
    }

    func playVerifiedCopy(_ bytes: Data, for id: String) -> Bool {
        guard canStart, UIApplication.shared.applicationState == .active, selectedID == id else { return false }
        return playSource(isCopy: true) { try AVAudioPlayer(data: bytes) }
    }

    private func playSource(isCopy: Bool, makePlayer: () throws -> AVAudioPlayer) -> Bool {
        StudioCourseOutput12.begin(outputOwner){[weak self] in self?.stopPlayback()}
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            let candidate = try makePlayer()
            candidate.delegate = self
            guard candidate.prepareToPlay(), candidate.play() else { throw AudioProbeStore.StoreError.unavailable }
            player = candidate
            playerIsCopy = isCopy
            mode = .playing
            status = isCopy ? "正在回放 P2 副本。" : "正在回放。"
            return true
        } catch {
            deactivateSession()
            status = isCopy ? "P2 副本无法回放。未播放原录音。" : "无法播放此片段。录音文件未改动。"
            return false
        }
    }

    func stopPlayback() {
        guard let player else { return }
        self.player = nil
        playerIsCopy = false
        player.delegate = nil
        player.stop()
        deactivateSession()
        mode = .idle
        status = "播放已停止。"
    }

    private func deactivateSession() {
        defer { StudioCourseOutput12.end(outputOwner) }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        let token = ObjectIdentifier(recorder)
        Task { @MainActor [weak self] in
            guard let self, let current, ObjectIdentifier(current.0) == token else { return }
            finishRecording(interrupted: !flag)
        }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        audioRecorderDidFinishRecording(recorder, successfully: false)
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let token = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let player = self.player, ObjectIdentifier(player) == token else { return }
            let wasCopy = playerIsCopy
            stopPlayback()
            if wasCopy { status = flag ? "P2 副本回放完成。" : "P2 副本回放未完成。未播放原录音。" }
            else { status = flag ? "回放完成。" : "回放未完成。录音文件未改动。" }
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        audioPlayerDidFinishPlaying(player, successfully: false)
    }
}
