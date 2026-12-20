import SwiftUI

struct UnavailableFeature: View {
    let feature: StudioFeature
    let explanation: String

    var body: some View {
        ContentUnavailableView {
            Label(feature.title, systemImage: feature.symbol)
        } description: {
            Text(explanation)
        }
        .navigationTitle(feature.title)
        .accessibilityIdentifier("pending." + feature.rawValue)
    }
}
