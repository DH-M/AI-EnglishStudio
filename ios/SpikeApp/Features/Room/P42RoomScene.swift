import SwiftUI

/// The drawing, focus frame, drop hit-test and the native drag use the same room coordinates.
struct P42Map {
    enum Framing: Equatable {
        case lesson, summary
        var height: CGFloat { self == .lesson ? 402 : 162 }
        var originY: CGFloat { self == .lesson ? 5 : 200 }
    }
    var size: CGSize
    var framing: Framing = .lesson
    var scale: CGFloat { max(0.001, min(size.width / 390, size.height / framing.height)) }
    var x: CGFloat { (size.width - 390 * scale) / 2 }
    var y: CGFloat { (size.height - framing.height * scale) / 2 - framing.originY * scale }
    static let deskOffset = CGSize(width: -106, height: -35)
    func region(_ object: RoomObject, moved: CGSize = .zero) -> CGRect {
        var r: CGRect
        switch object {
        case .desk: r = CGRect(x: 33, y: 245, width: 221, height: 36)
        case .book: r = CGRect(x: 275 + moved.width, y: 251 + moved.height, width: 68, height: 45)
        case .cup: r = CGRect(x: 80, y: 206, width: 55, height: 51)
        }
        let w = max(44, r.width * scale), h = max(44, r.height * scale)
        return .init(x: x + r.midX * scale - w/2, y: y + r.midY * scale - h/2, width: w, height: h)
    }
    func destination(_ point: CGPoint) -> RoomObject? {
        // The cup and chair are identifiable wrong destinations; the empty floor is not.
        if region(.cup).contains(point) { return .cup }
        if region(.desk).contains(point) { return .desk }
        let chair = CGRect(x: x + 278 * scale, y: y + 212 * scale, width: 75 * scale, height: 86 * scale)
        return chair.contains(point) ? .book : nil
    }
}

struct P42RoomScene: View {
    let focus: AccessibilityFocusState<String?>.Binding
    let framing: P42Map.Framing
    let placed: Bool
    let demoOffset: CGFloat
    let selected: RoomObject?
    let broad: Bool
    let acceptingInput: Bool
    let draggable: Bool
    let tap: (RoomObject) -> Void
    let drop: (RoomObject?) -> Void
    let background: () -> Void
    @GestureState private var translation: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            let map = P42Map(size: geo.size, framing: framing)
            let factor = placed ? CGFloat(1) : demoOffset
            let progress = CGSize(width: P42Map.deskOffset.width * factor, height: P42Map.deskOffset.height * factor)
            let moved = CGSize(width: progress.width + translation.width / map.scale,
                               height: progress.height + translation.height / map.scale)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    var c = ctx
                    c.translateBy(x: map.x, y: map.y); c.scaleBy(x: map.scale, y: map.scale)
                    P41Vectors.draw(P41Vectors.roomLayers.back, context: c)
                    var b = c
                    b.translateBy(x: moved.width, y: moved.height)
                    P41Vectors.draw(P41Vectors.roomLayers.book, context: b)
                    P41Vectors.draw(P41Vectors.roomLayers.front, context: c)
                    if broad {
                        for rect in [CGRect(x: 25, y: 194, width: 235, height: 88), CGRect(x: 267, y: 203, width: 94, height: 98)] {
                            c.stroke(Path(roundedRect: rect, cornerRadius: 10), with: .color(P41Ink.green),
                                     style: StrokeStyle(lineWidth: 2.4, dash: [5, 3]))
                        }
                    }
                }
                .contentShape(Rectangle()).onTapGesture { if acceptingInput { background() } }.accessibilityHidden(true)
                target(.desk, map: map, moved: moved)
                target(.cup, map: map, moved: moved)
                target(.book, map: map, moved: moved)
                if let selected {
                    let r = map.region(selected, moved: moved)
                    RoundedRectangle(cornerRadius: 9).strokeBorder(P41Ink.paper, lineWidth: 4)
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(P41Ink.green, style: .init(lineWidth: 2, dash: [6, 3])))
                        .frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .coordinateSpace(name: "p42.scene")
            .clipped()
            .accessibilityElement(children: .contain).accessibilityIdentifier("p42.room")
        }
        .aspectRatio(390 / framing.height, contentMode: .fit).assistantAvoid12()
    }

    @ViewBuilder private func target(_ o: RoomObject, map: P42Map, moved: CGSize) -> some View {
        let r = map.region(o, moved: moved)
        let label: String = switch o { case .book: "书"; case .cup: "杯子"; case .desk: "书桌" }
        Group {
            if !acceptingInput {
                Color.clear.frame(width: r.width, height: r.height)
                    .accessibilityElement(children: .ignore).accessibilityAddTraits(.isImage)
            } else if o == .book, draggable {
                Rectangle().fill(.clear).frame(width: r.width, height: r.height).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("p42.scene"))
                        .updating($translation) { e, t, _ in
                            if hypot(e.translation.width, e.translation.height) >= 7 { t = e.translation }
                        }
                        .onEnded { e in
                            if hypot(e.translation.width, e.translation.height) < 7 { tap(.book) }
                            else { drop(map.destination(e.location)) }
                        })
                    .accessibilityElement().accessibilityAddTraits(.isButton)
                    .accessibilityAction { tap(.book) }
            } else {
                Button { tap(o) } label: {
                    Rectangle().fill(.clear).frame(width: r.width, height: r.height).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .accessibilityLabel(label)
        .accessibilityValue(placed && o == .book ? "在书桌上" : "")
        .accessibilityAddTraits(selected == o ? .isSelected : [])
        .accessibilityIdentifier("p42.object." + o.rawValue)
        .accessibilityFocused(focus, equals: "p42.object." + o.rawValue)
        .position(x: r.midX, y: r.midY)
    }
}
