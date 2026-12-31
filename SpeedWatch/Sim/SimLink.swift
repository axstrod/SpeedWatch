import Foundation
import Observation
import UIKit

/// The network half: one UDP socket on its own queue. Talks only to addresses on
/// the phone's own Wi-Fi (or one the user typed), and only the PC that answered is read.
final class SimSocket: @unchecked Sendable {
    enum Event: Sendable { case connected(host: String, SimInfo), frame(SimFrame), quiet, notFound }

    private let queue = DispatchQueue(label: "sim-link")
    private let port: UInt16
    private let emit: @Sendable (Event) -> Void
    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private var timer: DispatchSourceTimer?
    private var hosts: [in_addr] = []
    private var pc: in_addr?
    private var ticks = 0
    private var lastPacket: TimeInterval = 0
    private var lastFrame: TimeInterval = 0
    private var lastLap = -1
    private var isQuiet = false
    /// Seconds of asking before giving up.
    static let patience = 15

    init(port: UInt16 = SimProtocol.port, emit: @escaping @Sendable (Event) -> Void) {
        self.port = port
        self.emit = emit
    }

    func start(hosts names: [String]) {
        queue.async { [self] in
            hosts = names.compactMap { n in
                var a = in_addr()
                return inet_pton(AF_INET, n, &a) == 1 ? a : nil
            }
            fd = socket(AF_INET, SOCK_DGRAM, 0)
            guard fd >= 0, !hosts.isEmpty else { closeSocket(); emit(.notFound); return }
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            let handle = fd
            let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            s.setEventHandler { [weak self] in self?.read() }
            s.setCancelHandler { close(handle) }
            s.resume()
            source = s
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now(), repeating: 1)
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            timer = t
        }
    }

    func stop() {
        queue.async { [self] in
            if let pc { send(.stop, to: pc) }
            closeSocket()
        }
    }

    private func closeSocket() {
        timer?.cancel(); timer = nil
        if let source { source.cancel() } else if fd >= 0 { close(fd) }
        source = nil
        fd = -1
        pc = nil
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func tick() {
        defer { ticks += 1 }
        if let pc {
            guard now - lastPacket > 3 else { return }
            if !isQuiet { isQuiet = true; emit(.quiet) }
            if ticks % 3 == 0 { send(.hello, to: pc) }   // the game went back to its menu, or restarted
        } else if ticks >= Self.patience {
            closeSocket()
            emit(.notFound)
        } else if ticks % 3 == 0 {
            for (i, h) in hosts.enumerated() {
                send(.hello, to: h)
                if i % 16 == 15 { usleep(4000) }
            }
        }
    }

    private func send(_ op: SimProtocol.Operation, to host: in_addr) {
        guard fd >= 0 else { return }
        var a = sockaddr_in()
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        a.sin_addr = host
        let d = SimProtocol.request(op)
        _ = d.withUnsafeBytes { raw in
            withUnsafePointer(to: &a) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, raw.baseAddress, raw.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    private func read() {
        var buffer = [UInt8](repeating: 0, count: 2048)
        while fd >= 0 {
            var from = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buffer, buffer.count, 0, $0, &len) }
            }
            guard n > 0 else { return }
            handle(Data(buffer[0..<n]), from: from)
        }
    }

    private func handle(_ data: Data, from: sockaddr_in) {
        guard from.sin_port == port.bigEndian else { return }
        if let info = SimProtocol.info(data) {
            // The first PC to answer wins; after that only its own re-connects count.
            guard pc == nil ? hosts.contains(where: { $0.s_addr == from.sin_addr.s_addr })
                    : isQuiet && pc?.s_addr == from.sin_addr.s_addr else { return }
            pc = from.sin_addr
            lastPacket = now
            isQuiet = false
            send(.subscribe, to: from.sin_addr)
            var a = from.sin_addr
            var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &a, &text, socklen_t(INET_ADDRSTRLEN))
            emit(.connected(host: String(cString: text), info))
        } else if pc?.s_addr == from.sin_addr.s_addr, let f = SimProtocol.frame(data) {
            lastPacket = now
            isQuiet = false
            // The game sends hundreds a second. Ten are plenty, plus every finished lap.
            guard now - lastFrame >= 0.095 || f.lapCount != lastLap else { return }
            lastFrame = now
            lastLap = f.lapCount
            emit(.frame(f))
        }
    }

    // MARK: Finding the PC

    /// Every other address in the phone's own small network (the last number, 1 to 254).
    static func neighbors(of ip: String) -> [String] {
        let p = ip.split(separator: ".").compactMap { Int($0) }
        guard p.count == 4, p.allSatisfy({ (0...255).contains($0) }),
              p[0] == 10 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && (16...31).contains(p[1])) else { return [] }
        return (1...254).filter { $0 != p[3] }.map { "\(p[0]).\(p[1]).\(p[2]).\($0)" }
    }

    /// The phone's Wi-Fi address, or nil when it isn't on Wi-Fi.
    static func wifiAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var at = list
        while let i = at?.pointee {
            defer { at = i.ifa_next }
            guard let addr = i.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET), String(cString: i.ifa_name) == "en0" else { continue }
            var a = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &a, &text, socklen_t(INET_ADDRSTRLEN))
            return String(cString: text)
        }
        return nil
    }

    static func isAddress(_ s: String) -> Bool {
        var a = in_addr()
        return inet_pton(AF_INET, s, &a) == 1
    }
}

/// Live sim drive. Completely apart from TripSession and HistoryStore: nothing here can
/// reach real drives, stats, leaderboards or course records.
@MainActor
@Observable
final class SimLink {
    static let shared = SimLink()
    enum State: Equatable { case off, searching, live, waiting, failed(String) }

    private(set) var state: State = .off
    private(set) var info: SimInfo?
    private(set) var frame: SimFrame?
    private(set) var isDemo = false
    private(set) var sampleCount = 0
    /// The last few minutes, two points a second, for the live map.
    private(set) var trail: [SimSample] = []
    var isRunning: Bool { state == .searching || state == .live || state == .waiting }

    @ObservationIgnored private let store: SimStore
    @ObservationIgnored private var socket: SimSocket?
    @ObservationIgnored private var recorder: SimRecorder?
    @ObservationIgnored private var demoTask: Task<Void, Never>?
    static let hostKey = "simHost"

    init(store: SimStore? = nil) { self.store = store ?? .shared }

    /// `typed`: the PC's address, or empty to look for it on the Wi-Fi.
    func connect(typed: String = "", port: UInt16 = SimProtocol.port) {
        stop()
        let address = typed.trimmingCharacters(in: .whitespaces)
        var hosts: [String]
        if address.isEmpty {
            hosts = SimSocket.wifiAddress().map(SimSocket.neighbors(of:)) ?? []
            if hosts.isEmpty { state = .failed("Connect this phone to the same Wi-Fi as your PC, then try again."); return }
            if let known = UserDefaults.standard.string(forKey: Self.hostKey), let i = hosts.firstIndex(of: known) { hosts.swapAt(0, i) }
        } else if SimSocket.isAddress(address) {
            hosts = [address]
        } else {
            state = .failed("That isn't an address. It looks like 192.168.1.20."); return
        }
        state = .searching
        UIApplication.shared.isIdleTimerDisabled = true
        let token = UUID()
        current = token
        let s = SimSocket(port: port) { event in
            Task { @MainActor [weak self] in
                guard let self, self.current == token else { return }   // from a link that was stopped
                self.handle(event)
            }
        }
        socket = s
        s.start(hosts: hosts)
    }
    @ObservationIgnored private var current = UUID()

    func startDemo() {
        stop()
        isDemo = true
        begin(SimDemo.info)
        UIApplication.shared.isIdleTimerDisabled = true
        demoTask = Task { [weak self] in
            var i = 0
            while !Task.isCancelled {
                self?.take(SimDemo.frame(Double(i) / 10), at: Double(i) / 10)
                i += 1
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    /// Ends the link and saves what was driven. Returns the saved session, if there was one.
    @discardableResult
    func stop() -> SimSession? {
        current = UUID()
        socket?.stop(); socket = nil
        demoTask?.cancel(); demoTask = nil
        let saved = save()
        if isRunning { UIApplication.shared.isIdleTimerDisabled = false }
        state = .off
        info = nil; frame = nil; isDemo = false; sampleCount = 0; trail = []
        return saved
    }

    private func handle(_ e: SimSocket.Event) {
        switch e {
        case .connected(let host, let i):
            UserDefaults.standard.set(host, forKey: Self.hostKey)
            if i == info, recorder != nil { state = .live } else { save(); begin(i) }
        case .frame(let f):
            take(f, at: ProcessInfo.processInfo.systemUptime)
        case .quiet:
            state = .waiting
        case .notFound:
            stop()
            state = .failed("No answer from the game. Check the steps below, then try again.")
        }
    }

    private func begin(_ i: SimInfo) {
        info = i
        recorder = SimRecorder(info: i)
        trail = []
        state = .live
    }

    private func take(_ f: SimFrame, at t: TimeInterval) {
        guard let info else { return }
        state = .live
        frame = f
        if recorder?.add(f, at: t) == .startNew {
            save()
            recorder = SimRecorder(info: info)
            trail = []
            _ = recorder?.add(f, at: t)
        }
        sampleCount = recorder?.samples.count ?? 0
        if let s = recorder?.samples.last, s.t - (trail.last?.t ?? -1) >= 0.5 {
            trail.append(s)
            if trail.count > 500 { trail.removeFirst(100) }
        }
    }

    @discardableResult
    private func save() -> SimSession? {
        guard var r = recorder else { return nil }
        recorder = nil
        r.finish()
        return store.add(r, isDemo: isDemo)
    }
}
