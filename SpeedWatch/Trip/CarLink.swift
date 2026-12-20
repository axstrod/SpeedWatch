import AVFoundation
import Foundation
import Observation

/// Car Bluetooth and CarPlay pairing. Each garage car can remember its
/// stereo, so drives get assigned to the right car on their own, and
/// automatic detection can be limited to "only when my car is connected"
/// (no more trains or buses logged as drives).
@MainActor
@Observable
final class CarLink {
    static let shared = CarLink()

    struct Pairing: Codable, Equatable {
        var uid: String
        var name: String
        var vehicleID: UUID
    }

    private(set) var pairings: [Pairing]
    /// Automatic detection starts a drive only while a paired car stereo or CarPlay is connected.
    var requireCar: Bool {
        didSet { defaults.set(requireCar, forKey: Self.requireKey) }
    }
    /// Name of the car audio connected right now (nil: none).
    private(set) var connectedName: String?
    /// Called on the main actor when a car stereo or CarPlay connects.
    @ObservationIgnored var onConnect: (() -> Void)?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var observer: NSObjectProtocol?
    static let pairingsKey = "carLinkPairings"
    static let requireKey = "carLinkRequire"

    init(defaults: UserDefaults = .standard, observe: Bool = true) {
        self.defaults = defaults
        pairings = defaults.data(forKey: Self.pairingsKey)
            .flatMap { try? JSONDecoder().decode([Pairing].self, from: $0) } ?? []
        requireCar = defaults.bool(forKey: Self.requireKey)
        guard observe else { return }
        refresh()
        observer = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let was = self.connectedName
                self.refresh()
                if was == nil, self.connectedName != nil { self.onConnect?() }
            }
        }
    }

    // MARK: Current route

    struct Output: Equatable { var uid: String; var name: String; var isCarPlay: Bool }

    nonisolated private static let carPorts: Set<AVAudioSession.Port> = [.carAudio, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE]

    /// Bluetooth or CarPlay audio outputs on the current route.
    nonisolated static func currentOutputs() -> [Output] {
        AVAudioSession.sharedInstance().currentRoute.outputs
            .filter { carPorts.contains($0.portType) }
            .map { Output(uid: $0.uid, name: $0.portName, isCarPlay: $0.portType == .carAudio) }
    }

    func refresh(outputs: [Output] = CarLink.currentOutputs()) {
        connectedName = Self.match(outputs, pairings: pairings).map(\.name)
            ?? outputs.first(where: \.isCarPlay)?.name
    }

    /// The paired car whose stereo is connected, if any. CarPlay alone counts as "a car" but picks none.
    nonisolated static func match(_ outputs: [Output], pairings: [Pairing]) -> Pairing? {
        for o in outputs { if let p = pairings.first(where: { $0.uid == o.uid }) { return p } }
        return nil
    }

    /// The garage car to record against, from the stereo that's connected now.
    var connectedVehicleID: UUID? { Self.match(Self.currentOutputs(), pairings: pairings)?.vehicleID }

    /// Whether automatic detection may start a drive now.
    var allowsAutoStart: Bool {
        guard requireCar else { return true }
        return Self.allowsAutoStart(outputs: Self.currentOutputs(), pairings: pairings)
    }

    nonisolated static func allowsAutoStart(outputs: [Output], pairings: [Pairing]) -> Bool {
        outputs.contains(where: \.isCarPlay) || match(outputs, pairings: pairings) != nil
    }

    // MARK: Pairing

    func pairing(for vehicleID: UUID) -> Pairing? { pairings.first { $0.vehicleID == vehicleID } }

    /// Pairs the Bluetooth audio connected right now with a car. Returns its name, or nil if none is connected.
    @discardableResult
    func pairCurrent(with vehicleID: UUID, outputs: [Output] = CarLink.currentOutputs()) -> String? {
        guard let o = outputs.first else { return nil }
        pairings.removeAll { $0.uid == o.uid || $0.vehicleID == vehicleID }
        pairings.append(Pairing(uid: o.uid, name: o.name, vehicleID: vehicleID))
        save()
        refresh(outputs: outputs)
        return o.name
    }

    func unpair(_ vehicleID: UUID) {
        pairings.removeAll { $0.vehicleID == vehicleID }
        save()
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(pairings), forKey: Self.pairingsKey)
    }
}
