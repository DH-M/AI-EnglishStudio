import SwiftUI

// Exactly one projection is shared by the Canvas, feedback, and real touch/AX targets.
// Letterboxing/cropping never changes an object's logical room position.
private struct P41Projection {
    let scale: CGFloat
    let left, top: CGFloat
    init(_ size: CGSize, cover: Bool) {
        let width = size.width / 390, height = size.height / 420
        scale = max(0.001, cover ? max(width, height) : min(width, height))
        left = (size.width - 390 * scale) / 2
        top = (size.height - 420 * scale) * (cover ? 0.60 : 0.5)
    }
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        .init(x: left + x * scale, y: top + y * scale)
    }
    func region(_ r: CGRect, minimum: CGFloat = 0) -> CGRect {
        let c = point(r.midX, r.midY)
        let w = max(minimum, r.width * scale), h = max(minimum, r.height * scale)
        return .init(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)
    }
}

struct P41RoomArtwork: View {
    // The Today/Explore hero crops the editorial still, just like the approved prototype.
    var cover = true
    var body: some View {
        Canvas { context, size in
            let layout = P41Projection(size, cover: cover)
            var c = context
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(P41Ink.color(0xdfd3bd)))
            c.translateBy(x: layout.left, y: layout.top)
            c.scaleBy(x: layout.scale, y: layout.scale)
            P41Vectors.draw(P41Vectors.room, context: c)
        }
        .accessibilityHidden(true)
    }
}

struct P41SamPortrait: View {
    var body: some View {
        Canvas { context, size in
            var c = context
            c.scaleBy(x: size.width / 40, y: size.height / 40)
            P41Vectors.draw(P41Vectors.avatar, context: c)
        }
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .accessibilityHidden(true)
    }
}

private extension RoomObject {
    var area: CGRect {
        switch self {
        case .desk: return .init(x: 33, y: 245, width: 221, height: 39)
        case .cup: return .init(x: 80, y: 206, width: 55, height: 51)
        case .book: return .init(x: 275, y: 251, width: 68, height: 45)
        }
    }
    var accessibleName: String {
        switch self { case .cup: return "杯子"; case .book: return "书"; case .desk: return "书桌" }
    }
}

private struct P41DeskOutline: View {
    var body: some View {
        Canvas { original, size in
            let layout = P41Projection(size, cover: false)
            var c = original
            c.translateBy(x: layout.left, y: layout.top)
            c.scaleBy(x: layout.scale, y: layout.scale)
            // The rear edge disappears BEHIND the yellow cup. Do not outline
            // a rectangle that would name/highlight the cup during "A desk."
            var outline = Path()
            func segment(_ points: [CGPoint]) {
                guard let first = points.first else { return }
                outline.move(to: first)
                for point in points.dropFirst() { outline.addLine(to: point) }
            }
            segment([.init(x: 33,y: 253),.init(x: 46,y: 246),.init(x: 82,y: 246)])
            segment([.init(x: 134,y: 246),.init(x: 244,y: 246),.init(x: 254,y: 253),
                     .init(x: 254,y: 260),.init(x: 33,y: 260),.init(x: 33,y: 253)])
            segment([.init(x: 50,y: 262),.init(x: 46,y: 352)])
            segment([.init(x: 237,y: 262),.init(x: 244,y: 352)])
            c.stroke(outline, with: .color(P41Ink.paper), style: .init(lineWidth: 5, lineCap: .round, lineJoin: .round))
            c.stroke(outline, with: .color(P41Ink.green), style: .init(lineWidth: 2.3, lineCap: .round, lineJoin: .round, dash: [5, 2.5]))
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct P41RoomStage: View {
    let interactive: Bool
    let highlighted: RoomObject?
    let select: (RoomObject) -> Void

    private func target(_ o: RoomObject, in layout: P41Projection) -> some View {
        let r = layout.region(o.area, minimum: 44)
        return Button { select(o) } label: {
            Rectangle().fill(.clear).frame(width: r.width, height: r.height).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(o.accessibleName)
        .accessibilityHint("轻点听英语声音")
        .accessibilityValue(highlighted == o ? "highlighted" : "idle")
        .accessibilityIdentifier("p41.object." + o.rawValue)
        .position(x: r.midX, y: r.midY)
    }

    // Only the two wooden legs activate a desk below the tabletop. The empty floor
    // between them isn't a desk; the main tabletop button is the single AX element.
    private func legs(in layout: P41Projection) -> some View {
        Canvas { _, _ in }
            .contentShape(Path { p in
                for (a, b) in [(layout.point(49, 260), layout.point(46, 351)),
                               (layout.point(237, 260), layout.point(244, 351))] {
                    var line = Path(); line.move(to: a); line.addLine(to: b)
                    p.addPath(line.strokedPath(StrokeStyle(lineWidth: max(12, 14 * layout.scale), lineCap: .round)))
                }
            })
            .onTapGesture { select(.desk) }
            .accessibilityHidden(true)
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = P41Projection(geometry.size, cover: false)
            ZStack(alignment: .topLeading) {
                P41RoomArtwork(cover: false)
                if interactive {
                    legs(in: layout)
                    target(.desk, in: layout)
                    target(.book, in: layout)
                    target(.cup, in: layout)
                }
                if highlighted == .desk {
                    P41DeskOutline()
                } else if let o = highlighted {
                    let r = layout.region(o.area, minimum: 34)
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(P41Ink.paper.opacity(0.95), lineWidth: 5)
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(P41Ink.green, style: .init(lineWidth: 2.3, dash: [5, 2.5])))
                        .frame(width: r.width, height: r.height)
                        .position(x: r.midX, y: r.midY)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                Text("晨光书房")
                    .font(.caption.weight(.semibold)).foregroundStyle(P41Ink.green)
                    .padding(.horizontal, 11).padding(.vertical, 6)
                    .background(P41Ink.paper.opacity(0.95), in: Capsule())
                    .padding(10).allowsHitTesting(false).accessibilityHidden(true)
            }
            .clipped()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("My Room 房间场景")
        .accessibilityIdentifier("p41.room.art").assistantAvoid12()
    }
}
