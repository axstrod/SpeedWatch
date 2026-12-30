import ActivityKit
import SwiftUI
import WidgetKit

@main
struct SpeedWatchWidgetsBundle: WidgetBundle {
    var body: some Widget {
        DriveLiveActivity()
        NearbyRoadWidget()
    }
}

struct DriveLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DriveActivityAttributes.self) { ctx in
            DriveCard(title: ctx.attributes.title, s: ctx.state)
                .activityBackgroundTint(Color.black.opacity(0.85))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { ctx in
            let s = ctx.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(s.speedMph)").font(.system(size: 34, weight: .bold, design: .rounded)).foregroundStyle(s.over ? .red : .white)
                        Text("mph").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let l = s.limitMph { SpeedLimitSign(limit: l) }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        if let a = s.alert { Label(a, systemImage: "camera.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.orange) }
                        if let n = s.next { Label(n, systemImage: "arrow.turn.up.right").font(.subheadline) }
                        if s.alert == nil && s.next == nil { Text(ctx.attributes.title).font(.subheadline).foregroundStyle(.secondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Text("\(s.speedMph)").font(.system(.body, design: .rounded).weight(.bold)).foregroundStyle(s.over ? .red : .white)
            } compactTrailing: {
                if s.alert != nil { Image(systemName: "camera.fill").foregroundStyle(.orange) }
                else if let l = s.limitMph { Text("\(l)").font(.caption.weight(.bold)) }
                else { Image(systemName: "steeringwheel") }
            } minimal: {
                Text("\(s.speedMph)").font(.caption.weight(.bold)).foregroundStyle(s.over ? .red : .white)
            }
        }
        .withCarPlaySize()
    }
}

private extension WidgetConfiguration {
    /// Our own layout on the CarPlay Dashboard and Apple Watch, instead of the
    /// one iOS makes from the Dynamic Island pieces.
    func withCarPlaySize() -> some WidgetConfiguration {
        if #available(iOS 18.0, *) {
            return supplementalActivityFamilies([.small])
        } else {
            return self
        }
    }
}

private struct DriveCard: View {
    let title: String
    let s: DriveActivityAttributes.ContentState

    var body: some View {
        if #available(iOS 18.0, *) {
            BySize(title: title, s: s)
        } else {
            LockScreenDrive(title: title, s: s)
        }
    }

    @available(iOS 18.0, *)
    private struct BySize: View {
        @Environment(\.activityFamily) private var family
        let title: String
        let s: DriveActivityAttributes.ContentState

        var body: some View {
            if family == .small { CarDriveCard(title: title, s: s) } else { LockScreenDrive(title: title, s: s) }
        }
    }
}

private struct LockScreenDrive: View {
    let title: String
    let s: DriveActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 14) {
            VStack(spacing: 0) {
                Text("\(s.speedMph)").font(.system(size: 40, weight: .bold, design: .rounded)).foregroundStyle(s.over ? .red : .white)
                Text("mph").font(.caption2).foregroundStyle(.white.opacity(0.6))
            }
            .frame(minWidth: 70)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
                if let a = s.alert { Label(a, systemImage: "camera.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.orange) }
                if let n = s.next { Label(n, systemImage: "arrow.turn.up.right").font(.subheadline).foregroundStyle(.white) }
                if s.alert == nil && s.next == nil { Text("No cameras close").font(.subheadline).foregroundStyle(.white.opacity(0.7)) }
            }
            Spacer(minLength: 0)
            if let l = s.limitMph { SpeedLimitSign(limit: l) }
        }
        .padding()
    }
}
