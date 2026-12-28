import SwiftUI
import UIKit

enum P43UIStyle {
    static let ink = P41LandingColors.ink
    static let paper = P41LandingColors.paper
    static let green = P41LandingColors.forest
    static let quiet = P41LandingColors.quiet
    static let line = P41LandingColors.line
    static func objectName(_ id:String) -> String { P43Content.name(id) }
    static func layoutName(_ layout:P43LayoutID) ->String {
        switch layout { case .morning:return "晨光书房";case .afternoon:return "午后书房"
        case .underDesk:return "杯子换个位置";case .writing:return "书写角"
        case .school:return "上学前";case .evening:return "晚上读书" }
    }
}
struct P43UIAction:View {
    let title:String, icon:String, id:String
    var primary=false, selected=false
    let action:()->Void
    var body:some View {
        Button(action:action) {
            HStack(spacing:8) {
                Image(systemName:icon).accessibilityHidden(true)
                Text(verbatim:title).multilineTextAlignment(.leading)
                    .fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:0)
                if selected { Image(systemName:"checkmark").accessibilityHidden(true) }
            }
            .font(.body.weight(primary ? .bold : .semibold))
            .padding(.horizontal,12).padding(.vertical,5)
            .frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
            .foregroundStyle(primary ? .white : P43UIStyle.green)
            .background(primary ? P43UIStyle.green : Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:12))
            .overlay{RoundedRectangle(cornerRadius:12).strokeBorder(primary ? .clear : P43UIStyle.line)}
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityIdentifier(id)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
struct P43UIKicker:View {
    let text:String
    var body:some View { Text(verbatim:text).font(.caption.weight(.semibold))
        .foregroundStyle(P41LandingColors.brass).accessibilityAddTraits(.isHeader) }
}
struct P43UIRoom:View {
    let picture:P43UIResources.Picture
    let artwork:UIImage
    let highlighted:String?
    let select:(String)->Void
    let interactive:Bool
    var prefix="p43.scene."
    var highlightedHint:String? = nil
    var selected:[String]=[]
    var body:some View {
        GeometryReader { g in
            let size=g.size
            ZStack(alignment:.topLeading) {
                Image(uiImage:artwork).resizable().scaledToFit().frame(width:size.width,height:size.height)
                    .accessibilityHidden(true).allowsHitTesting(false)
                // Small props are placed above broad background regions. The art and
                // all target centres use the same fitted image dimensions.
                ForEach(picture.objects.sorted{ ($0.rect[2]*$0.rect[3]) > ($1.rect[2]*$1.rect[3]) }) { spot in
                    let a=spot.rect
                    let w=min(size.width,max(44,CGFloat(a[2])*size.width))
                    let h=min(size.height,max(44,CGFloat(a[3])*size.height))
                    let x=min(size.width-w/2,max(w/2,CGFloat(a[0]+a[2]/2)*size.width))
                    let y=min(size.height-h/2,max(h/2,CGFloat(a[1]+a[3]/2)*size.height))
                    if interactive {
                        Button {select(spot.id)} label:{
                            RoundedRectangle(cornerRadius:7).fill(Color.clear)
                                .overlay{ if highlighted==spot.id || selected.contains(spot.id) {
                                    RoundedRectangle(cornerRadius:7).strokeBorder(.white,lineWidth:5)
                                    RoundedRectangle(cornerRadius:7).strokeBorder(P43UIStyle.green,style:.init(lineWidth:3,dash:[5,3]))
                                } }
                                .frame(width:w,height:h).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityLabel(P43UIStyle.objectName(spot.id))
                            .accessibilityValue(highlighted==spot.id || selected.contains(spot.id) ? (highlightedHint ?? "当前选择") : "")
                            .accessibilityIdentifier(prefix+spot.id)
                            .position(x:x,y:y)
                    } else if highlighted==spot.id {
                        RoundedRectangle(cornerRadius:7).strokeBorder(P43UIStyle.green,style:.init(lineWidth:3,dash:[5,3]))
                            .frame(width:w,height:h).position(x:x,y:y)
                            .accessibilityHidden(true).allowsHitTesting(false)
                    }
                }
            }
        }.aspectRatio(CGFloat(picture.width)/CGFloat(picture.height),contentMode:.fit)
            .clipShape(RoundedRectangle(cornerRadius:15))
            .overlay{RoundedRectangle(cornerRadius:15).strokeBorder(P43UIStyle.line)}
    }
}
struct P43UIObjectList:View {
    let objects:[String], prefix:String
    var selected:[String]=[]
    let select:(String)->Void
    var body:some View {
        LazyVGrid(columns:[GridItem(.adaptive(minimum:112),spacing:7)],alignment:.leading,spacing:7) {
            ForEach(objects,id:\.self) { object in
                P43UIAction(title:P43UIStyle.objectName(object),icon:"circle",id:prefix+object,selected:selected.contains(object)){select(object)}
            }
        }
    }
}
