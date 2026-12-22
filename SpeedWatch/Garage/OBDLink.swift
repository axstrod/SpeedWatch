import Charts
import CoreBluetooth
import CoreLocation
import Foundation
import Observation
import SwiftUI

/// Decodes ELM327 replies to mode-01 PIDs. Pure, so it's unit-tested.
enum OBDParser {
    enum PID: String, CaseIterable {
        case rpm = "010C", speed = "010D", throttle = "0111", manifold = "010B", baro = "0133", coolant = "0105"
    }

    /// Data bytes after the "41 XX" header, or nil (NO DATA, errors, other PIDs).
    static func bytes(_ reply: String, pid: PID) -> [Int]? {
        let mode = "41" + pid.rawValue.dropFirst(2)
        let hex = reply.uppercased()
            .replacingOccurrences(of: "SEARCHING...", with: "")
            .components(separatedBy: CharacterSet(charactersIn: "\r\n>"))
            .map { $0.replacingOccurrences(of: " ", with: "") }
            .first { $0.hasPrefix(mode) } ?? ""
        guard hex.count >= 6, hex.allSatisfy(\.isHexDigit) else { return nil }
        var out: [Int] = []
        var i = hex.index(hex.startIndex, offsetBy: 4)
        while hex.distance(from: i, to: hex.endIndex) >= 2 {
            let j = hex.index(i, offsetBy: 2)
            if let b = Int(hex[i..<j], radix: 16) { out.append(b) }
            i = j
        }
        return out.isEmpty ? nil : out
    }

    /// The value in US units: rpm, mph, %, kPa, kPa, °F.
    static func value(_ reply: String, pid: PID) -> Double? {
        guard let b = bytes(reply, pid: pid) else { return nil }
        let a = Double(b[0])
        switch pid {
        case .rpm: return b.count >= 2 ? (a * 256 + Double(b[1])) / 4 : nil
        case .speed: return a * 0.621371
        case .throttle: return a * 100 / 255
        case .manifold, .baro: return a
        case .coolant: return (a - 40) * 9 / 5 + 32
        }
    }

    /// Boost in psi from manifold and barometric pressure (kPa); negative is vacuum.
    static func boostPsi(manifold: Double, baro: Double) -> Double { (manifold - baro) * 0.145038 }
}

/// A Bluetooth LE OBD-II adapter (ELM327 type: Vgate iCar Pro BLE, OBDLink CX,
/// Veepeak BLE+, and similar). Classic-Bluetooth-only adapters can't talk to
/// an iPhone. Polls RPM, throttle and boost a few times a second and records
/// them during runs.
@MainActor
@Observable
final class OBDLink: NSObject {
    static let shared = OBDLink()

    enum State: Equatable { case off, scanning, connecting(String), ready(String), failed(String) }
    private(set) var state: State = .off
    private(set) var found: [CBPeripheral] = []
    private(set) var rpm: Double?
    private(set) var throttle: Double?
    private(set) var boostPsi: Double?
    private(set) var coolantF: Double?
    private(set) var speedMph: Double?
    private(set) var demo = false
    var isReady: Bool { if case .ready = state { true } else { false } }

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var writeChar: CBCharacteristic?
    @ObservationIgnored private var buffer = ""
    @ObservationIgnored private var waiting: CheckedContinuation<String, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var baro: Double = 101
    @ObservationIgnored private var recording: [[Double]]?
    @ObservationIgnored private var recordStart = Date()

    /// Common BLE serial services on ELM327 adapters.
    static let services = ["FFF0", "FFE0", "18F0", "E7810A71-73AE-499D-8C15-FAA9AEF0C3F2"].map { CBUUID(string: $0) }
    static let nameHints = ["OBD", "VLINK", "V-LINK", "VGATE", "ICAR", "VEEPEAK", "ELM", "KONNWEI", "CARISTA"]

    func scan() {
        found = []
        state = .scanning
        if central == nil { central = CBCentralManager(delegate: self, queue: nil) }
        else if central?.state == .poweredOn { central?.scanForPeripherals(withServices: nil) }
    }

    func connect(_ p: CBPeripheral) {
        central?.stopScan()
        peripheral = p
        p.delegate = self
        state = .connecting(p.name ?? "Adapter")
        central?.connect(p)
        UserDefaults.standard.set(p.identifier.uuidString, forKey: "obdAdapter")
    }

    func disconnect() {
        pollTask?.cancel(); pollTask = nil
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
        peripheral = nil; writeChar = nil
        demo = false
        state = .off
        rpm = nil; throttle = nil; boostPsi = nil; coolantF = nil; speedMph = nil
    }

    /// Premium lapsed or was refunded: stop reading the car.
    func premiumEnded() {
        if !Premium.isActive, state != .off { disconnect() }
    }

    /// Simulated adapter for screenshots and trying the screen without hardware.
    func startDemo() {
        disconnect()
        demo = true
        state = .ready("Demo adapter")
        pollTask = Task { [weak self] in
            var t = 0.0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                t += 0.25
                guard let self else { return }
                let thr = 50 + 45 * sin(t / 1.7)
                self.apply(rpm: 2600 + 2400 * sin(t / 1.7 + 0.3), throttle: max(0, thr),
                           boost: max(-10, 14 * sin(t / 1.7 + 0.5)), coolant: 196, speed: nil)
            }
        }
    }

    // MARK: Run recording: [seconds, rpm, throttle %, boost psi]

    func beginRecording() { recording = isReady && Premium.isActive ? [] : nil; recordStart = Date() }
    func endRecording() -> [[Double]]? {
        defer { recording = nil }
        guard let r = recording, r.count > 4 else { return nil }
        return r
    }

    private func apply(rpm: Double?, throttle: Double?, boost: Double?, coolant: Double?, speed: Double?) {
        if let rpm { self.rpm = rpm }
        if let throttle { self.throttle = throttle }
        if let boost { self.boostPsi = boost }
        if let coolant { self.coolantF = coolant }
        if let speed { self.speedMph = speed }
        if recording != nil, (recording?.count ?? 0) < 40_000 {
            recording?.append([Date().timeIntervalSince(recordStart), self.rpm ?? 0, self.throttle ?? 0, self.boostPsi ?? 0])
        }
    }

    // MARK: ELM327 conversation

    private func send(_ cmd: String, timeout: Double = 2) async -> String {
        guard let p = peripheral, let c = writeChar, let data = (cmd + "\r").data(using: .ascii) else { return "" }
        buffer = ""
        let type: CBCharacteristicWriteType = c.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        p.writeValue(data, for: c, type: type)
        let timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(timeout)) } catch { return }   // cancelled: the reply came
            self?.finishReply()
        }
        let reply = await withCheckedContinuation { cont in waiting = cont }
        timer.cancel()
        return reply
    }

    private func finishReply() {
        let r = buffer
        buffer = ""
        waiting?.resume(returning: r)
        waiting = nil
    }

    private func startSession(name: String) {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            guard let self else { return }
            for cmd in ["ATZ", "ATE0", "ATL0", "ATS0", "ATH0", "ATSP0"] { _ = await self.send(cmd, timeout: cmd == "ATZ" ? 3 : 1.5) }
            _ = await self.send("0100", timeout: 6)            // protocol search
            if let b = OBDParser.value(await self.send("0133"), pid: .baro) { self.baro = b }
            self.state = .ready(name)
            var n = 0
            while !Task.isCancelled {
                let rpm = OBDParser.value(await self.send("010C"), pid: .rpm)
                let thr = OBDParser.value(await self.send("0111"), pid: .throttle)
                let map = OBDParser.value(await self.send("010B"), pid: .manifold)
                var coolant: Double?, speed: Double?
                if n % 10 == 0 {
                    coolant = OBDParser.value(await self.send("0105"), pid: .coolant)
                    speed = OBDParser.value(await self.send("010D"), pid: .speed)
                }
                self.apply(rpm: rpm, throttle: thr, boost: map.map { OBDParser.boostPsi(manifold: $0, baro: self.baro) },
                           coolant: coolant, speed: speed)
                n += 1
            }
        }
    }
}

extension OBDLink: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ c: CBCentralManager) {
        let on = c.state == .poweredOn
        MainActor.assumeIsolated {
            if on, state == .scanning { c.scanForPeripherals(withServices: nil) }
            if !on, state == .scanning { state = .failed("Bluetooth is off or not allowed for CurveCrew.") }
        }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                                    advertisementData: [String: Any], rssi: NSNumber) {
        let name = (p.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? "").uppercased()
        let uuids = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        let looksOBD = OBDLink.nameHints.contains { name.contains($0) } || uuids.contains { OBDLink.services.contains($0) }
        guard looksOBD else { return }
        MainActor.assumeIsolated {
            if !found.contains(where: { $0.identifier == p.identifier }) { found.append(p) }
            if p.identifier.uuidString == UserDefaults.standard.string(forKey: "obdAdapter"), peripheral == nil { connect(p) }
        }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        p.discoverServices(nil)
    }

    nonisolated func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { state = .failed("Couldn't connect to \(p.name ?? "the adapter").") }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            pollTask?.cancel()
            if !demo { state = error == nil ? .off : .failed("Adapter disconnected.") }
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        for s in p.services ?? [] { p.discoverCharacteristics(nil, for: s) }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        let chars = s.characteristics ?? []
        let notify = chars.first { $0.properties.contains(.notify) || $0.properties.contains(.indicate) }
        let write = chars.first { $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse) }
        guard let notify, let write else { return }
        p.setNotifyValue(true, for: notify)
        MainActor.assumeIsolated {
            guard writeChar == nil else { return }
            writeChar = write
            startSession(name: p.name ?? "OBD-II adapter")
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard let d = c.value, let s = String(data: d, encoding: .ascii) else { return }
        MainActor.assumeIsolated {
            buffer += s
            if buffer.contains(">") { finishReply() }
        }
    }
}

/// Garage › OBD-II link: connect, live gauges.
struct OBDScreen: View {
    @State private var obd = OBDLink.shared

    var body: some View {
        List {
            Section {
                switch obd.state {
                case .off, .failed:
                    Button { obd.scan() } label: { Label("Find my adapter", systemImage: "antenna.radiowaves.left.and.right") }
                    if case .failed(let why) = obd.state { Text(why).foregroundStyle(.red) }
                case .scanning:
                    HStack { ProgressView(); Text("Looking for adapters… turn the ignition on.").foregroundStyle(.secondary) }
                    ForEach(obd.found, id: \.identifier) { p in
                        Button(p.name ?? "Adapter") { obd.connect(p) }
                    }
                case .connecting(let n):
                    HStack { ProgressView(); Text("Connecting to \(n)…") }
                case .ready(let n):
                    Label("Connected: \(n)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Button("Disconnect", role: .destructive) { obd.disconnect() }
                }
                if !obd.isReady { Button("Try the demo adapter") { obd.startDemo() } }
            } footer: {
                Text("Works with Bluetooth LE ELM327 adapters (Vgate iCar Pro BLE, OBDLink CX, Veepeak BLE+). Older Bluetooth Classic adapters can't connect to an iPhone.")
            }
            if obd.isReady {
                Section("Live") {
                    Grid(horizontalSpacing: 18, verticalSpacing: 14) {
                        GridRow {
                            gauge(obd.rpm.map { "\(Int($0))" }, "RPM")
                            gauge(obd.throttle.map { "\(Int($0))%" }, "Throttle")
                        }
                        GridRow {
                            gauge(obd.boostPsi.map { String(format: "%+.1f", $0) }, "Boost psi")
                            gauge(obd.coolantF.map { "\(Int($0))°" }, "Coolant °F")
                        }
                    }
                    .padding(.vertical, 6)
                }
                Section {
                    Text("Every run you start while connected records RPM, throttle and boost, and the summary overlays them on the run.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .appBackground()
        .navigationTitle("OBD-II link")
    }

    private func gauge(_ v: String?, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(v ?? "--").font(Theme.instrument(34, weight: .bold)).foregroundStyle(Theme.accent)
                .contentTransition(.numericText())
            DashLabel(label)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Run summary: RPM, throttle and boost over the run.
struct OBDPanel: View {
    let samples: [[Double]]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Engine", systemImage: "gauge.with.dots.needle.67percent").font(.headline)
            chart("RPM", index: 1, color: Theme.accent)
            chart("Throttle %", index: 2, color: .green)
            if samples.contains(where: { abs($0[3]) > 0.5 }) { chart("Boost psi", index: 3, color: .cyan) }
            let peakRPM = samples.map { $0[1] }.max() ?? 0
            let full = samples.filter { $0[2] > 90 }.count
            Text("Peak \(Int(peakRPM)) rpm · full throttle in \(full * 100 / max(1, samples.count))% of samples")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
    }

    private func chart(_ title: String, index: Int, color: Color) -> some View {
        let step = max(1, samples.count / 400)
        let pts = stride(from: 0, to: samples.count, by: step).map { samples[$0] }
        return VStack(alignment: .leading, spacing: 2) {
            DashLabel(title)
            Chart {
                ForEach(Array(pts.enumerated()), id: \.offset) { _, s in
                    LineMark(x: .value("Time", s[0] / 60), y: .value(title, s[index]))
                        .foregroundStyle(color)
                }
            }
            .chartXAxisLabel("minutes")
            .frame(height: 90)
        }
    }
}
