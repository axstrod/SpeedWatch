import CoreLocation
import SwiftUI
import UIKit
#if canImport(DeclaredAgeRange)
import DeclaredAgeRange
#endif

/// The four age groups in California's Digital Age Assurance Act (Civil Code
/// 1798.500). Apple uses the same ones.
enum AgeBracket: Int, Codable, CaseIterable, Comparable {
    case under13 = 0, teen13 = 13, teen16 = 16, adult = 18

    static func < (a: AgeBracket, b: AgeBracket) -> Bool { a.rawValue < b.rawValue }

    init(age: Int) {
        self = age >= 18 ? .adult : age >= 16 ? .teen16 : age >= 13 ? .teen13 : .under13
    }

    /// From the bounds Apple shares. Apple may use its own age limits, so a
    /// range that spans two groups counts as the younger one.
    init?(lower: Int?, upper: Int?) {
        if let lower { self = AgeBracket(age: lower) } else if upper != nil { self = .under13 } else { return nil }
    }

    var isMinor: Bool { self < .adult }

    var title: String {
        switch self {
        case .under13: "Under 13"
        case .teen13: "13 to 15"
        case .teen16: "16 to 17"
        case .adult: "18 and older"
        }
    }
}

/// What a server call needs to know about the user's age. One list for the whole app.
enum AgeNeed: Equatable {
    /// Always goes through: deleting, leaving, reporting, blocking, crash texts, purchases already made.
    case open
    /// Blocked under 13. Not knowing is fine, and nobody is asked (background calls, reading).
    case thirteen
    /// Blocked under 13. If the age isn't known, ask for it first.
    case thirteenKnown
    /// Blocked under 18: "started driving" alerts, posting a meet, the public convoy list. Never asks (background calls).
    case adult
    /// The same, but asks first if the age isn't known.
    case adultKnown

    /// `path` as the Supabase client sends it: "rest/v1/posts?select=…".
    static func of(_ path: String, method: String) -> AgeNeed {
        let method = method.uppercased()
        let bare = String(path.split(separator: "?", maxSplits: 1).first ?? "")
        if method == "DELETE" { return .open }
        if bare.hasPrefix("auth/v1/") {
            switch bare {
            case "auth/v1/signup": return .thirteen                               // the automatic account
            case "auth/v1/otp": return .thirteenKnown                             // adding an email address
            case "auth/v1/user": return method == "PUT" ? .thirteenKnown : .open
            default: return .open                                                 // refresh and verify: deleting needs them
            }
        }
        if bare.hasPrefix("functions/v1/") {
            // photo-check runs after a post (which had its own check) and tells John about a report.
            return ["functions/v1/sos", "functions/v1/premium", "functions/v1/photo-check"].contains(bare) ? .open : .thirteenKnown
        }
        if bare.hasPrefix("storage/v1/") {
            if bare.hasPrefix("storage/v1/object/list/") { return .open }          // finds your photos to delete them
            return method == "GET" ? .thirteen : .thirteenKnown
        }
        guard bare.hasPrefix("rest/v1/") else { return .thirteen }
        let table = String(bare.dropFirst("rest/v1/".count))
        if table.hasPrefix("rpc/") { return rpc[String(table.dropFirst(4))] ?? .thirteen }
        if method == "GET" {
            if table == "profiles" || path.contains("select=photo_key&author=eq.") { return .open }   // deleting reads these first
            return .thirteen
        }
        switch table {
        case "reports", "blocks": return .open
        case "drive_weeks": return .thirteen                                       // weekly totals, sent in the background
        case "meet_events": return .adultKnown
        default: return .thirteenKnown
        }
    }

    /// Server functions that aren't plain `.thirteen`. Add new ones that post,
    /// join or share something.
    static let rpc: [String: AgeNeed] = [
        "delete_my_account": .open, "leave_convoy": .open, "leave_driver_board": .open, "drive_ended": .open,
        "unpublish_course": .open, "remove_course_effort": .open,
        "create_club": .thirteenKnown, "join_club": .thirteenKnown, "share_build": .thirteenKnown,
        "publish_course": .thirteenKnown,
        // Convoys are open from 13 (John, 2026-12-30). You get in by code or invite.
        "start_convoy": .thirteenKnown, "join_convoy": .thirteenKnown, "update_convoy_position": .thirteen,
        "drive_started": .adult,
        // 1.3: convoy invites
        "enter_convoy": .thirteenKnown, "convoy_invite": .thirteen, "public_convoys": .adult,
        "cancel_convoy_request": .open, "pause_convoy": .open, "remove_convoy_member": .open,
        // 1.3 or later: the photo feed, and John's review list
        "feed": .thirteenKnown,
        "is_admin": .open, "review_waiting": .open, "review_queue": .open, "review_decide": .open,
        "review_reported": .open, "set_feed": .open,
        // Profiles, friends, messages and posted roads (0025). people_waiting and
        // talk_counts are plain .thirteen: they run without being asked for.
        "person_page": .thirteenKnown, "find_people": .thirteenKnown, "my_friends": .thirteenKnown, "set_person": .thirteenKnown,
        "ask_friend": .thirteenKnown, "answer_friend": .thirteenKnown, "remove_friend": .open,
        "send_message": .thirteenKnown, "read_messages": .thirteenKnown, "inbox": .thirteenKnown, "delete_message": .open,
        "share_drive": .thirteenKnown, "drives": .thirteenKnown, "delete_drive": .open,
        "talk": .thirteenKnown, "say": .thirteenKnown, "unsay": .open, "like_ref": .thirteenKnown, "likers": .thirteenKnown,
    ]

    enum Verdict: Equatable { case go, ask, refuse(AgeRefusal) }

    func verdict(_ age: AgeBracket?) -> Verdict {
        switch self {
        case .open: return .go
        case .thirteen, .thirteenKnown:
            guard let age else { return self == .thirteen ? .go : .ask }
            return age == .under13 ? .refuse(.under13) : .go
        case .adult, .adultKnown:
            guard let age else { return self == .adult ? .go : .ask }
            return age == .under13 ? .refuse(.under13) : age.isMinor ? .refuse(.under18) : .go
        }
    }
}

enum AgeRefusal: LocalizedError, Equatable {
    case under13, under18, notAnswered

    var errorDescription: String? {
        switch self {
        case .under13: "This part of CurveCrew is for people 13 and older."
        case .under18: "This part of CurveCrew is for people 18 and older."
        case .notAnswered: "CurveCrew needs your birth year before you use this part."
        }
    }
}

/// The app's one answer to "how old is this user?".
///
/// 1. Apple's age range, asked for at launch where the law calls for it
///    (California's AB 1043 from January 1, 2027, and any place Apple flags).
/// 2. If Apple has no answer, the birth year, asked once, the first time
///    someone posts or joins something.
///
/// Both stay on this phone. Neither is ever sent to a server.
@MainActor
@Observable
final class AgeCheck {
    static let shared = AgeCheck()

    /// Apple's answer. `bracket` is nil when the person declined to share.
    struct Signal: Codable, Equatable {
        var bracket: AgeBracket?
        var at: Date
    }

    private(set) var signal: Signal?
    private(set) var birthYear: Int?
    @ObservationIgnored private let store: UserDefaults
    @ObservationIgnored private var requesting = false
    @ObservationIgnored private var question: Task<AgeBracket?, Never>?
    private static let signalKey = "ageSignal", yearKey = "ageBirthYear"

    init(store: UserDefaults = .standard) {
        self.store = store
        signal = store.data(forKey: Self.signalKey).flatMap { try? JSONDecoder().decode(Signal.self, from: $0) }
        birthYear = store.object(forKey: Self.yearKey) as? Int
    }

    var bracket: AgeBracket? {
        #if DEBUG
        // CI and screenshots: -SWAge 9 | 14 | 17 | 30
        if store.object(forKey: "SWAge") != nil { return AgeBracket(age: store.integer(forKey: "SWAge")) }
        #endif
        return Self.combine(signal: signal?.bracket, birthYear: birthYear, now: Date())
    }

    var isUnder13: Bool { bracket == .under13 }
    /// Known to be under 18. Not knowing isn't enough.
    var isMinor: Bool { bracket?.isMinor ?? false }

    /// Apple's answer leads. A birth year that says younger wins over it.
    nonisolated static func combine(signal: AgeBracket?, birthYear: Int?, now: Date) -> AgeBracket? {
        let own = birthYear.map { AgeBracket(age: surelyAge(birthYear: $0, now: now)) }
        guard let signal else { return own }
        return min(signal, own ?? signal)
    }

    /// Only the year is known, so this is the age someone has surely reached.
    nonisolated static func surelyAge(birthYear: Int, now: Date) -> Int {
        Calendar(identifier: .gregorian).component(.year, from: now) - birthYear - 1
    }

    func save(signal s: Signal) {
        signal = s
        if let d = try? JSONEncoder().encode(s) { store.set(d, forKey: Self.signalKey) }
        changed()
    }

    func save(birthYear y: Int) {
        birthYear = y
        store.set(y, forKey: Self.yearKey)
        changed()
    }

    /// Someone found to be under 18 stops telling clubs when they drive; under 13 also leaves a convoy.
    private func changed() {
        guard self === Self.shared, isMinor else { return }
        CrewDrives.shared.announceStarts = false
        Task { await PeopleStore.shared.protectMinor() }
        if isUnder13, ConvoySession.shared.convoy != nil { Task { await ConvoySession.shared.leave() } }
    }

    // MARK: Before a server call

    /// Throws `AgeRefusal` if this call isn't for someone this age. Asks for
    /// the birth year first when the call needs an age and there isn't one.
    func check(_ path: String, method: String) async throws {
        let need = AgeNeed.of(path, method: method)
        var v = need.verdict(bracket)
        if v == .ask {
            if Self.isAutomated { return }
            guard await ask() != nil else { throw AgeRefusal.notAnswered }
            v = need.verdict(bracket)
        }
        if case .refuse(let why) = v { throw why }
    }

    /// CI drives the app with launch arguments, and unit tests have no screen to ask on.
    nonisolated static var isAutomated: Bool {
        #if DEBUG
        let p = ProcessInfo.processInfo
        return p.environment["XCTestConfigurationFilePath"] != nil
            || p.arguments.contains { $0.hasPrefix("-SW") || $0 == "-UITest" }
        #else
        return false
        #endif
    }

    /// Shows the birth year question over whatever is on screen. nil if it was
    /// closed without an answer, or the app isn't on screen.
    func ask() async -> AgeBracket? {
        if let bracket { return bracket }
        if let question { return await question.value }
        let t = Task { @MainActor () -> AgeBracket? in
            guard UIApplication.shared.applicationState == .active, let top = Self.topViewController() else { return nil }
            let year: Int? = await withCheckedContinuation { cont in
                let host = AgeQuestionHost { cont.resume(returning: $0) }
                host.isModalInPresentation = true
                host.sheetPresentationController?.detents = [.medium(), .large()]
                top.present(host, animated: true)
            }
            if let year { save(birthYear: year) }
            return bracket
        }
        question = t
        let answer = await t.value
        question = nil
        return answer
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.session.role == .windowApplication }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    // MARK: Apple's age range

    /// Asks Apple again after a month where sharing is automatic, and after
    /// half a year if the person said no (Apple shows its own question there).
    nonisolated static func isDue(_ s: Signal?, now: Date) -> Bool {
        guard let s else { return true }
        return now.timeIntervalSince(s.at) > (s.bracket == nil ? 180 : 30) * 86_400
    }

    /// Asks Apple for the age range if the law calls for it here. The law lets
    /// nobody ask without a reason, so elsewhere this does nothing.
    func requestFromApple() async {
        guard !Self.isAutomated, !requesting, Self.isDue(signal, now: Date()) else { return }
        requesting = true
        defer { requesting = false }
        #if canImport(DeclaredAgeRange)
        guard #available(iOS 26.0, *) else { return }   // older iPhones have no age range to give
        var required = false
        if #available(iOS 26.2, *) { required = (try? await AgeRangeService.shared.isEligibleForAgeFeatures) ?? false }
        // Apple's flag can lag for accounts made before 2027, but California's
        // law covers every new download.
        guard required || Self.inCalifornia(CLLocationManager().location?.coordinate, timeZone: .current),
              UIApplication.shared.applicationState == .active, let top = Self.topViewController() else { return }
        do {
            switch try await AgeRangeService.shared.requestAgeRange(ageGates: 13, 16, 18, in: top) {
            case .sharing(let range):
                save(signal: Signal(bracket: AgeBracket(lower: range.lowerBound, upper: range.upperBound), at: Date()))
            case .declinedSharing:
                save(signal: Signal(bracket: signal?.bracket, at: Date()))   // keeps an earlier answer
            @unknown default:
                break
            }
        } catch {
            // No Apple Account, or the service is down: try again next launch.
            print("SpeedWatch AGE unavailable \(error)"); fflush(stdout)
        }
        #endif
    }

    /// The phone's last known place if the app may use it, otherwise its time zone.
    nonisolated static func inCalifornia(_ c: CLLocationCoordinate2D?, timeZone: TimeZone) -> Bool {
        guard let c else { return timeZone.identifier == "America/Los_Angeles" }
        var inside = false
        var j = california.count - 1
        for i in california.indices {
            let (a, b) = (california[i], california[j])
            if (a.lat > c.latitude) != (b.lat > c.latitude),
               c.longitude < (b.lng - a.lng) * (c.latitude - a.lat) / (b.lat - a.lat) + a.lng { inside.toggle() }
            j = i
        }
        return inside
    }

    /// California's outline, roughly, a little wide at sea and along the Colorado River.
    private nonisolated static let california: [(lat: Double, lng: Double)] = [
        (42.0, -124.6), (42.0, -120.0), (39.0, -120.0), (35.0, -114.62), (34.72, -114.45), (34.3, -114.12), (34.0, -114.4),
        (33.4, -114.65), (32.73, -114.52), (32.71, -114.72), (32.53, -117.2), (32.4, -119.0), (33.2, -120.0),
        (34.0, -121.0), (36.0, -122.4), (38.0, -123.6), (40.4, -124.7),
    ]
}

/// Holds the question and answers exactly once, however it leaves the screen.
private final class AgeQuestionHost: UIHostingController<AnyView> {
    private var finish: ((Int?) -> Void)?
    private var year: Int?

    init(finish: @escaping (Int?) -> Void) {
        self.finish = finish
        super.init(rootView: AnyView(EmptyView()))
        rootView = AnyView(AgeQuestion { [weak self] y in
            self?.year = y
            self?.dismiss(animated: true)
        })
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        finish?(year)
        finish = nil
    }
}

/// The birth year question, for when Apple has no answer.
struct AgeQuestion: View {
    /// The chosen year, or nil for "Not now".
    var done: (Int?) -> Void
    @State private var year = 0
    @State private var confirming = false
    private let thisYear = Calendar(identifier: .gregorian).component(.year, from: Date())

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Birth year", selection: $year) {
                        Text("Choose").tag(0)
                        ForEach((thisYear - 110...thisYear).reversed(), id: \.self) { Text(String($0)).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                    .accessibilityIdentifier("birthYear")
                } header: {
                    Text("What year were you born?").textCase(nil).font(.title3.bold()).foregroundStyle(.primary)
                } footer: {
                    Text("Some parts of CurveCrew depend on your age. Your answer stays on this phone and is never sent to us. You're only asked once.")
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button { confirming = true } label: { Text("Continue").font(.headline).frame(maxWidth: .infinity, minHeight: 34) }
                    .buttonStyle(.borderedProminent)
                    .disabled(year == 0)
                    .padding()
                    .accessibilityIdentifier("birthYearContinue")
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Not now") { done(nil) } } }
            .navigationBarTitleDisplayMode(.inline)
            .alert("Born in \(String(year))?", isPresented: $confirming) {
                Button("Yes") { done(year) }
                Button("Go back", role: .cancel) {}
            } message: {
                Text("You can't change this later.")
            }
        }
        .tint(Theme.accent)
    }
}

/// Shown instead of a community screen to someone under 13.
struct UnderThirteenNotice: View {
    var body: some View {
        ContentUnavailableView {
            Label("For people 13 and older", systemImage: "person.2.slash")
        } description: {
            Text("Meets, clubs, photos and other community features aren't available. Driving, navigation, camera alerts and your garage still work, and stay on this phone.")
        } actions: {
            if Supabase.shared.isSignedIn {
                NavigationLink("Delete my account and posts") { AccountView() }
            }
        }
        .accessibilityIdentifier("under13")
    }
}
