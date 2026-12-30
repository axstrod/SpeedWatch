import CarPlay
import Observation
import SwiftUI
import UIKit
import WidgetKit

/// The big drive view on a screen the phone is connected to, by an HDMI
/// adapter or AirPlay. iOS copies the phone's screen there by default; while
/// CurveCrew is open it shows CarScreenView instead. Nothing on it can be
/// tapped, the phone keeps the controls.
@MainActor
@Observable
final class CarScreen {
    static let shared = CarScreen()
    static let defaultsKey = "carScreen"

    /// Off = iOS copies the whole phone screen.
    var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Self.defaultsKey)
            show()
        }
    }
    private(set) var isConnected = false
    @ObservationIgnored private var scene: UIWindowScene?
    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private var modeWatch: NSObjectProtocol?

    private init() {
        enabled = UserDefaults.standard.object(forKey: Self.defaultsKey) as? Bool ?? true
        modeWatch = NotificationCenter.default.addObserver(forName: UIScreen.modeDidChangeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in CarScreen.shared.fit() }
        }
    }

    func connected(_ s: UIWindowScene) {
        scene = s
        isConnected = true
        // The picture stops when the phone locks, so keep it awake for the drive.
        if AppModel.shared.trip.isActive { UIApplication.shared.isIdleTimerDisabled = true }
        print("SpeedWatch CAR SCREEN connected \(Int(s.coordinateSpace.bounds.width))x\(Int(s.coordinateSpace.bounds.height))")
        let screen = s.screen
        func name(_ m: UIScreenMode?) -> String { m.map { "\(Int($0.size.width))x\(Int($0.size.height))" } ?? "none" }
        print("SpeedWatch CAR SCREEN modes now \(name(screen.currentMode)) preferred \(name(screen.preferredMode)) all \(screen.availableModes.map(name).joined(separator: " "))")
        fflush(stdout)
        // iOS can start a screen in a small fallback mode. Ask for the one the screen itself prefers.
        if let best = screen.preferredMode, best.size != screen.currentMode?.size { screen.currentMode = best }
        show()
        // Some screens settle a moment after they connect, without telling the app.
        Task { @MainActor [weak self] in
            for wait in [1, 3, 6] {
                try? await Task.sleep(for: .seconds(wait))
                self?.fit()
            }
        }
    }

    func disconnected(_ s: UIScene) {
        guard s === scene else { return }
        window = nil
        scene = nil
        isConnected = false
        let trip = AppModel.shared.trip
        UIApplication.shared.isIdleTimerDisabled = trip.isActive && !trip.autoStarted
        print("SpeedWatch CAR SCREEN disconnected"); fflush(stdout)
    }

    private func show() {
        guard let scene, enabled else {
            window?.isHidden = true
            window = nil
            return
        }
        guard window == nil else { return }
        let w = UIWindow(windowScene: scene)
        w.rootViewController = CarScreenContainer(content: UIHostingController(rootView: CarScreenView()))
        w.isHidden = false      // not key: typing stays on the phone
        window = w
        fit()
    }

    /// A screen can connect at one size (720x480) and switch to its real one a
    /// moment later. The window doesn't follow by itself, so the view would stay
    /// small in a corner.
    func fit() {
        guard let scene, let window else { return }
        let size = Self.fullSize(scene: scene.coordinateSpace.bounds.size, screen: scene.screen.bounds.size)
        guard size != window.bounds.size else { return }
        window.frame = CGRect(origin: .zero, size: size)
        window.layoutIfNeeded()
        print("SpeedWatch CAR SCREEN size \(Int(size.width))x\(Int(size.height))"); fflush(stdout)
    }

    /// The screen's own size, unless it isn't known yet.
    static func fullSize(scene: CGSize, screen: CGSize) -> CGSize {
        screen.width > 0 && screen.height > 0 ? screen : scene
    }
}

/// A 1080p screen has 1080 points of height, so map street names (fixed size in
/// points) come out tiny. This lays the view out about 540 points high and
/// draws it at the matching pixel density, so names are readable and still sharp.
final class CarScreenContainer: UIViewController {
    private let content: UIViewController
    private var density: CGFloat?

    init(content: UIViewController) {
        self.content = content
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// How much bigger to draw on a screen this many points high.
    static func zoom(height: CGFloat) -> CGFloat { max(1, height / 540) }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        addChild(content)
        view.addSubview(content.view)
        content.didMove(toParent: self)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let z = Self.zoom(height: min(size.width, size.height))
        let density = max(1, view.traitCollection.displayScale) * z
        // Reading an override that was never set is a crash in UIKit, so remember it here.
        if self.density != density {
            self.density = density
            content.traitOverrides.displayScale = density
        }
        content.view.transform = .identity
        content.view.bounds = CGRect(x: 0, y: 0, width: size.width / z, height: size.height / z)
        content.view.center = CGPoint(x: size.width / 2, y: size.height / 2)
        content.view.transform = CGAffineTransform(scaleX: z, y: z)
    }
}

/// iOS makes this for a connected screen (Info.plist up to iOS 26, CarScreenRegistration from iOS 27).
final class CarScreenSceneDelegate: UIResponder, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let s = scene as? UIWindowScene else { return }
        CarScreen.shared.connected(s)
    }

    func sceneDidDisconnect(_ scene: UIScene) { CarScreen.shared.disconnected(scene) }

    // The screen changed size, or came back.
    func windowScene(_ s: UIWindowScene, didUpdate previous: UICoordinateSpace,
                     interfaceOrientation: UIInterfaceOrientation, traitCollection: UITraitCollection) { CarScreen.shared.fit() }
    @available(iOS 26.0, *)
    func windowScene(_ s: UIWindowScene, didUpdateEffectiveGeometry previous: UIWindowScene.Geometry) { CarScreen.shared.fit() }
    func sceneDidBecomeActive(_ scene: UIScene) { CarScreen.shared.fit() }
}

/// Sends a connected screen (and CarPlay) to its delegate; the phone's own
/// window stays with SwiftUI. iOS only offers these screens when their roles are
/// in Info.plist, so Xcode must not generate the scene manifest: its generated
/// one is empty and replaces ours (UIApplicationSceneManifest_Generation = NO).
final class SceneRoles: NSObject, UIApplicationDelegate {
    func application(_ app: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        print("SpeedWatch SCENE \(session.role.rawValue)"); fflush(stdout)
        if session.role == .windowExternalDisplayNonInteractive {
            let c = UISceneConfiguration(name: "Car screen", sessionRole: session.role)
            c.delegateClass = CarScreenSceneDelegate.self
            return c
        }
        if session.role == .carTemplateApplication {
            let c = UISceneConfiguration(name: "CarPlay", sessionRole: session.role)
            c.delegateClass = CarPlaySceneDelegate.self
            return c
        }
        return UISceneConfiguration(name: nil, sessionRole: session.role)
    }
}

/// Apps built with Xcode 27 have to ask for the connected screen from a view
/// controller; the Info.plist entry alone no longer does it. Xcode 26 builds
/// don't have this call and keep using Info.plist.
struct CarScreenRegistration: UIViewControllerRepresentable {
    var enabled: Bool

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ c: Controller, context: Context) { c.setEnabled(enabled) }

    final class Controller: UIViewController {
        private var registration: AnyObject?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isHidden = true
            #if compiler(>=6.4)
            if #available(iOS 27.0, *) {
                let c = UISceneConfiguration(name: "Car screen", sessionRole: .windowExternalDisplayNonInteractive)
                c.delegateClass = CarScreenSceneDelegate.self
                registration = registerSceneAccessory(.externalNonInteractive(sceneConfiguration: c))
            }
            #endif
        }

        func setEnabled(_ on: Bool) {
            loadViewIfNeeded()
            #if compiler(>=6.4)
            if #available(iOS 27.0, *) { (registration as? UISceneAccessoryRegistration)?.isEnabled = on }
            #endif
        }
    }
}

/// Keeps the "Good road nearby" widget current while you drive. iOS limits how
/// often widgets redraw, so only every couple of miles.
enum WidgetRefresh {
    static let everyMiles = 2.0
    static let everySeconds: TimeInterval = 5 * 60
    @MainActor private static var last: (miles: Double, at: Date)?

    static func isDue(miles: Double, now: Date, last: (miles: Double, at: Date)?) -> Bool {
        guard let last, miles >= last.miles else { return true }      // first fix of a drive
        return miles - last.miles >= everyMiles && now.timeIntervalSince(last.at) >= everySeconds
    }

    @MainActor
    static func moved(miles: Double, now: Date = Date()) {
        guard isDue(miles: miles, now: now, last: last) else { return }
        last = (miles, now)
        WidgetCenter.shared.reloadTimelines(ofKind: "nearbyRoad")
    }
}
