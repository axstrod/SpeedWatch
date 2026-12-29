import SwiftUI

/// Counts how often something happens (a row redrawn, a photo read), for the
/// crash report in test builds. Does nothing in normal builds.
func crashCount(_ name: String) {
    #if CRASH_REPORT
    CrashRecorder.shared.count(name)
    #endif
}

extension View {
    /// Notes that this part of a screen appeared, for the crash report in test
    /// builds. Does nothing in normal builds.
    @ViewBuilder func crashNote(_ name: String) -> some View {
        #if CRASH_REPORT
        onAppear { CrashRecorder.shared.note(name) }
        #else
        self
        #endif
    }

    /// Asks to copy the report if the last session ended by itself. Test builds only.
    @ViewBuilder func crashReportPrompt() -> some View {
        #if CRASH_REPORT
        modifier(CrashReportPrompt())
        #else
        self
        #endif
    }
}

#if CRASH_REPORT
import Darwin
import MetricKit
import os
import UIKit

// The signal handler may only touch memory that already exists, so everything
// it needs is set up in advance.
private var crashFD: Int32 = -1
private var frames = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 256)
private var signalText = UnsafeMutablePointer<CChar>.allocate(capacity: 64)

private func handleSignal(_ sig: Int32) {
    let digits = UnsafeMutablePointer<CChar>(signalText)
    digits[7] = CChar(48 + sig / 10); digits[8] = CChar(48 + sig % 10)
    write(crashFD, signalText, 10)
    backtrace_symbols_fd(frames, backtrace(frames, 256), crashFD)
    fsync(crashFD)
    signal(sig, SIG_DFL)
    raise(sig)
}

/// Finds out why the app closed by itself: crashes (signal, exception and
/// call stack), hangs, and iOS ending it for memory, which leaves no crash.
/// Only in builds made with CRASH_REPORT, never in the App Store one. The report
/// stays on the phone until the tester copies it. It has no location in it.
final class CrashRecorder: NSObject, MXMetricManagerSubscriber {
    static let shared = CrashRecorder()
    private let dir: URL
    private let queue = DispatchQueue(label: "crash-recorder")
    private var timer: DispatchSourceTimer?
    // Used on `queue` only.
    private var notes: [String] = []
    private var lastMainBeat = Date()
    private var active = false
    private var memory: [String] = []
    private var counts: [String: Int] = [:]
    /// What the memory was used for, each time it had grown a lot.
    private var kinds: [String] = []
    private var kindsAtMB = 300
    /// What the busiest threads were doing at those moments.
    private var busy: [String] = []
    /// What the last session left behind, if it ended by itself.
    private(set) var previous: String?

    private func url(_ n: String) -> URL { dir.appendingPathComponent(n) }

    private override init() {
        dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("crash-recorder", isDirectory: true)
        super.init()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    @MainActor func start() {
        // Each CI test starts clean.
        if UserDefaults.standard.string(forKey: "crashTest") != nil {
            for n in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] { try? FileManager.default.removeItem(at: url(n)) }
        }
        let read = { (n: String) in (try? String(contentsOf: self.url(n), encoding: .utf8)) ?? "" }
        let crash = read("crash.txt"), state = read("state.txt"), exception = read("exception.txt"), stderrText = read("stderr.txt")
        if !crash.isEmpty || !exception.isEmpty || state.hasPrefix("ACTIVE") {
            let kind = !crash.isEmpty || !exception.isEmpty ? "CRASH" : "ENDED WITHOUT A CRASH (memory, hang, or closed by hand)"
            let text = [kind, state, exception, crash, "stderr: " + String(stderrText.suffix(1500))].joined(separator: "\n---\n")
            try? text.write(to: url("previous.txt"), atomically: true, encoding: .utf8)
            try? FileManager.default.removeItem(at: url("metrickit.txt"))
        }
        let saved = read("previous.txt")
        previous = saved.isEmpty ? nil : saved
        for n in ["crash.txt", "state.txt", "exception.txt", "stderr.txt"] { try? FileManager.default.removeItem(at: url(n)) }

        let info = Bundle.main.infoDictionary
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let header = "build \(build) \(UIDevice.current.systemName) \(UIDevice.current.systemVersion) \(Self.machine)"

        // Swift's own "Fatal error: …" line goes to stderr.
        freopen(url("stderr.txt").path, "w", stderr)
        setvbuf(stderr, nil, _IONBF, 0)
        crashFD = open(url("crash.txt").path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        strcpy(signalText, "signal 00\n")
        _ = backtrace(frames, 256)   // loads what it needs now, not in the handler
        NSSetUncaughtExceptionHandler { e in
            let t = "\(e.name.rawValue): \(e.reason ?? "")\n" + e.callStackSymbols.joined(separator: "\n")
            try? t.write(to: CrashRecorder.shared.url("exception.txt"), atomically: false, encoding: .utf8)
        }
        // Its own stack, so running out of stack is recorded too.
        let size = 256 * 1024
        var alt = stack_t(ss_sp: UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16), ss_size: size, ss_flags: 0)
        sigaltstack(&alt, nil)
        for s in [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE, SIGSYS] {
            var a = sigaction()
            a.__sigaction_u.__sa_handler = handleSignal
            a.sa_flags = SA_ONSTACK
            sigaction(s, &a, nil)
        }

        MXMetricManager.shared.add(self)
        let c = NotificationCenter.default
        c.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [self] _ in queue.async { self.active = true; self.save(header) } }
        c.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [self] _ in queue.sync { self.active = false; self.save(header) } }
        c.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [self] _ in note("MEMORY WARNING") }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 0.5)
        t.setEventHandler { [self] in
            save(header)
            DispatchQueue.main.async { self.queue.async { self.lastMainBeat = Date() } }
        }
        t.resume()
        timer = t
    }

    func note(_ s: String) {
        let at = Date()
        queue.async {
            self.notes.append("\(Self.clock.string(from: at)) \(s)")
            self.notes = self.notes.suffix(60)
        }
    }

    func count(_ s: String) { queue.async { self.counts[s, default: 0] += 1 } }

    private func save(_ header: String) {
        let mb = Self.footprintMB
        memory.append("\(mb)/\(os_proc_available_memory() / 1_048_576)")
        if mb >= kindsAtMB {
            kindsAtMB = mb + 300
            let done = counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
            if mb >= 900 { busy = (busy + ["\(Self.clock.string(from: Date())) \(mb) MB\n\(ThreadSampler.busiest())"]).suffix(5) }
            kinds.append("\(Self.clock.string(from: Date())) \(mb) MB = \(Self.memoryByTag()) | \(done)")
        }
        memory = memory.suffix(40)
        let frozen = Date().timeIntervalSince(lastMainBeat)
        let text = """
        \(active ? "ACTIVE" : "inactive") \(header) at \(Self.clock.string(from: Date()))
        main thread last answered \(String(format: "%.1f", frozen)) s ago
        MB used/left, twice a second: \(memory.joined(separator: " "))
        seen: \(notes.joined(separator: " | "))
        counts: \(counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        memory by kind (tag:MB): \(kinds.joined(separator: "\n"))
        busiest threads: \(busy.joined(separator: "\n"))
        """
        try? text.write(to: url("state.txt"), atomically: true, encoding: .utf8)
        #if targetEnvironment(simulator)
        try? text.write(toFile: "/tmp/curvecrew-state.txt", atomically: true, encoding: .utf8)
        #endif
    }

    /// Apple's own crash details, handed over at the next launch.
    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let text = payloads.map { String(decoding: $0.jsonRepresentation(), as: UTF8.self) }.joined(separator: "\n")
        try? text.write(to: url("metrickit.txt"), atomically: true, encoding: .utf8)
    }
    func didReceive(_ payloads: [MXMetricPayload]) {}

    var report: String {
        let mx = (try? String(contentsOf: url("metrickit.txt"), encoding: .utf8)) ?? "none yet"
        return "CurveCrew test report\n\(previous ?? "")\n---\nApple: \(mx.prefix(20_000))"
    }

    func clear() {
        previous = nil
        for n in ["previous.txt", "metrickit.txt"] { try? FileManager.default.removeItem(at: url(n)) }
    }

    private static let clock: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"; return f }()

    private static var machine: String {
        var u = utsname(); uname(&u)
        return withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    private static var footprintMB: Int {
        var i = task_vm_info_data_t()
        var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let r = withUnsafeMutablePointer(to: &i) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) }
        }
        return r == KERN_SUCCESS ? Int(i.phys_footprint / 1_048_576) : -1
    }

    /// Memory in use by the kernel's own labels (mach/vm_statistics.h: 1-12 malloc,
    /// 54 CoreGraphics data, 70 ImageIO, 100 GPU...), biggest first.
    private static func memoryByTag() -> String {
        var used: [UInt32: UInt64] = [:]
        var address: vm_address_t = 0
        var size: vm_size_t = 0
        var depth: natural_t = 0
        while true {
            var info = vm_region_submap_info_data_64_t()
            var n = mach_msg_type_number_t(MemoryLayout<vm_region_submap_info_data_64_t>.size / MemoryLayout<natural_t>.size)
            let r = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: Int32.self, capacity: Int(n)) { vm_region_recurse_64(mach_task_self_, &address, &size, &depth, $0, &n) }
            }
            guard r == KERN_SUCCESS else { break }
            if info.is_submap != 0 { depth += 1; continue }
            used[info.user_tag, default: 0] += UInt64(info.pages_dirtied + info.pages_swapped_out) * UInt64(vm_kernel_page_size)
            address += size
        }
        return used.sorted { $0.value > $1.value }.prefix(8).map { "\($0.key):\($0.value / 1_048_576)" }.joined(separator: " ")
    }

    /// `-crashTest exception|trap|stack|kill`: proves in CI that each kind is recorded.
    @MainActor func crashOnPurpose() {
        guard let kind = UserDefaults.standard.string(forKey: "crashTest") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(1, UserDefaults.standard.double(forKey: "crashAfter"))) {
            switch kind {
            case "exception": NSException(name: .init("TestException"), reason: "on purpose", userInfo: nil).raise()
            case "trap": fatalError("trap on purpose")
            case "stack": print(Self.deep(1))
            case "memory":
                Thread.detachNewThread {
                    while true { Self.fill(); usleep(100_000) }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 12) { kill(getpid(), SIGKILL) }
            case "kill": kill(getpid(), SIGKILL)   // like iOS ending the app for memory
            default: break
            }
        }
    }
    /// 20 MB of written memory that is never freed, up to 1.2 GB.
    @inline(never) private static func fill() {
        guard footprintMB < 1200 else { return }
        let p = UnsafeMutableRawPointer.allocate(byteCount: 20 << 20, alignment: 16)
        for i in stride(from: 0, to: 20 << 20, by: 64) { p.storeBytes(of: UInt8(truncatingIfNeeded: i | 1), toByteOffset: i, as: UInt8.self) }
    }
    @inline(never) private static func deep(_ n: Int) -> Int { n < 0 ? 0 : 1 + deep(n &+ 1) * (n % 3 + 1) }
}

/// Call stacks of the main thread and the busiest others, as "image+offset name".
/// The offsets in SpeedWatch are read with the build's dSYM.
private enum ThreadSampler {
    private static let maxThreads = 64, maxFrames = 18
    private static let pcs = UnsafeMutablePointer<UInt>.allocate(capacity: maxThreads * maxFrames)

    static func busiest() -> String {
        var list: thread_act_array_t?
        var n: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &list, &n) == KERN_SUCCESS, let list else { return "none" }
        let me = mach_thread_self()
        let count = min(Int(n), maxThreads)
        pcs.update(repeating: 0, count: maxThreads * maxFrames)
        var cpu = [Int](repeating: -1, count: count)
        for i in 0..<count where list[i] != me {
            var info = thread_basic_info()
            var size = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
            _ = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { thread_info(list[i], thread_flavor_t(THREAD_BASIC_INFO), $0, &size) }
            }
            cpu[i] = Int(info.cpu_usage)
            // Nothing may allocate while another thread is held: it could own malloc's lock.
            guard thread_suspend(list[i]) == KERN_SUCCESS else { continue }
            walk(list[i], pcs + i * maxFrames)
            thread_resume(list[i])
        }
        var out: [String] = []
        for i in Set([0] + (0..<count).sorted { cpu[$0] > cpu[$1] }.prefix(3)).sorted(by: { cpu[$0] > cpu[$1] }) where cpu[i] >= 0 {
            let frames = (0..<maxFrames).map { pcs[i * maxFrames + $0] }.prefix { $0 != 0 }.map(name)
            out.append("thread \(i)\(i == 0 ? " (main)" : "") cpu \(cpu[i] / 10)%: " + frames.joined(separator: " < "))
        }
        for i in 0..<Int(n) { mach_port_deallocate(mach_task_self_, list[i]) }
        mach_port_deallocate(mach_task_self_, me)
        vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)), vm_size_t(Int(n) * MemoryLayout<thread_t>.stride))
        return out.joined(separator: "\n")
    }

    /// Follows the frame pointers. Reads through the kernel, so a bad pointer can't crash.
    private static func walk(_ t: thread_t, _ to: UnsafeMutablePointer<UInt>) {
        #if arch(arm64)
        var s = arm_thread_state64_t()
        var n = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        let flavor = ARM_THREAD_STATE64
        #else
        var s = x86_thread_state64_t()
        var n = mach_msg_type_number_t(MemoryLayout<x86_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        let flavor = x86_THREAD_STATE64
        #endif
        let r = withUnsafeMutablePointer(to: &s) {
            $0.withMemoryRebound(to: natural_t.self, capacity: Int(n)) { thread_get_state(t, thread_state_flavor_t(flavor), $0, &n) }
        }
        guard r == KERN_SUCCESS else { return }
        #if arch(arm64)
        var fp = UInt(s.__fp)
        to[0] = UInt(s.__pc)
        #else
        var fp = UInt(s.__rbp)
        to[0] = UInt(s.__rip)
        #endif
        for i in 1..<maxFrames {
            var pair: (UInt, UInt) = (0, 0)
            var got: vm_size_t = 0
            let ok = withUnsafeMutablePointer(to: &pair) {
                vm_read_overwrite(mach_task_self_, vm_address_t(fp), 16, vm_address_t(UInt(bitPattern: $0)), &got)
            }
            guard fp != 0, ok == KERN_SUCCESS, got == 16 else { return }
            #if arch(arm64)
            to[i] = pair.1 & 0x7F_FFFF_FFFF   // without the pointer signature
            #else
            to[i] = pair.1
            #endif
            guard pair.0 > fp else { return }
            fp = pair.0
        }
    }

    private static func name(_ pc: UInt) -> String {
        var d = Dl_info()
        guard dladdr(UnsafeRawPointer(bitPattern: pc), &d) != 0, let f = d.dli_fname, let base = d.dli_fbase else { return "?" }
        let image = (String(cString: f) as NSString).lastPathComponent
        let symbol = d.dli_sname.map { " " + String(String(cString: $0).prefix(50)) } ?? ""
        return image + "+0x" + String(pc - UInt(bitPattern: base), radix: 16) + symbol
    }
}

private struct CrashReportPrompt: ViewModifier {
    @State private var asking = false
    func body(content: Content) -> some View {
        content
            .task {
                try? await Task.sleep(for: .seconds(2.5))   // after the splash; gives Apple's details time to arrive
                asking = CrashRecorder.shared.previous != nil
            }
            .alert("CurveCrew closed by itself last time", isPresented: $asking) {
                Button("Copy report") {
                    let report = CrashRecorder.shared.report
                    UIPasteboard.general.string = report
                    #if targetEnvironment(simulator)   // tests can't read the clipboard without a prompt
                    try? report.write(toFile: "/tmp/curvecrew-report.txt", atomically: true, encoding: .utf8)
                    #endif
                    CrashRecorder.shared.clear()
                }
                Button("Not now", role: .cancel) {}
            } message: {
                Text("Copy the report, then paste it to Claude. It has no location in it. This is only in test builds.")
            }
    }
}
#endif
