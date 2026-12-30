import SwiftUI

/// What CurveCrew shows on the CarPlay Dashboard without being a CarPlay app:
/// the drive card (Live Activity, small size) and the "Good road nearby"
/// widget. View only, big type, nothing to tap. In Shared so tests can draw them.

/// Live Activity in the small size: CarPlay (240x78, 240x100, 170x78 pt) and
/// the Apple Watch Smart Stack.
struct CarDriveCard: View {
    let title: String
    let s: DriveActivityAttributes.ContentState

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(limit: true)
            row(limit: false)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func row(limit: Bool) -> some View {
        HStack(spacing: 8) {
            VStack(spacing: -4) {
                Text("\(s.speedMph)")
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                    .foregroundStyle(s.over ? .red : .white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text("mph").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
            }
            .frame(width: 58)
            message
                .frame(minWidth: 72, idealWidth: 84, maxWidth: .infinity, alignment: .leading)
            if limit, let l = s.limitMph { SpeedLimitSign(limit: l) }
        }
    }

    /// One thing at a time: a camera first, then the next turn.
    @ViewBuilder
    private var message: some View {
        if let a = s.alert {
            // "Camera 35 mph · 800 ft": the distance first, so it's never cut off.
            let parts = a.components(separatedBy: " · ")
            VStack(alignment: .leading, spacing: 0) {
                Label(parts.last ?? a, systemImage: "camera.fill")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if parts.count > 1 { Text(parts[0]).font(.system(size: 14, weight: .semibold)).lineLimit(2) }
            }
            .foregroundStyle(.orange)
        } else if let n = s.next {
            VStack(alignment: .leading, spacing: 0) {
                if let d = s.nextIn {
                    Label(d, systemImage: TurnSymbol.name(for: n))
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .lineLimit(1)
                }
                Text(n).font(.system(size: 14, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.8)
            }
            .foregroundStyle(.white)
        } else {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text("No cameras close").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                    .lineLimit(2)
            }
            .foregroundStyle(.white)
        }
    }
}

struct SpeedLimitSign: View {
    let limit: Int
    /// 1 = 44x50 pt.
    var scale: CGFloat = 1

    var body: some View {
        VStack(spacing: 0) {
            Text("LIMIT").font(.system(size: 8 * scale, weight: .bold))
            Text("\(limit)").font(.system(size: 22 * scale, weight: .bold, design: .rounded))
        }
        .foregroundStyle(.black)
        .frame(width: 44 * scale, height: 50 * scale)
        .background(.white, in: RoundedRectangle(cornerRadius: 6 * scale))
        .overlay(RoundedRectangle(cornerRadius: 6 * scale).stroke(.black, lineWidth: 2 * scale).padding(2 * scale))
        .accessibilityElement()
        .accessibilityLabel("Speed limit \(limit)")
    }
}

/// Arrow for a turn instruction in words.
enum TurnSymbol {
    static func name(for instruction: String) -> String {
        let s = instruction.lowercased()
        if s.contains("u-turn") { return "arrow.uturn.down" }
        if s.contains("arrive") || s.contains("destination") { return "flag.checkered" }
        let soft = s.contains("slight") || s.contains("keep")
        if s.contains("left") { return soft ? "arrow.up.left" : "arrow.turn.up.left" }
        if s.contains("right") { return soft ? "arrow.up.right" : "arrow.turn.up.right" }
        return "arrow.up"
    }
}

/// The widget's face.
struct NearbyRoadCard: View {
    enum Content: Equatable {
        case road(NearestRoad)
        case noLocation, noneNear
    }
    let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label("Good road", systemImage: "road.lanes.curved.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.orange)
                .lineLimit(1)
            Spacer(minLength: 0)
            switch content {
            case .road(let n):
                Text(n.road.name)
                    .font(.system(size: 20, weight: .bold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                Text("\(n.awayText) \(n.direction)")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(.orange)
                Text("\(n.road.kind), \(Int(max(1, n.road.miles.rounded()))) mi long")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            case .noLocation:
                Text("Allow location for this widget to see roads near you.")
                    .font(.system(size: 14, weight: .semibold))
            case .noneNear:
                Text("No CurveCrew roads within \(Int(NearestRoad.maxMiles)) miles.")
                    .font(.system(size: 15, weight: .semibold))
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
