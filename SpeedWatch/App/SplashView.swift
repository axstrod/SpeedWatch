import SwiftUI

/// The animated load-in: picks up exactly where the static launch screen
/// (same logo, same background, same spot) leaves off, sweeps the gauge,
/// shows the name, then fades into the app. About 1.6 seconds; tap to skip.
struct SplashView: View {
    var onDone: () -> Void
    @State private var sweep: CGFloat = 0
    @State private var logoScale: CGFloat = 1
    @State private var showName = false
    @State private var glow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let background = Color(red: 0.020, green: 0.024, blue: 0.055)
    static let amber = Color(red: 1.0, green: 0.66, blue: 0.13)

    var body: some View {
        ZStack {
            Self.background.ignoresSafeArea()
            RadialGradient(colors: [Self.amber.opacity(glow ? 0.22 : 0), .clear], center: .center,
                           startRadius: 40, endRadius: 360)
                .ignoresSafeArea()
            ZStack {
                Circle()
                    .trim(from: 0, to: sweep * 0.75)
                    .stroke(Self.amber, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(135))
                    .frame(width: 300, height: 300)
                    .shadow(color: Self.amber.opacity(0.6), radius: 10)
                Image("LaunchLogo")
                    .resizable()
                    .frame(width: 240, height: 240)
                    .scaleEffect(logoScale)
            }
            VStack(spacing: 6) {
                Spacer()
                Text("SPEEDWATCH")
                    .font(.system(size: 30, weight: .heavy, design: .rounded).width(.expanded))
                    .tracking(4)
                    .foregroundStyle(.white)
                Text("Know the road ahead")
                    .font(.system(.subheadline, design: .rounded).weight(.medium))
                    .foregroundStyle(Self.amber)
            }
            .padding(.bottom, 90)
            .opacity(showName ? 1 : 0)
            .offset(y: showName ? 0 : 16)
        }
        .contentShape(Rectangle())
        .onTapGesture { onDone() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("SpeedWatch")
        .task {
            if reduceMotion {
                showName = true; sweep = 1
                try? await Task.sleep(for: .milliseconds(700))
                onDone(); return
            }
            withAnimation(.easeOut(duration: 0.8)) { sweep = 1; glow = true }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.6).delay(0.15)) { logoScale = 0.92 }
            withAnimation(.easeOut(duration: 0.45).delay(0.35)) { showName = true }
            try? await Task.sleep(for: .milliseconds(1500))
            onDone()
        }
    }

    /// CI and UI-test launches skip it so screenshots and taps aren't delayed.
    static var wanted: Bool {
        let args = ProcessInfo.processInfo.arguments
        return !(args.contains(where: { $0.hasPrefix("-SW") }) || args.contains("-UITest"))
    }
}
