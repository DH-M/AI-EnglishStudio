import SwiftUI

/// Hit regions, VoiceOver semantics, both movable sprites and legal drop targets use
/// the same normalized projection. Only the learner's saved action changes the scene.
struct P42FormalScene: View {
    @Environment(\.studioWriteAdmission) private var admission
    let course: P42FormalCourse
    let state: P42FormalState
    let node: P42FormalCourse.Node?
    let selected: String?, demo: String?
    let exploring: Bool, broad: Bool
    let choose: (String) -> Void
    let drop: (String,P42FormalCourse.Zone?,String?) -> Void
    let blank: () -> Void
    private struct Moving: Equatable { let id:String, offset:CGSize }
    @GestureState private var drag: Moving? = nil

    private func center(_ item:P42FormalCourse.Item) -> CGPoint {
        var pos = state.positions
        if demo == item.id, let node {
            if let z = course.zones.first(where:{$0.destination == node.destination && $0.relation == node.relation}) {
                pos[item.id] = z.id
            } else if node.action == "pickup" { pos[item.id] = "held" }
        }
        if !exploring, node?.action == "pickup", selected == item.id, item.movable { pos[item.id] = "held" }
        if pos[item.id] == "held" { return CGPoint(x:item.id == "book" ? 0.38 : 0.62,y:0.47) }
        if let z = course.zones.first(where:{$0.id == pos[item.id]}) {
            // The original cup is on the left side of the desk; use distinct stationary
            // slots instead of covering it when the desk already holds a book.
            var x = z.anchorX
            if z.id == "on-desk", item.id == "cup" { x = 0.27 }
            if z.id == "on-chair", item.id == "cup", (pos["book"] ?? "on-chair") == "on-chair" { x = 0.90 }
            if z.id == "under-desk", item.id == "cup" { x = 0.52 }
            return .init(x:x,y:z.anchorY)
        }
        return .init(x:item.x + item.w/2,y:item.y + item.h/2)
    }
    private func rect(_ i:P42FormalCourse.Item,size:CGSize) -> CGRect {
        let p = center(i), w = max(44,i.w*size.width), h = max(44,i.h*size.height)
        return CGRect(x:p.x*size.width-w/2,y:p.y*size.height-h/2,width:w,height:h)
    }
    private func pointZone(_ p:CGPoint,in size:CGSize) -> P42FormalCourse.Zone? {
        let normalized = CGPoint(x:p.x/size.width,y:p.y/size.height)
        return course.zones.first { z in CGRect(x:z.x,y:z.y,width:z.w,height:z.h).contains(normalized) }
    }
    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment:.topLeading) {
                Canvas { original, _ in
                    var ctx = original; ctx.scaleBy(x:size.width/390,y:size.height/402); ctx.translateBy(x:0,y:-5)
                    let layers = P41Vectors.roomLayers
                    P41Vectors.draw(layers.back,context:ctx)
                    func movable(_ id:String,_ paths:[P41Vectors.Layer]) {
                        guard let obj = course.item(id) else { return }
                        let point = center(obj)
                        var c = ctx
                        let move = drag?.id == id ? (drag?.offset ?? .zero) : .zero
                        c.translateBy(x:(point.x-obj.x-obj.w/2)*390 + move.width*390/size.width,
                                      y:(point.y-obj.y-obj.h/2)*402 + move.height*402/size.height)
                        P41Vectors.draw(paths,context:c)
                    }
                    movable("book", layers.book)
                    // First seven foreground paths are shadow + handle + body + rim of the yellow cup.
                    movable("cup", Array(layers.front.prefix(7)))
                    P41Vectors.draw(Array(layers.front.dropFirst(7)),context:ctx)
                }
                .contentShape(Rectangle()).onTapGesture { if node != nil { admission.perform(blank) } }.accessibilityHidden(true)
                if broad {
                    ForEach([0.18,0.64],id:\.self) { x in
                        RoundedRectangle(cornerRadius:12).strokeBorder(style:.init(lineWidth:2,dash:[6,3]))
                            .foregroundStyle(P41Ink.green).frame(width:size.width*0.40,height:size.height*0.30)
                            .position(x:size.width*x,y:size.height*0.61)
                    }.allowsHitTesting(false).accessibilityHidden(true)
                }
                ForEach(course.objects.sorted { $0.layer < $1.layer }) { obj in
                    let r = rect(obj,size:size)
                    Group {
                        if node == nil && !exploring {
                            Color.clear.accessibilityElement(children:.ignore).accessibilityAddTraits(.isImage)
                        } else if obj.movable && node?.action == "place" && !exploring {
                            Rectangle().fill(.clear).contentShape(Rectangle())
                                .gesture(DragGesture(minimumDistance:0,coordinateSpace:.named("p42f.room"))
                                    .updating($drag) { event,v,_ in
                                        if !admission.locked(), hypot(event.translation.width,event.translation.height) >= 7 { v = Moving(id:obj.id,offset:event.translation) }
                                    }.onEnded { e in
                                        guard !admission.locked() else { return }
                                        if hypot(e.translation.width,e.translation.height) < 7 { choose(obj.id) }
                                        else {
                                            let zone = pointZone(e.location,in:size)
                                            let actual = course.objects.filter { $0.id != obj.id && rect($0,size:size).contains(e.location) }.max { $0.layer < $1.layer }
                                            // A visibly different movable item outranks table/seat overlap; do not accept landing on the cup as the desk.
                                            if actual?.movable == true { drop(obj.id,nil,actual?.id) }
                                            else { drop(obj.id,zone,actual?.id) }
                                        }
                                    })
                                .accessibilityElement().accessibilityAddTraits(.isButton)
                                .accessibilityAction { admission.perform { choose(obj.id) } }
                        } else {
                            StudioGatedButton { choose(obj.id) } label: { Rectangle().fill(.clear).contentShape(Rectangle()) }
                                .buttonStyle(.plain)
                        }
                    }
                    .frame(width:r.width,height:r.height)
                    .overlay { if selected == obj.id || demo == obj.id {
                        RoundedRectangle(cornerRadius:8).strokeBorder(P41Ink.green,style:.init(lineWidth:2.5,dash:[5,3]))
                            .allowsHitTesting(false).accessibilityHidden(true)
                    } }
                    .accessibilityLabel(obj.label)
                    .accessibilityValue(positionLabel(obj.id))
                    .accessibilityAddTraits(selected == obj.id ? .isSelected : [])
                    .accessibilityIdentifier("p42f.object."+obj.id)
                    .position(x:r.midX,y:r.midY)
                }
            }.coordinateSpace(name:"p42f.room").clipped()
        }.aspectRatio(390.0/402.0,contentMode:.fit)
            .accessibilityElement(children:.contain).accessibilityIdentifier("p42f.room").assistantAvoid12()
    }
    private func positionLabel(_ id:String) -> String {
        if !exploring, node?.action == "pickup", selected == id { return "暂时拿起，可放回原位" }
        guard let p = state.position(of:id,in:course) else { return "" }
        if p == "held" { return "已拿起" }
        guard let z = course.zones.first(where:{$0.id == p}),let obj = course.item(z.destination) else { return "" }
        return "在" + obj.label + (z.relation == "under" ? "下方" : "上")
    }
}
