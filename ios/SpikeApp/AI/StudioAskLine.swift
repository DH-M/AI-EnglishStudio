import SwiftUI
/// This control is created by the same rendered row, not a lookup into the answer key.
struct StudioAskLine: View {
    let visibleText:String, identifier:String
    @Environment(\.studioAskVisible) private var ask
    var body:some View {
        if let ask {
            StudioGatedButton("问这句") { ask(visibleText) }
                .font(.footnote).frame(minHeight:44).accessibilityLabel("问这句："+visibleText)
                .accessibilityIdentifier("courseAI.ask."+identifier)
        }
    }
}
