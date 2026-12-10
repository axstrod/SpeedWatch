import ActivityKit
import SwiftUI
import WidgetKit

@main
struct SpeedWatchWidgetsBundle: WidgetBundle {
    var body: some Widget {
        DriveLiveActivity()
    }
}

struct DriveLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DriveActivityAttributes.self) { ctx in
            LockScreenDrive(title: ctx.attributes.title, s: ctx.state)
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
                    if let l = s.limitMph { LimitSign(limit: l) }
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
            if let l = s.limitMph { LimitSign(limit: l) }
        }
        .padding()
    }
}

private struct LimitSign: View {
    let limit: Int
    var body: some View {
        VStack(spacing: 0) {
            Text("LIMIT").font(.system(size: 8, weight: .bold))
            Text("\(limit)").font(.system(size: 22, weight: .bold, design: .rounded))
        }
        .foregroundStyle(.black)
        .frame(width: 44, height: 50)
        .background(.white, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.black, lineWidth: 2).padding(2))
    }
}
