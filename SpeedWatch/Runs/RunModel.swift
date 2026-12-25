import CoreLocation
import Foundation
import MapKit
import AudioToolbox
import Observation

/// One completed run (a route or free drive), on the record seam.
struct RunRecord: SyncedRecord, Hashable {
    var id = UUID()
    var createdAt = Date()
    var updatedAt = Date()
    var syncState: SyncState = .localOnly
    var routeName: String
    var templateID: String?
    var start: Date
    var end: Date
    var miles: Double
    var maxMph: Double
    var corners: Int
    var camerasPassed: Int
    var missedTurns: Int
    var overLimitAlerts: Int
    var signalLosses: Int
    var cleanRunScore: Int
    var path: [[Double]] = []
    /// Motion-sensor smoothness (0–100) and per-corner scores; nil when the
    /// phone had no motion data (simulator) or too few corners were driven.
    var smoothness: Int? = nil
    var cornerScores: [CornerScore]? = nil
    /// Hardest deceleration (g) and count of hard stops, from GPS speed.
    var peakBrakeG: Double? = nil
    var hardBrakes: Int? = nil
    /// Cornering coach notes from the GPS speed trace.
    var coaching: [CornerCoachNote]? = nil
    /// OBD-II samples when an adapter was connected: [seconds, rpm, throttle %, boost psi].
    var obd: [[Double]]? = nil

    var duration: TimeInterval { end.timeIntervalSince(start) }
    var avgMph: Double { duration > 0 ? miles / (duration / 3600) : 0 }

    /// 100 for a clean run; missed turns, over-limit alerts and lost signal cost points.
    static func score(missedTurns: Int, overLimit: Int, signalLosses: Int) -> Int {
        max(0, 100 - missedTurns * 12 - overLimit * 15 - signalLosses * 2)
    }
}

/// Completed runs, stored on the phone.
@MainActor
@Observable
final class RunStore: RecordStore {
    static let shared = RunStore()
    private(set) var records: [RunRecord]
    @ObservationIgnored private let file: LocalRecordFile<RunRecord>

    init(filename: String? = "runs.json") {
        file = LocalRecordFile(filename: filename)
        records = file.load().sorted { $0.start > $1.start }
    }
    func upsert(_ record: RunRecord) {
        records = LocalRecordFile.upserting(record, into: records).sorted { $0.start > $1.start }
        file.save(records)
    }
    func delete(id: UUID) { records.removeAll { $0.id == id }; file.save(records) }
}

/// What the driver sees before arming a run.
struct Briefing: Equatable {
    var distanceM: Double
    var minutes: Int
    var corners: Int
    var technical: Int
    var punishment: Int
    var clearance: Level
    struct CameraLeg: Hashable { var leg: String; var cameras: [String] }
    struct BailRow: Hashable { var road: String; var bail: RoadSeed.BailOut }
    var camerasByLeg: [CameraLeg]
    var hazards: [String]
    var rallyPoints: [Waypoint]
    var bailOuts: [BailRow]
    var lastSignal: String
    var gasWithAir: String?
}

/// Run mode: plans a route through its waypoints, builds corner/junction/camera
/// cues, briefs, then guides with corner-level call-outs.
@MainActor
@Observable
final class RunModel {
    enum Phase: Equatable { case idle, planning, briefing, running, detour, finished }

    private(set) var phase: Phase = .idle
    private(set) var route: SavedRoute?
    private(set) var points: [[Double]] = []
    private(set) var cues: [RunCue] = []
    private(set) var guide: RunGuide?
    private(set) var briefing: Briefing?
    private(set) var errorText: String?
    private(set) var detour: MKRoute?
    private(set) var detourTarget: (name: String, point: [Double])?
    private(set) var lastFix: CLLocation?
    private(set) var regroupPins: [Waypoint] = []
    private(set) var finished: RunRecord?
    private(set) var signalLosses = 0
    /// The route came from the offline pack (no signal when planning).
    private(set) var usedOfflinePack = false

    @ObservationIgnored private let trip: TripSession
    @ObservationIgnored private var startedAt = Date()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var spokenOpening = false
    @ObservationIgnored private let motion = MotionRecorder()
    @ObservationIgnored private var brakes = BrakeMeter()
    @ObservationIgnored private var warnedHazards: Set<UUID> = []
    @ObservationIgnored private var speedTrace: [[Double]] = []
    /// Apex (premium coach): live combo for this run, and the result at the finish.
    private(set) var apex = ApexSession()
    private(set) var apexOutcome: ApexProfile.Outcome?
    @ObservationIgnored private var apexGraded = 0          // corner cues graded so far
    @ObservationIgnored private var apexOn = false
    @ObservationIgnored private var overLimitAtStart = 0
    @ObservationIgnored private var hairpinsClean = 0
    static let apexVoiceKey = "apexVoice"
    static var apexVoice: Bool { UserDefaults.standard.object(forKey: apexVoiceKey) as? Bool ?? true }

    init(trip: TripSession) {
        self.trip = trip
        trip.onRunFix = { [weak self] l in
            MainActor.assumeIsolated { self?.handle(l) }
        }
    }

    var isActive: Bool { phase == .running || phase == .detour }
    var speedMph: Double { max(0, (lastFix?.speed ?? 0) * 2.23694) }
    static var completedRuns: Int { UserDefaults.standard.integer(forKey: "completedRuns") }

    // MARK: Planning

    func prepare(_ r: SavedRoute, roads: RoadStore = .shared, cameras: CameraStore = .shared) async {
        guard phase != .planning else { return }
        route = r
        phase = .planning
        errorText = nil
        briefing = nil
        let wps = r.waypoints.map(\.coordinate)
        guard wps.count >= 2 else { errorText = "This route needs a start and at least one more stop."; phase = .idle; return }
        var legs: [PlannedLeg] = []
        usedOfflinePack = false
        do {
            legs = try await OfflinePackStore.route(r)
            if !legs.isEmpty { OfflinePackStore.shared.saveLegs(legs, for: r) }
        } catch {
            // No signal: use the route saved the last time it was planned.
            if let pack = OfflinePackStore.shared.pack(for: r), !pack.legs.isEmpty {
                legs = pack.legs
                usedOfflinePack = true
                print("SpeedWatch RUN OFFLINE PACK \(r.name)"); fflush(stdout)
            } else {
                errorText = "Couldn't plan the route and there's no offline copy. Check your signal and try again."
                print("SpeedWatch RUN ERROR \(error)"); fflush(stdout)
                phase = .idle
                return
            }
        }
        guard !legs.isEmpty else {
            errorText = "Apple Maps found no route between these stops."
            phase = .idle
            return
        }
        build(route: r, legs: legs, roads: roads, cameras: cameras)
        phase = .briefing
        await findGasWithAir()
    }

    private func build(route r: SavedRoute, legs: [PlannedLeg], roads: RoadStore, cameras: CameraStore) {
        var pts: [[Double]] = []
        var legStarts: [Int] = []
        for leg in legs {
            let c = leg.points
            legStarts.append(pts.count)
            pts += pts.isEmpty ? c : Array(c.dropFirst())
        }
        points = pts
        let probe = RouteProgress(points: pts, maneuvers: [])
        let coords = pts.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
        var cues: [RunCue] = []

        // Corners from the route line.
        let corners = CornerFinder.corners(in: coords)
        for c in corners {
            cues.append(RunCue(along: probe.alongRoute(of: .init(lat: c.coordinate.latitude, lng: c.coordinate.longitude)),
                               kind: .corner(direction: c.direction, grade: c.grade, tightening: c.tightening, long: c.lengthM > 120),
                               point: [c.coordinate.latitude, c.coordinate.longitude]))
        }
        // Long straights (no corner for 400 m+): passing call-out.
        let sortedCorners = cues.map(\.along).sorted()
        var prev = 0.0
        for a in sortedCorners + [probe.total] {
            if a - prev > 400 { cues.append(RunCue(along: prev + 20, kind: .straight(lengthM: a - prev), point: [])) }
            prev = a
        }
        // Junctions from each leg's steps ("stay on X" between them).
        for leg in legs {
            for step in leg.steps.dropFirst() where !step.instructions.isEmpty {
                guard step.end.count == 2 else { continue }   // maneuver is at the end
                let c = CLLocationCoordinate2D(latitude: step.end[0], longitude: step.end[1])
                let lower = step.instructions.lowercased()
                if lower.hasPrefix("arrive") || lower.contains("destination") { continue }
                cues.append(RunCue(along: probe.alongRoute(of: .init(lat: c.latitude, lng: c.longitude)),
                                   kind: .junction(instruction: step.instructions, road: RunGuide.roadName(in: step.instructions)),
                                   point: [c.latitude, c.longitude]))
            }
        }
        // Camera sites near the line.
        let sampled = LineSimplifier.sample(coords, count: max(2, min(600, Int(probe.total / 25))))
        var cameraLegs: [String: [String]] = [:]
        for cam in cameras.cameras {
            let l = CLLocation(latitude: cam.coordinate.latitude, longitude: cam.coordinate.longitude)
            guard sampled.contains(where: { CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(from: l) < 60 }) else { continue }
            let a = probe.alongRoute(of: .init(lat: cam.coordinate.latitude, lng: cam.coordinate.longitude))
            cues.append(RunCue(along: a, kind: .camera(street: cam.street, limitMph: cam.speedLimitMph),
                               point: [cam.coordinate.latitude, cam.coordinate.longitude]))
            let legIndex = legStarts.lastIndex { probe.cumulative[$0] <= a } ?? 0
            let legName = r.waypoints.indices.contains(legIndex + 1) ? "\(r.waypoints[legIndex].name) → \(r.waypoints[legIndex + 1].name)" : "Route"
            cameraLegs[legName, default: []].append(cam.street)
        }
        // Rally points (skip the start).
        for w in r.waypoints.dropFirst() where w.isRally {
            cues.append(RunCue(along: probe.alongRoute(of: .init(lat: w.lat, lng: w.lng)), kind: .rally(name: w.name), point: [w.lat, w.lng]))
        }
        cues.append(RunCue(along: probe.total, kind: .finish, point: pts.last ?? []))
        self.cues = cues.sorted { $0.along < $1.along }

        // Briefing.
        let rs = r.roadIDs.compactMap { roads.road(id: $0) }
        let noSignal = rs.filter { $0.seed.cell.lowercased().hasPrefix("none") }
        briefing = Briefing(
            distanceM: probe.total,
            minutes: Int((legs.map(\.seconds).reduce(0, +) / 60).rounded()),
            corners: corners.count,
            technical: rs.map(\.scores.technical).max() ?? 3,
            punishment: rs.map(\.scores.punishment).max() ?? 2,
            clearance: rs.map(\.scores.clearance).max() ?? .low,
            camerasByLeg: cameraLegs.sorted { $0.key < $1.key }.map { .init(leg: $0.key, cameras: $0.value) },
            hazards: Array(Set(rs.flatMap(\.seed.hazards))).sorted(),
            rallyPoints: r.waypoints.filter(\.isRally),
            bailOuts: rs.map { .init(road: $0.name, bail: $0.seed.bailOut) },
            lastSignal: noSignal.isEmpty
                ? "Patchy in places; expect gaps."
                : "Last reliable signal at \(r.start?.name ?? "the start"). No signal on \(noSignal.map(\.name).joined(separator: ", ")).",
            gasWithAir: nil)
        #if DEBUG
        let sample = LineSimplifier.sample(coords, count: max(2, Int(probe.total / 60)))
        print("SpeedWatch RUN ROUTE " + sample.map { String(format: "%.6f,%.6f", $0.latitude, $0.longitude) }.joined(separator: " "))
        for c in self.cues where c.isJunction {
            print(String(format: "SpeedWatch RUN JUNCTION %.0f m %.6f,%.6f %@", c.along, c.point[0], c.point[1], c.label))
        }
        print(String(format: "SpeedWatch RUN BRIEF %.1f mi, %d corners, %d junctions, %d cameras, %d cues",
                     probe.total / 1609.344, corners.count, self.cues.filter(\.isJunction).count,
                     cameraLegs.values.map(\.count).reduce(0, +), self.cues.count))
        fflush(stdout)
        #endif
    }

    /// Nearest gas station to the start; air isn't in map data, so it's flagged unconfirmed.
    private func findGasWithAir() async {
        guard let s = route?.start else { return }
        let req = MKLocalPointsOfInterestRequest(center: s.coordinate, radius: 15_000)
        req.pointOfInterestFilter = MKPointOfInterestFilter(including: [.gasStation])
        let items = (try? await MKLocalSearch(request: req).start().mapItems) ?? []
        let here = CLLocation(latitude: s.lat, longitude: s.lng)
        if let best = items.compactMap({ i -> (String, Double)? in
            guard let l = i.placemark.location else { return nil }
            return (i.name ?? "Gas", l.distance(from: here) / 1609.344)
        }).min(by: { $0.1 < $1.1 }) {
            briefing?.gasWithAir = String(format: "%@, %.1f mi from the start (air not confirmed)", best.0, best.1)
        }
    }

    // MARK: Running

    func start() {
        guard phase == .briefing, let route else { return }
        guide = RunGuide(points: points, cues: cues, firstRoad: route.roadIDs.first.flatMap { RoadStore.shared.road(id: $0)?.name } ?? route.name)
        startedAt = Date()
        signalLosses = 0
        regroupPins = []
        spokenOpening = false
        finished = nil
        DriveLiveActivity.shared.title = "\(route.name) run"
        DriveLiveActivity.shared.next = cues.first { $0.isCorner || $0.isJunction }?.label
        trip.runInProgress = true
        if !trip.isActive { trip.start() }
        motion.start()
        OBDLink.shared.beginRecording()
        brakes = BrakeMeter()
        warnedHazards = []
        speedTrace = []
        apex = ApexSession(); apexOutcome = nil; apexGraded = 0; hairpinsClean = 0
        apexOn = ApexStore.shared.isUnlocked
        overLimitAtStart = trip.overLimitCount
        Task { await HazardStore.shared.load() }
        phase = .running
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        let first = cues.first { $0.isCorner || $0.isJunction }
        say("Run armed. Stay on \(guide?.stayOn ?? route.name)." + (first.map { " First, \($0.label)." } ?? ""))
        WatchBridge.shared.run(started: true, name: route.name)
        print("SpeedWatch RUN START \(route.name)"); fflush(stdout)
    }

    private func handle(_ l: CLLocation) {
        lastFix = l
        switch phase {
        case .running:
            guard var g = guide else { return }
            let events = g.update(lat: l.coordinate.latitude, lng: l.coordinate.longitude,
                                  speedMps: max(0, l.speed), accuracy: l.horizontalAccuracy, now: l.timestamp)
            guide = g
            motion.mark(along: g.along)
            DriveLiveActivity.shared.next = cues.first { $0.along > g.along && ($0.isCorner || $0.isJunction) }?.label.capitalized
            brakes.add(speedMps: l.speed, at: l.timestamp, accuracy: l.horizontalAccuracy)
            if l.speed >= 0, l.horizontalAccuracy < 30, speedTrace.count < 20_000 {
                speedTrace.append([g.along, l.speed, l.timestamp.timeIntervalSinceReferenceDate])
            }
            perform(events)
            warnHazards(near: l)
            if apexOn { apexTick(along: g.along) }
        case .detour:
            guard let t = detourTarget else { return }
            if CLLocation(latitude: t.point[0], longitude: t.point[1]).distance(from: l) < 40 {
                guide?.resume(at: l.coordinate.latitude, lng: l.coordinate.longitude, now: l.timestamp)
                detour = nil; detourTarget = nil
                phase = .running
                say("Back on route. Stay on \(guide?.stayOn ?? "the route").")
            }
        default:
            break
        }
    }

    /// Grades corners 60 m after their apex; voids the run on an over-limit alert.
    private func apexTick(along: Double) {
        if trip.overLimitCount > overLimitAtStart {
            overLimitAtStart = trip.overLimitCount
            let line = apex.overLimit(resetsCombo: ApexSession.speedResetsCombo)
            if Self.apexVoice { say(line) }
        }
        let corners = cues.filter(\.isCorner)
        while apexGraded < corners.count, corners[apexGraded].along + 60 < along {
            let c = corners[apexGraded]
            apexGraded += 1
            guard let note = CornerCoach.analyze([c], trace: speedTrace).first else { continue }
            var grade = 4
            if case .corner(_, let g, _, _) = c.kind { grade = g }
            if note.verdict == .good && grade == 1 { hairpinsClean += 1 }
            if let line = apex.grade(note.verdict, grade: grade) {
                print("SpeedWatch APEX \(line)"); fflush(stdout)
                if Self.apexVoice { say(line) }
            }
        }
    }

    /// Reported hazards on this run's roads within 400 m: said once each.
    private func warnHazards(near l: CLLocation) {
        let ids = Set(route?.roadIDs ?? [])
        let live = HazardStore.shared.hazards.filter { ids.contains($0.road_id) && !warnedHazards.contains($0.id) }
        for h in HazardStore.ahead(live, near: l.coordinate, within: 400) {
            warnedHazards.insert(h.id)
            say("Heads up. \(h.type.title.replacingOccurrences(of: " / ", with: " or ")) reported ahead, \(MeetStatus.ago(h.created_at)).")
        }
    }

    private func tick() {
        guard phase == .running, var g = guide else { return }
        let events = g.tick(now: Date())
        guide = g
        perform(events)
    }

    private func perform(_ events: [RunGuide.Event]) {
        for e in events {
            switch e {
            case .speak(let text): say(text)
            case .callout(let text, let pan):
                say(text, pan: pan)
                WatchBridge.shared.cue(text, pan: pan)
            case .chime: Chime.play()
            case .missedTurn(let target, let name):
                print("SpeedWatch RUN MISSED \(name)"); fflush(stdout)
                say("Missed turn. Turn around when it's safe. Back to \(name.isEmpty ? "the turn" : name).")
                Task { await planDetour(to: target, name: name) }
            case .signalLost:
                signalLosses += 1
            case .arrived:
                finish()
            }
        }
    }

    /// Routes back to the missed junction rather than forward (junction discipline).
    private func planDetour(to target: [Double], name: String) async {
        guard let from = lastFix?.coordinate, target.count == 2 else { return }
        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: from))
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: .init(latitude: target[0], longitude: target[1])))
        req.transportType = .automobile
        detourTarget = (name, target)
        detour = try? await MKDirections(request: req).calculate().routes.first
        phase = .detour
    }

    func regroupHere() {
        guard let l = lastFix else { return }
        regroupPins.append(Waypoint(name: "Regroup \(regroupPins.count + 1)", lat: l.coordinate.latitude,
                                    lng: l.coordinate.longitude, isRally: true))
        say("Regroup point dropped.")
    }

    func finish() {
        guard isActive, let route else { return }
        timer?.invalidate(); timer = nil
        let before = trip.history.trips.first?.id
        trip.stop()
        trip.runInProgress = false
        let t = trip.history.trips.first.flatMap { $0.id != before ? $0 : nil }
        let missed = guide?.missedTurns ?? 0
        let over = t?.overLimitAlerts ?? 0
        let along = guide?.along ?? 0
        let base = RunRecord(routeName: route.name, templateID: route.templateID, start: startedAt, end: Date(),
                               miles: t?.miles ?? along / 1609.344, maxMph: t?.maxSpeedMph ?? 0,
                               corners: cues.filter { $0.isCorner && $0.along <= along + 30 }.count,
                               camerasPassed: t?.cameraPasses ?? 0, missedTurns: missed, overLimitAlerts: over,
                               signalLosses: signalLosses,
                               cleanRunScore: RunRecord.score(missedTurns: missed, overLimit: over, signalLosses: signalLosses),
                               path: t?.path ?? [])
        var scored = base
        scored.peakBrakeG = brakes.peakG
        scored.hardBrakes = brakes.hardStops
        scored.obd = OBDLink.shared.endRecording()
        motion.stop()
        let cs = SmoothnessScorer.corners(cues.filter { $0.along <= along + 30 }, samples: motion.samples())
        if cs.count >= 3 { scored.cornerScores = cs; scored.smoothness = SmoothnessScorer.overall(cs) }
        let coach = CornerCoach.analyze(cues.filter { $0.along <= along + 30 }, trace: speedTrace)
        if !coach.isEmpty { scored.coaching = coach }
        if let h = CornerCoach.headline(coach) { print("SpeedWatch RUN COACH \(coach.count) \(h)"); fflush(stdout) }
        let record = scored
        let ghost = GhostComparison.previous(for: record, in: RunStore.shared.records)
            .flatMap { GhostComparison.compare(record, with: $0) }
        RunStore.shared.upsert(record)
        Leaderboards.shared.submit(record)
        Challenges.shared.runFinished(record)
        if let ghost { say(ghost.spokenSummary) }
        if apexOn, apex.graded > 0 {
            let o = ApexStore.shared.finish(route: route.name, session: apex, hairpinsClean: hairpinsClean)
            apexOutcome = o
            print("SpeedWatch APEX FINISH clean=\(apex.cleanPercent) combo=\(apex.bestCombo) xp=\(apex.xp)"); fflush(stdout)
            if Self.apexVoice { for line in o.spoken { say(line) } }
        }
        if (guide?.arrived ?? false) || along > (guide?.total ?? 0) * 0.9 {
            UserDefaults.standard.set(Self.completedRuns + 1, forKey: "completedRuns")
        }
        WatchBridge.shared.run(started: false, name: route.name)
        finished = record
        phase = .finished
        print("SpeedWatch RUN FINISH score=\(record.cleanRunScore) corners=\(record.corners) missed=\(missed)"); fflush(stdout)
    }

    func close() {
        timer?.invalidate(); timer = nil
        motion.stop()
        if isActive { trip.stop() }
        trip.runInProgress = false
        phase = .idle
        guide = nil; detour = nil; detourTarget = nil
        finished = nil
    }

    private func say(_ text: String, pan: Double = 0) {
        print("SpeedWatch RUN SPEAK \(pan == 0 ? "" : String(format: "[pan %+.1f] ", pan))\(text)"); fflush(stdout)
        trip.speak(text, pan: pan)
    }
}

/// The missed-turn chime: distinct from speech.
enum Chime {
    static func play() {
        AudioServicesPlaySystemSound(1521)      // haptic "nope" on iPhone
        AudioServicesPlaySystemSound(1073)      // short alert tone
    }
}
