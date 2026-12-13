import WidgetKit
import SwiftUI
#if canImport(ActivityKit)
import ActivityKit

struct GosaActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var status: String
        var detail: String
    }
    var title: String
}

struct GosaLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GosaActivityAttributes.self) { context in
            HStack(spacing: 10) {
                Image(systemName: "sparkles").foregroundStyle(.purple)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.status).font(.headline)
                    if !context.state.detail.isEmpty {
                        Text(context.state.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer()
            }
            .padding()
            .activityBackgroundTint(.black.opacity(0.55))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Image(systemName: "sparkles").foregroundStyle(.purple) }
                DynamicIslandExpandedRegion(.center) { Text(context.state.status).font(.headline) }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            } compactLeading: {
                Image(systemName: "sparkles").foregroundStyle(.purple)
            } compactTrailing: {
                ProgressView().controlSize(.mini)
            } minimal: {
                Image(systemName: "sparkles").foregroundStyle(.purple)
            }
        }
    }
}
#endif

@main
struct GosaGPTWidgetsBundle: WidgetBundle {
    var body: some Widget {
        #if canImport(ActivityKit)
        GosaLiveActivity()
        #endif
    }
}
