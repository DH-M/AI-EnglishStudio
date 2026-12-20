import AVFoundation
import Foundation
import SwiftUI
import UIKit

/// A P1 packaging fixture, not a lesson, speech sample or business content schema.
struct BundledFixtureProbe {
    struct Info: Decodable {
        let id: String
        let version: Int
        let purpose: String
        let image: String
        let audio: String
    }

    enum Failure: Error { case missing, invalid }
    let info: Info
    let image: UIImage
    let sound: URL
    let seconds: TimeInterval

    static func load(bundle: Bundle = .main) throws -> Self {
        guard let base = bundle.resourceURL else { throw Failure.missing }
        return try read(directory: base.appendingPathComponent("Courses/p1-probe", isDirectory: true))
    }

    static func read(directory: URL) throws -> Self {
        guard directory.isFileURL else { throw Failure.missing }
        let meta = try JSONDecoder().decode(Info.self, from: Data(contentsOf: directory.appendingPathComponent("probe.json")))
        // Fixture JSON is never allowed to choose another path or URL.
        guard meta.id == "p1-bundle-probe", meta.version == 1, meta.purpose == "synthetic-technical-fixture",
              meta.image == "marker.png", meta.audio == "tone.m4a" else { throw Failure.invalid }
        let pixels = try Data(contentsOf: directory.appendingPathComponent("marker.png"))
        guard let image = UIImage(data: pixels), image.cgImage?.width == 24, image.cgImage?.height == 24 else {
            throw Failure.invalid
        }
        let url = directory.appendingPathComponent("tone.m4a")
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard format.channelCount == 1, format.sampleRate > 0 else { throw Failure.invalid }
        let seconds = Double(file.length) / format.sampleRate
        guard seconds >= 0.45, seconds <= 0.60,
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else { throw Failure.invalid }
        try file.read(into: pcm)
        guard pcm.frameLength > 0 else { throw Failure.invalid }
        return Self(info: meta, image: image, sound: url, seconds: seconds)
    }
}

/// Reading and playback are local only. Never enters the microphone, speech, or learner-data path.
struct BundledFixtureProbeView: View {
    @State private var fixture: BundledFixtureProbe?
    @State private var player: AVAudioPlayer?
    @State private var message = "正在读取测试资源…"

    var body: some View {
        List {
            Section("P1 随包资源验证") {
                Text("这里只验证资源是否随 App 安装，不是正式课程。")
                Text(message)
                if let fixture {
                    Text("JSON：\(fixture.info.id)（v\(fixture.info.version)）")
                    Image(uiImage: fixture.image).interpolation(.none).resizable()
                        .frame(width: 48, height: 48).accessibilityLabel("合成测试图片：蓝绿色圆点")
                    Button("播放半秒测试音") {
                        do {
                            player?.stop()
                            let next = try AVAudioPlayer(contentsOf: fixture.sound)
                            player = next
                            message = next.play() ? "已播放测试音，请确认能听见。" : "测试音未能开始播放。"
                        } catch {
                            message = "测试音读取失败。"
                        }
                    }
                }
            }
        }
        .navigationTitle("随包资源")
        .onAppear {
            do {
                fixture = try BundledFixtureProbe.load()
                message = "已在本机读取 JSON、图片和合成音频。"
            } catch {
                fixture = nil
                message = "随包资源缺失或无法解码。"
            }
        }
        .onDisappear {
            player?.stop()
            player = nil
        }
    }
}
