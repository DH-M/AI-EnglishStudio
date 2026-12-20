import SwiftUI

struct TodayFeature: View {
    var body: some View {
        List {
            Section {
                Text("从「课程」打开 My Room，离线看图、听英语、保存进度。「语音练习」仍可录音和回听。")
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
