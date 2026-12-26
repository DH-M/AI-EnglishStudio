import SwiftUI

/// The caller owns audio and any learning facts. This row owns only its disclosure.
struct P42EnglishPlaybackRow: View {
    let english: String
    let chinese: String?
    let identifier: String
    let playIdentifier: String?
    let play: () -> Void
    let onReveal: () -> Void

    @ScaledMetric(relativeTo: .body) private var speakerWidth: CGFloat = 21
    @State private var showsTranslation = false
    private let speakerSpacing: CGFloat = 6

    init(english: String, chinese: String?, identifier: String, playIdentifier: String? = nil,
         play: @escaping () -> Void, onReveal: @escaping () -> Void = {}) {
        self.english = english
        self.chinese = chinese
        self.identifier = identifier
        self.playIdentifier = playIdentifier
        self.play = play
        self.onReveal = onReveal
    }

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
        P42PlaybackLineLayout(bodyInset: speakerWidth + speakerSpacing) {
            StudioGatedButton(action: play) {
                HStack(alignment: .firstTextBaseline, spacing: speakerSpacing) {
                    Image(systemName: "speaker.wave.2.fill")
                        .frame(width: speakerWidth)
                        .accessibilityHidden(true)
                    Text(verbatim: english)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.body.weight(.medium))
                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(P41Ink.green)
            .accessibilityLabel("播放 " + english)
            .accessibilityIdentifier(playIdentifier ?? identifier + ".play")

            if let chinese {
                StudioGatedButton { showsTranslation.toggle() } label: {
                    Text("译")
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .foregroundStyle(P41Ink.green)
                        .background(P41Ink.green.opacity(showsTranslation ? 0.16 : 0.06), in: Capsule())
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("译，" + english)
                .accessibilityValue(showsTranslation ? "已展开" : "已收起")
                .accessibilityAddTraits(showsTranslation ? .isSelected : [])
                .accessibilityIdentifier(identifier + ".toggle")

                if showsTranslation {
                    Text(verbatim: chinese)
                        .font(.callout)
                        .foregroundStyle(P41Ink.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(identifier + ".chinese")
                        .onAppear(perform: onReveal)
                }
            }
        }
        StudioAskLine(visibleText:english,identifier:identifier)
        }
        .onChange(of: identifier) { _, _ in showsTranslation = false }
    }
}

/// Reserve room for the translation button beside the English. Measure the
/// actual Chinese text before deciding whether it fits the remaining width.
private struct P42PlaybackLineLayout: Layout {
    let bodyInset: CGFloat
    private let gap: CGFloat = 3

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(for: proposal.width, subviews: subviews)
        let contentWidth = frames.map(\.maxX).max() ?? 0
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? contentWidth
        return CGSize(width: max(width, contentWidth), height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(for: bounds.width, subviews: subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(for proposedWidth: CGFloat?, subviews: Subviews) -> [CGRect] {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        guard !ideal.isEmpty else { return [] }
        let idealWidth = ideal.map(\.width).reduce(0, +) + CGFloat(ideal.count - 1) * gap
        let width = max(44, proposedWidth.flatMap { $0.isFinite ? $0 : nil } ?? idealWidth)
        let toggleWidth = ideal.count > 1 ? ideal[1].width : 0
        let reserved = toggleWidth > 0 ? toggleWidth + gap : 0
        let playWidth = min(ideal[0].width, max(44, width - reserved))
        let playSize = subviews[0].sizeThatFits(ProposedViewSize(width: playWidth, height: nil))
        var frames = [CGRect(origin: .zero, size: playSize)]
        guard ideal.count > 1 else { return frames }

        // At extreme Dynamic Type / unusually narrow split views, preserve both
        // touch targets rather than overlap or truncate the English title.
        if width - reserved < max(44, bodyInset + 44) || playSize.width + reserved > width {
            let fullPlay = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
            frames[0].size = fullPlay
            let toggleX = min(bodyInset, max(0, width - toggleWidth))
            let toggle = CGRect(x: toggleX, y: fullPlay.height, width: toggleWidth, height: ideal[1].height)
            frames.append(toggle)
            if ideal.count > 2 {
                let x = min(bodyInset, max(0, width - 44))
                let size = subviews[2].sizeThatFits(ProposedViewSize(width: width - x, height: nil))
                frames.append(CGRect(origin: CGPoint(x: x, y: toggle.maxY), size: size))
            }
            return frames
        }

        let lineHeight = max(playSize.height, ideal[1].height)
        frames[0].origin.y = lineHeight - playSize.height
        let toggle = CGRect(x: playSize.width + gap, y: lineHeight - ideal[1].height,
                            width: toggleWidth, height: ideal[1].height)
        frames.append(toggle)
        guard ideal.count > 2 else { return frames }

        let inline = toggle.maxX + gap + ideal[2].width <= width
        let x = inline ? toggle.maxX + gap : bodyInset
        let size = subviews[2].sizeThatFits(ProposedViewSize(width: max(0, width - x), height: nil))
        let y = inline ? max(0, toggle.midY - size.height / 2) : lineHeight
        frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
        return frames
    }
}
