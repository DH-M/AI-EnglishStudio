import SwiftUI

struct TodayFeature: View {
    var body: some View {
        List {
            Section {
                Text("这版可以录音、回听，并尝试本机英文转写。课程还在准备中。")
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("AI English Studio")
            }
            Section("功能") {
                ForEach(StudioFeature.allCases.filter { $0 != .today }) { feature in
                    NavigationLink(value: StudioRoute.feature(feature)) {
                        Label(feature.title, systemImage: feature.symbol)
                    }
                    .accessibilityIdentifier("route." + feature.rawValue)
                }
            }
        }
        .navigationTitle(StudioFeature.today.title)
    }
}
