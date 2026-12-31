import MapKit
import Observation
import SwiftUI
import UIKit

/// Opens the "Drive Summary" popup when a "Drive saved" notification is tapped,
/// the weekly recap when that one is, and a convoy invite when its link is.
///
/// The popup lives in its own window on top of the app: SwiftUI drops a sheet
/// asked for while another one is open, and the tap can arrive on any screen
/// (or launch the app, before there is a screen at all).
@MainActor
@Observable
final class DriveSummaryPresenter {
    static let shared = DriveSummaryPresenter()

    enum Page: Equatable {
        case drive(UUID)
        /// The recap for the week with this key (WeeklyRecap.key).
        case recap(String)
        /// A convoy invite link with this code.
        case convoy(String)
    }

    /// Page waiting to be shown. RootView shows it once the load-in is over.
    private(set) var pending: Page?
    private(set) var isShowing = false
    @ObservationIgnored private var window: UIWindow?

    func open(_ id: UUID) { pending = .drive(id) }
    func openRecap(_ week: String) { pending = .recap(week) }
    func openConvoy(_ code: String) { pending = .convoy(code) }

    /// Shows the waiting drive, or closes the popup when something urgent (the crash countdown) needs the screen.
    func update(splash: Bool, crashAlert: Bool) {
        if crashAlert { close(); return }
        guard !splash, let page = pending, let scene = Self.scene() else { return }
        close()
        pending = nil
        let host = UIHostingController(rootView: DriveSummaryWindowRoot(page: page) { [weak self] in self?.close() })
        host.view.backgroundColor = .clear
        let w = UIWindow(windowScene: scene)
        w.windowLevel = .normal + 1
        w.backgroundColor = .clear
        w.rootViewController = host
        w.makeKeyAndVisible()
        window = w
        isShowing = true
    }

    func close() {
        guard let w = window else { return }
        window = nil
        isShowing = false
        w.isHidden = true
        w.windowScene?.windows.first { $0 !== w && !$0.isHidden }?.makeKey()
    }

    private static func scene() -> UIWindowScene? {
        let all = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return all.first { $0.activationState == .foregroundActive }
            ?? all.first { $0.activationState == .foregroundInactive }
            ?? all.first
    }
}

/// Watches for a tapped drive from RootView.
struct DriveSummaryHost: ViewModifier {
    let splash: Bool
    @State private var presenter = DriveSummaryPresenter.shared
    @State private var crash = CrashDetector.shared

    private struct Gate: Equatable { var pending: DriveSummaryPresenter.Page?; var splash, crash: Bool }

    func body(content: Content) -> some View {
        content.onChange(of: Gate(pending: presenter.pending, splash: splash, crash: crash.isAlerting), initial: true) { _, g in
            presenter.update(splash: g.splash, crashAlert: g.crash)
        }
    }
}

/// Clear window content that slides the sheet up, with the app's own look.
private struct DriveSummaryWindowRoot: View {
    let page: DriveSummaryPresenter.Page
    let onClose: () -> Void
    @State private var open = false
    @State private var look = Appearance.shared
    @State private var night = NightDrive.shared
    @AppStorage("displayMode") private var displayMode: DisplayMode = .dark

    var body: some View {
        Color.clear
            .ignoresSafeArea()
            .onAppear { open = true }
            .sheet(isPresented: $open, onDismiss: onClose) {
                content
                    .tint(look.accent)
                    .fontDesign(look.font.design)
                    .fontWeight(look.weight.fontWeight)
                    .dynamicTypeSize(look.typeSize)
                    .preferredColorScheme(night.isActive ? .dark : look.scheme(for: displayMode))
                    .colorMultiply(night.isActive ? night.multiply : .white)
            }
    }

    @ViewBuilder
    private var content: some View {
        switch page {
        case .drive(let id): DriveSummaryView(history: AppModel.shared.trip.history, id: id)
        case .recap(let key): WeeklyRecapSheet(history: AppModel.shared.trip.history, week: WeeklyRecap.week(key: key))
        case .convoy(let code): JoinConvoySheet(door: .code(code))
        }
    }
}

/// Everything about one saved drive, at a glance.
struct DriveSummaryView: View {
    let history: HistoryStore
    let id: UUID
    @State private var corners: Int?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let t = history.trip(id: id) {   // read live: addresses fill in a moment after the drive
                    summary(t)
                } else {
                    ContentUnavailableView("Drive not found", systemImage: "car",
                                           description: Text("This drive is no longer in your history."))
                }
            }
            .appBackground()
            .navigationTitle("Drive Summary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func summary(_ t: TripRecord) -> some View {
        List {
            if t.path.count >= 2 {
                Section { TripMap(trip: t).frame(height: 200).listRowInsets(EdgeInsets()) }
            }
            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 16) {
                    ForEach(Self.headline(t, corners: corners), id: \.label) { s in
                        VStack(spacing: 2) {
                            Text(s.value).font(.title2.weight(.bold)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.6)
                            Text(s.label).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.vertical, 6)
            }
            DriveReplaySection(trip: t)
            PostDriveSection(trip: t)
            DriveWeatherSection(trip: t, history: history)
            Section("Details") {
                LabeledContent("Date", value: t.start.formatted(date: .abbreviated, time: .omitted))
                LabeledContent("Time", value: "\(t.start.formatted(date: .omitted, time: .shortened)) – \(t.end.formatted(date: .omitted, time: .shortened))")
                LabeledContent("From", value: t.startLabel)
                LabeledContent("To", value: t.endLabel)
                LabeledContent("Vehicle", value: history.vehicle(id: t.vehicleID)?.title ?? t.kind.title)
                if t.kind.roadAlerts {
                    LabeledContent("Speed cameras passed", value: "\(t.cameraPasses)")
                    LabeledContent("Over-limit warnings", value: "\(t.overLimitAlerts)")
                }
            }
            SpeedRatingCard(trip: t)
            DriveSmoothnessCard(trip: t)
            DrivingDetailSections(trip: t) { history.removeEvent($0, from: id) }
            Section {
                NavigationLink("Edit trip and tax log") { TripDetailView(history: history, id: id) }
            }
        }
        .task(id: t.path.count) { corners = DriveNotifier.cornerCount(t) }
    }

    /// The big numbers. Times left out when an old drive doesn't have them.
    static func headline(_ t: TripRecord, corners: Int?) -> [(label: String, value: String)] {
        var out = [("Distance", String(format: "%.1f mi", t.miles)),
                   ("Drive time", formatDuration(t.duration)),
                   ("Top speed", String(format: "%.0f mph", t.maxSpeedMph))]
        if let r = SpeedRating.of(t) { out.append(("Average moving", String(format: "%.0f mph", r.averageMph))) }
        out.append(("Corners", corners.map(String.init) ?? "–"))
        if let s = t.stoppedSeconds { out.append(("Time stopped", TripClusterStats.clock(s))) }
        return out.map { (label: $0.0, value: $0.1) }
    }
}
