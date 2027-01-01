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
    /// Something is open or about to be: nothing else should ask for the screen.
    var isBusy: Bool { isShowing || pending != nil }
    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private var blocked = true
    @ObservationIgnored private var retry: Task<Void, Never>?

    func open(_ id: UUID) { pending = .drive(id) }
    func openRecap(_ week: String) { pending = .recap(week) }
    func openConvoy(_ code: String) { pending = .convoy(code) }

    /// Shows the waiting drive, or closes the popup when something urgent (the crash countdown) needs the screen.
    func update(splash: Bool, crashAlert: Bool) {
        blocked = splash || crashAlert
        if crashAlert { close(); return }
        showPending()
    }

    private func showPending() {
        retry?.cancel()
        guard !blocked, let page = pending else { return }
        // A tap or link that launches the app can get here before its screen is
        // active, and a popup asked for then may never open. Wait for it.
        guard let scene = Self.scene() else {
            retry = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(200))
                if !Task.isCancelled { self?.showPending() }
            }
            return
        }
        close()
        pending = nil
        let w = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: DriveSummaryWindowRoot(
            page: page,
            isUp: { [weak w] in w?.rootViewController?.presentedViewController != nil },
            onClose: { [weak self] in self?.close() }))
        host.view.backgroundColor = .clear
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
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive && $0.session.role == .windowApplication }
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
    let isUp: () -> Bool
    let onClose: () -> Void
    @State private var open = false
    @State private var opened = false
    @State private var look = Appearance.shared
    @State private var night = NightDrive.shared
    @AppStorage("displayMode") private var displayMode: DisplayMode = .dark

    var body: some View {
        Color.clear
            .ignoresSafeArea()
            .task { await openSheet() }
            .sheet(isPresented: $open, onDismiss: { if opened { onClose() } }) {
                content
                    .tint(look.accent)
                    .fontDesign(look.font.design)
                    .fontWeight(look.weight.fontWeight)
                    .dynamicTypeSize(look.typeSize)
                    .preferredColorScheme(night.isActive ? .dark : look.scheme(for: displayMode))
                    .colorMultiply(night.isActive ? night.multiply : .white)
            }
    }

    /// SwiftUI can drop a sheet that's asked for while the app is still starting. Ask
    /// again, and never leave this clear window covering the app with nothing on it.
    private func openSheet() async {
        for _ in 0..<8 {
            open = true
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(100))
                if isUp() { opened = true; return }
                if Task.isCancelled { return }
            }
            open = false
            try? await Task.sleep(for: .milliseconds(200))
            if Task.isCancelled { return }
        }
        onClose()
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
