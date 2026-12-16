import AudioToolbox
import AVFoundation
import CoreLocation
import CoreMotion
import Foundation
import MessageUI
import Observation
import SwiftUI
import UIKit
import UserNotifications

/// The rule that decides a crash, kept apart from sensors so it can be tested.
/// A crash is a hard impact (≥ 4 g) while moving at 20 mph or more in the
/// 5 seconds before, followed by the car stopping (≤ 3 mph) within 15 seconds.
/// A phone dropped in a moving car doesn't trigger it, because the car keeps
/// going; a hard pothole doesn't either, for the same reason.
struct CrashLogic {
    static let impactG = 4.0
    static let movingMph = 20.0
    static let stoppedMph = 3.0
    static let lookBack = 5.0
    static let stopWindow = 15.0

    private var speeds: [(t: Double, mph: Double)] = []
    private(set) var impactAt: Double?
    private(set) var impactG: Double = 0

    /// A speed fix (mph, from GPS). Returns true when a crash is confirmed.
    mutating func speed(_ mph: Double, at t: Double) -> Bool {
        speeds.append((t, mph))
        speeds.removeAll { t - $0.t > 30 }
        if let i = impactAt {
            if t - i > Self.stopWindow { impactAt = nil; return false }
            if mph <= Self.stoppedMph && t >= i { impactAt = nil; return true }
        }
        return false
    }

    /// A motion sample: user acceleration magnitude in g.
    mutating func impact(_ g: Double, at t: Double) {
        guard g >= Self.impactG, impactAt == nil else { return }
        let before = speeds.filter { $0.t <= t && t - $0.t <= Self.lookBack }.map(\.mph).max() ?? 0
        guard before >= Self.movingMph else { return }
        impactAt = t
        impactG = g
    }
}

/// Crash detection with an automatic SOS text to an emergency contact.
/// Runs only while a drive is being recorded. After a detected crash the
/// phone sounds an alarm for 30 seconds; if nobody taps "I'm OK", SpeedWatch
/// texts the contact your location. iPhone 14 and later also have Apple's own
/// Crash Detection, which calls emergency services; this adds the text to a
/// friend, which matters most on solo runs with no signal for a call.
@MainActor
@Observable
final class CrashDetector {
    static let shared = CrashDetector()
    static let countdownSeconds = 30

    enum Phase: Equatable { case idle, countdown(Date), sending, sent, needsManualSend(String), cancelled }

    private(set) var phase: Phase = .idle
    var isAlerting: Bool {
        get { phase != .idle }
        set { if !newValue { dismiss() } }
    }

    var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "crashDetection") }
        set { UserDefaults.standard.set(newValue, forKey: "crashDetection"); if newValue { requestNotifications() } }
    }
    var contactName: String {
        get { UserDefaults.standard.string(forKey: "sosContactName") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "sosContactName") }
    }
    var contactPhone: String {
        get { UserDefaults.standard.string(forKey: "sosContactPhone") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "sosContactPhone") }
    }
    var myName: String {
        get { UserDefaults.standard.string(forKey: "sosMyName") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "sosMyName") }
    }
    var isReady: Bool { enabled && Self.validPhone(contactPhone) }

    /// The user's own wording. {name}, {road} and {time} are filled in; the
    /// location link and the "sent automatically" note are always added after it.
    static let defaultTemplate = "{name} may have crashed on {road} at {time}."
    var template: String {
        get { UserDefaults.standard.string(forKey: "sosTemplate").flatMap { $0.isEmpty ? nil : $0 } ?? Self.defaultTemplate }
        set { UserDefaults.standard.set(newValue, forKey: "sosTemplate") }
    }
    /// Ask before every drive (default) or use the remembered choice.
    var askBeforeDrive: Bool {
        get { UserDefaults.standard.object(forKey: "sosAskBeforeDrive") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "sosAskBeforeDrive") }
    }
    /// The last choice; also used for drives that start on their own (auto-detected, CarPlay, convoy).
    var rememberedChoice: Bool {
        get { UserDefaults.standard.object(forKey: "sosRememberedChoice") as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: "sosRememberedChoice") }
    }
    /// This drive's choice from the pre-drive prompt (nil = use the remembered choice).
    private(set) var armedThisDrive: Bool?
    var isArmed: Bool { isReady && (armedThisDrive ?? rememberedChoice) }
    @ObservationIgnored private var road: String?

    static let disclaimer = "Crash detection can miss a crash or mistake a hard jolt for one. It doesn't call 911 and doesn't replace Apple's Crash Detection or emergency services. Texts go out automatically only when SpeedWatch's texting service is set up and you have signal; otherwise you get a one-tap button to send it yourself."

    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private let queue = OperationQueue()
    @ObservationIgnored private var logic = CrashLogic()
    @ObservationIgnored private var lastFix: CLLocation?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var alarm: Timer?
    @ObservationIgnored private let speech = AVSpeechSynthesizer()

    private init() { queue.maxConcurrentOperationCount = 1; queue.name = "SpeedWatch.crash" }

    nonisolated static func validPhone(_ s: String) -> Bool {
        s.filter(\.isNumber).count >= 10
    }

    // MARK: Trip hooks

    func tripStarted() {
        guard isArmed, motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        print("SpeedWatch CRASH armed for this drive"); fflush(stdout)
        logic = CrashLogic()
        motion.deviceMotionUpdateInterval = 1.0 / 50
        motion.startDeviceMotionUpdates(to: queue) { [weak self] m, _ in
            guard let m else { return }
            let a = m.userAcceleration
            let g = (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()
            guard g >= CrashLogic.impactG else { return }
            let t = m.timestamp
            Task { @MainActor in self?.impact(g, uptime: t) }
        }
    }

    func tripStopped() {
        motion.stopDeviceMotionUpdates()
        armedThisDrive = nil
    }

    /// Fills the user's template. Pure, so it's unit-tested.
    nonisolated static func fill(_ template: String, name: String, road: String?, time: Date) -> String {
        template
            .replacingOccurrences(of: "{name}", with: name.isEmpty ? "Your friend" : name)
            .replacingOccurrences(of: "{road}", with: road.flatMap { $0.isEmpty ? nil : $0 } ?? "an unknown road")
            .replacingOccurrences(of: "{time}", with: time.formatted(date: .omitted, time: .shortened))
    }

    // MARK: Before each drive

    /// Runs `go` after the user picks SOS on or off for this drive (or straight
    /// away when they've chosen not to be asked). Shown over whatever is on screen.
    func beforeDrive(_ go: @escaping () -> Void) {
        let ci = ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("-SW") || $0 == "-UITest" }
        guard askBeforeDrive, !ci else { go(); return }
        let host = UIHostingController(rootView: CrashDrivePrompt { [weak self] on, remember in
            self?.armedThisDrive = on
            self?.rememberedChoice = on
            if remember { self?.askBeforeDrive = false }
            Self.topController()?.dismiss(animated: true) { go() }
        })
        host.modalPresentationStyle = .pageSheet
        host.sheetPresentationController?.detents = [.large()]
        host.isModalInPresentation = true
        guard let top = Self.topController() else { go(); return }
        top.present(host, animated: true)
    }

    private static func topController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive } ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController ?? scene?.windows.first?.rootViewController
        while let p = top?.presentedViewController, !p.isBeingDismissed { top = p }
        return top
    }

    /// The road for {road}: the run's current road, else a street-name lookup.
    private func findRoad() {
        if AppModel.shared.run.isActive, let r = AppModel.shared.run.guide?.stayOn, !r.isEmpty { road = r; return }
        if let step = AppModel.shared.nav.progress?.nextManeuver?.instruction {
            let r = RunGuide.roadName(in: step)
            if !r.isEmpty { road = r }
        }
        guard let l = lastFix else { return }
        CLGeocoder().reverseGeocodeLocation(l) { [weak self] marks, _ in
            let name = marks?.first?.thoroughfare
            Task { @MainActor in if let name, !name.isEmpty { self?.road = name } }
        }
    }

    func fix(_ l: CLLocation) {
        lastFix = l
        guard l.speed >= 0 else { return }
        if logic.speed(l.speed * 2.23694, at: ProcessInfo.processInfo.systemUptime) { trigger(g: logic.impactG) }
    }

    private func impact(_ g: Double, uptime: Double) {
        logic.impact(g, at: uptime)
        if logic.impactAt != nil { print(String(format: "SpeedWatch CRASH impact %.1f g", g)); fflush(stdout) }
    }

    // MARK: Alert

    @ObservationIgnored private var testing = false

    func trigger(g: Double = 0, test: Bool = false) {
        guard phase == .idle || phase == .cancelled else { return }
        testing = test
        print(String(format: "SpeedWatch CRASH DETECTED %.1f g", g)); fflush(stdout)
        let deadline = Date().addingTimeInterval(TimeInterval(Self.countdownSeconds))
        phase = .countdown(deadline)
        road = nil
        findRoad()
        notify()
        let line = "Crash detected. Tap I'm OK to cancel, or SpeedWatch will text \(contactName.isEmpty ? "your emergency contact" : contactName) in \(Self.countdownSeconds) seconds."
        speech.speak(AVSpeechUtterance(string: line))
        alarm?.invalidate()
        alarm = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { _ in
            AudioServicesPlayAlertSound(SystemSoundID(1005))
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(Self.countdownSeconds), repeats: false) { [weak self] _ in
            Task { @MainActor in await self?.sendSOS() }
        }
    }

    func imOK() {
        stopAlarm()
        phase = .cancelled
        print("SpeedWatch CRASH CANCELLED"); fflush(stdout)
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }

    func dismiss() { stopAlarm(); phase = .idle }

    private func stopAlarm() {
        timer?.invalidate(); timer = nil
        alarm?.invalidate(); alarm = nil
        speech.stopSpeaking(at: .immediate)
    }

    var message: String {
        var text = "SpeedWatch crash alert: " + Self.fill(template, name: myName, road: road, time: Date())
        if let l = lastFix {
            text += String(format: " Location: https://maps.apple.com/?ll=%.6f,%.6f&q=Crash", l.coordinate.latitude, l.coordinate.longitude)
            text += " (within about \(Units.distance(max(5, l.horizontalAccuracy))))."
        } else {
            text += " Location unknown."
        }
        text += " Sent automatically because they didn't tap I'm OK within \(Self.countdownSeconds) seconds. Call them, and call 911 if you can't reach them."
        return text
    }

    /// Texts the contact through the server (Twilio, when set up). If that
    /// isn't possible (no signal, server not set up), the alert screen shows a
    /// one-tap Messages button with the text ready.
    func sendSOS() async {
        stopAlarm()
        guard case .countdown = phase else { return }
        if testing { phase = .cancelled; testing = false; return }   // a test never texts anyone
        phase = .sending
        let text = message
        do {
            _ = try await Supabase.shared.function("sos", json: ["to": contactPhone, "message": text])
            phase = .sent
            print("SpeedWatch CRASH SOS SENT"); fflush(stdout)
        } catch {
            phase = .needsManualSend(text)
            print("SpeedWatch CRASH SOS MANUAL \(error)"); fflush(stdout)
        }
        notify(sent: phase == .sent)
    }

    // MARK: Notifications (the phone may be locked in a mount)

    private func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notify(sent: Bool? = nil) {
        let c = UNMutableNotificationContent()
        switch sent {
        case .none:
            c.title = "Crash detected"
            c.body = "Open SpeedWatch and tap I'm OK, or your contact gets a text in \(Self.countdownSeconds) seconds."
        case .some(true):
            c.title = "SOS sent"
            c.body = "\(contactName.isEmpty ? "Your contact" : contactName) got a text with your location."
        case .some(false):
            c.title = "SOS not sent"
            c.body = "Open SpeedWatch to text \(contactName.isEmpty ? "your contact" : contactName) with one tap."
        }
        c.sound = .default
        c.interruptionLevel = .active
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "crash", content: c, trigger: nil))
    }
}

/// Full-screen alert after a detected crash.
struct CrashAlertView: View {
    @State private var crash = CrashDetector.shared
    @State private var compose: String?
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            Image(systemName: "car.side.rear.and.collision.and.car.side.front")
                .font(.system(size: 64)).foregroundStyle(.red)
            switch crash.phase {
            case .countdown(let deadline):
                Text("Crash detected").font(.largeTitle.weight(.heavy))
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let left = max(0, Int(deadline.timeIntervalSince(ctx.date).rounded(.up)))
                    Text("Texting \(crash.contactName.isEmpty ? "your contact" : crash.contactName) in \(left) s")
                        .font(.title2.monospacedDigit())
                }
                Button { crash.imOK() } label: {
                    Text("I'M OK").font(.system(size: 34, weight: .heavy)).frame(maxWidth: .infinity, minHeight: 110)
                }
                .buttonStyle(.borderedProminent).tint(.green).foregroundStyle(.black)
                .accessibilityIdentifier("crashImOK")
                Button("Send now") { Task { await crash.sendSOS() } }.font(.headline)
            case .sending:
                ProgressView("Sending SOS…")
            case .sent:
                Text("SOS sent").font(.largeTitle.weight(.heavy))
                Text("\(crash.contactName.isEmpty ? "Your contact" : crash.contactName) has your location.").multilineTextAlignment(.center)
            case .needsManualSend(let text):
                Text("Text your contact").font(.largeTitle.weight(.heavy))
                Text("Automatic texting isn't available right now. One tap sends it from Messages.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button { compose = text } label: {
                    Label("Text \(crash.contactName.isEmpty ? "contact" : crash.contactName)", systemImage: "message.fill")
                        .font(.title2.weight(.bold)).frame(maxWidth: .infinity, minHeight: 70)
                }
                .buttonStyle(.borderedProminent).tint(.red)
                .disabled(!MFMessageComposeViewController.canSendText())
            case .cancelled:
                Text("Glad you're OK").font(.largeTitle.weight(.heavy))
                Text("Nothing was sent.").foregroundStyle(.secondary)
            case .idle:
                EmptyView()
            }
            Button { openURL(URL(string: "tel:911")!) } label: {
                Label("Call 911", systemImage: "phone.fill").font(.title3.weight(.bold)).frame(maxWidth: .infinity, minHeight: 56)
            }
            .buttonStyle(.bordered).tint(.red)
            Spacer()
            if crash.phase != .sending, !(crash.phase.isCountdown) {
                Button("Close") { crash.dismiss() }.padding(.bottom)
            }
        }
        .padding(24)
        .preferredColorScheme(.dark)
        .sheet(item: Binding(get: { compose.map(ComposeText.init) }, set: { compose = $0?.body })) { c in
            MessageComposer(recipients: [crash.contactPhone], body: c.body) { compose = nil }
                .ignoresSafeArea()
        }
    }
}

private struct ComposeText: Identifiable { var body: String; var id: String { body } }

extension CrashDetector.Phase {
    var isCountdown: Bool { if case .countdown = self { true } else { false } }
}

/// Messages compose sheet.
struct MessageComposer: UIViewControllerRepresentable {
    let recipients: [String]
    let body: String
    var onDone: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let vc = MFMessageComposeViewController()
        vc.recipients = recipients
        vc.body = body
        vc.messageComposeDelegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: MFMessageComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        let onDone: () -> Void
        init(onDone: @escaping () -> Void) { self.onDone = onDone }
        func messageComposeViewController(_ c: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
            c.dismiss(animated: true); onDone()
        }
    }
}

/// You › Settings › Crash detection.
struct CrashSettingsScreen: View {
    @State private var crash = CrashDetector.shared

    var body: some View {
        Form {
            Section {
                Toggle("Crash detection", isOn: Binding(get: { crash.enabled }, set: { crash.enabled = $0 }))
                    .accessibilityIdentifier("crashToggle")
            } footer: {
                Text("While a drive is recording, a hard impact followed by a stop sounds an alarm. If you don't tap I'm OK within 30 seconds, your contact gets a text with your location.")
            }
            Section("Emergency contact") {
                TextField("Their name", text: Binding(get: { crash.contactName }, set: { crash.contactName = $0 }))
                TextField("Their mobile number", text: Binding(get: { crash.contactPhone }, set: { crash.contactPhone = $0 }))
                    .keyboardType(.phonePad).textContentType(.telephoneNumber)
                TextField("Your name (in the text)", text: Binding(get: { crash.myName }, set: { crash.myName = $0 }))
            }
            Section {
                TextField("Message", text: Binding(get: { crash.template }, set: { crash.template = $0 }), axis: .vertical)
                    .lineLimit(2...5)
                    .accessibilityIdentifier("sosTemplate")
                Text("Preview: " + CrashDetector.fill(crash.template, name: crash.myName, road: "Hicks Road", time: Date())
                     + " Location: (map link) … Sent automatically …")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Reset to the default wording") { crash.template = CrashDetector.defaultTemplate }
                    .font(.footnote)
            } header: {
                Text("What the text says")
            } footer: {
                Text("{name} becomes your name, {road} the road you're on, {time} the time. Your location link and a note that it was sent automatically are always added.")
            }
            Section {
                Toggle("Ask before every drive", isOn: Binding(get: { crash.askBeforeDrive }, set: { crash.askBeforeDrive = $0 }))
                Toggle("SOS on for drives that start by themselves", isOn: Binding(get: { crash.rememberedChoice }, set: { crash.rememberedChoice = $0 }))
            } footer: {
                Text("Drives that start on their own (auto-detected, CarPlay, convoy) use the second switch. Your last answer to the pre-drive question also sets it.")
            }
            Section("Please read") {
                Text(CrashDetector.disclaimer).font(.footnote).foregroundStyle(.secondary)
            }
            if crash.enabled && !CrashDetector.validPhone(crash.contactPhone) {
                Text("Add a mobile number to switch crash detection on.").foregroundStyle(.orange)
            }
            Section {
                Button("Test the alert (sends nothing)") { crash.trigger(test: true) }
                    .disabled(!crash.isReady)
            } footer: {
                Text("The test shows the alert screen and sounds the alarm, but never texts anyone. Real texts go out through SpeedWatch's server; with no signal you get a one-tap Messages button instead. This doesn't replace Apple's Crash Detection, which calls emergency services on iPhone 14 and later.")
            }
        }
        .navigationTitle("Crash detection")
    }
}


/// Before each drive: SOS on or off for this one, with the disclaimer and the
/// contact and message right there to check or change.
struct CrashDrivePrompt: View {
    var onChoose: (_ on: Bool, _ remember: Bool) -> Void
    @State private var crash = CrashDetector.shared
    @State private var remember = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Crash SOS for this drive?", systemImage: "car.side.rear.and.collision.and.car.side.front")
                            .font(.title3.weight(.bold))
                        Text("If a crash is detected and you don't tap I'm OK within 30 seconds, your contact gets a text with your location.")
                            .font(.subheadline)
                    }
                    .padding(.vertical, 4)
                }
                Section("Who gets the text") {
                    TextField("Their name", text: Binding(get: { crash.contactName }, set: { crash.contactName = $0 }))
                    TextField("Their mobile number", text: Binding(get: { crash.contactPhone }, set: { crash.contactPhone = $0 }))
                        .keyboardType(.phonePad).textContentType(.telephoneNumber)
                    TextField("Your name", text: Binding(get: { crash.myName }, set: { crash.myName = $0 }))
                }
                Section {
                    TextField("Message", text: Binding(get: { crash.template }, set: { crash.template = $0 }), axis: .vertical)
                        .lineLimit(2...4)
                } header: {
                    Text("What it says")
                } footer: {
                    Text("{name}, {road} and {time} are filled in. Your location link is always added.")
                }
                Section("Please read") {
                    Text(CrashDetector.disclaimer).font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Toggle("Don't ask again (change in You › Crash detection)", isOn: $remember).font(.footnote)
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    Button {
                        crash.enabled = true
                        onChoose(true, remember)
                    } label: {
                        Text("Turn on SOS for this drive").font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent).tint(.green).foregroundStyle(.black)
                    .disabled(!CrashDetector.validPhone(crash.contactPhone))
                    .accessibilityIdentifier("sosOn")
                    Button { onChoose(false, remember) } label: {
                        Text("Drive without it").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("sosOff")
                }
                .padding()
                .background(.bar)
            }
            .navigationTitle("Before you go")
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
    }
}
