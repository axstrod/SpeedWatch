import Foundation

/// Car and track the game reports when it answers the hello.
struct SimInfo: Equatable, Sendable {
    var car: String
    var track: String
    var layout: String

    /// The game sends folder names ("my_track_2"): make them readable.
    static func pretty(_ raw: String) -> String {
        var s = raw
        if s.lowercased().hasPrefix("ks_") { s = String(s.dropFirst(3)) }
        return s.split(whereSeparator: { $0 == "_" || $0 == "-" || $0 == " " })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
    var trackTitle: String {
        let t = Self.pretty(track), l = Self.pretty(layout)
        if t.isEmpty { return "Sim drive" }
        return l.isEmpty || l == t ? t : "\(t) (\(l))"
    }
    var carTitle: String { Self.pretty(car) }
}

/// One moment of a sim drive.
struct SimFrame: Equatable, Sendable {
    var mph = 0.0
    var rpm = 0.0
    /// 0 reverse, 1 neutral, 2 first gear (as the game counts).
    var gear = 1
    var gas = 0.0, brake = 0.0
    var lapMs = 0, lastMs = 0, bestMs = 0
    /// Laps finished so far.
    var lapCount = 0
    /// Meters in the game's own flat map: x right, z down.
    var x = 0.0, z = 0.0

    var gearLabel: String { Self.gearLabel(gear) }
    static func gearLabel(_ g: Int) -> String { g <= 0 ? "R" : g == 1 ? "N" : "\(g - 1)" }
}

/// Assetto Corsa's own remote telemetry over UDP, from the game's public
/// "Remote Telemetry" document: the phone says hello on port 9996, the PC
/// answers with the car and track, the phone subscribes, and the PC streams.
/// Written from that document. Pure, so it's unit-tested.
enum SimProtocol {
    static let port: UInt16 = 9996
    enum Operation: Int32 { case hello = 0, subscribe = 1, stop = 3 }

    /// identifier 1, version 1, operation: three little-endian Int32.
    static func request(_ op: Operation) -> Data {
        var d = Data()
        for v in [Int32(1), 1, op.rawValue] { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        return d
    }

    /// The answer: four 50-character texts with two Int32 in the middle. Characters are two
    /// bytes each on the wire (408 in all); a one-byte version (208) is read too.
    static func info(_ data: Data) -> SimInfo? {
        let b = [UInt8](data)
        let width: Int
        switch b.count { case 408: width = 2; case 208: width = 1; default: return nil }
        let text = 50 * width
        func string(_ at: Int) -> String {
            var units: [UInt16] = []
            for i in 0..<50 {
                let o = at + i * width
                let u = width == 2 ? UInt16(b[o]) | UInt16(b[o + 1]) << 8 : UInt16(b[o])
                if u == 0 || u == 37 { break }   // the game ends each text with "%"
                units.append(u)
            }
            return String(decoding: units, as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // car, driver, identifier, version, track, layout. The driver's name isn't read.
        let info = SimInfo(car: string(0), track: string(text * 2 + 8), layout: string(text * 3 + 8))
        return info.car.isEmpty && info.track.isEmpty ? nil : info
    }

    /// Bytes in one telemetry update, which the update also states itself.
    static let updateSize = 328

    static func frame(_ data: Data) -> SimFrame? {
        let b = [UInt8](data)
        guard b.count >= updateSize, b[0] == UInt8(ascii: "a") else { return nil }
        func u32(_ o: Int) -> UInt32 {
            UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24
        }
        func int(_ o: Int) -> Int { Int(Int32(bitPattern: u32(o))) }
        func num(_ o: Int) -> Double { Double(Float(bitPattern: u32(o))) }
        guard int(4) == updateSize else { return nil }
        let f = SimFrame(mph: num(12), rpm: num(68), gear: int(76), gas: num(56), brake: num(60),
                         lapMs: int(40), lastMs: int(44), bestMs: int(48), lapCount: int(52),
                         x: num(316), z: num(324))
        // Never let a damaged packet into the drawing or the file.
        guard [f.mph, f.rpm, f.gas, f.brake, f.x, f.z].allSatisfy({ $0.isFinite && abs($0) < 1_000_000 }),
              (0...20).contains(f.gear), (0...100_000).contains(f.lapCount) else { return nil }
        return f
    }
}
