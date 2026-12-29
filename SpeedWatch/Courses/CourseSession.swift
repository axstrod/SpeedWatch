import CoreLocation
import Foundation
import Observation

/// A custom drive being driven right now: navigation goes pin to pin while
/// this follows the road and scores it.
@MainActor
@Observable
final class CourseSession {
    static let shared = CourseSession()

    enum Phase: Equatable { case heading, running, left, done(CourseRun) }

    private(set) var course: Course?
    private(set) var phase: Phase = .heading
    private(set) var fraction = 0.0
    var isOn: Bool { course != nil }

    @ObservationIgnored private var tracker: CourseTracker?
    @ObservationIgnored private var post = false
    @ObservationIgnored private var overLimitAtStart = 0
    private var trip: TripSession { AppModel.shared.trip }

    /// Starts guidance and scoring. `post`: put the score on the drive's leaderboard.
    func drive(_ c: Course, legs: [NavigationModel.CourseLeg], post: Bool) {
        let nav = AppModel.shared.nav
        nav.cancel()                         // also ends an earlier custom drive
        course = c
        phase = .heading
        fraction = 0
        tracker = CourseTracker(line: c.line)
        self.post = post && c.serverID != nil
        trip.onCourseFix = { [weak self] l in MainActor.assumeIsolated { self?.handle(l) } }
        AppRouter.shared.tab = .drive
        nav.startCourse(legs)
    }

    func stop() {
        guard course != nil else { return }
        trip.onCourseFix = nil
        tracker = nil
        course = nil
        phase = .heading
        fraction = 0
    }

    private func handle(_ l: CLLocation) {
        guard var t = tracker, let c = course else { return }
        let event = t.update(.init(lat: l.coordinate.latitude, lng: l.coordinate.longitude, mps: l.speed,
                                   course: l.course, time: l.timestamp, speedAccuracy: l.speedAccuracy))
        tracker = t
        if t.next <= 1 { overLimitAtStart = trip.overLimitCount }   // still at the start line
        let f = (t.fraction * 100).rounded() / 100                  // redraws only when it shows
        if f != fraction { fraction = f }
        switch event {
        case .started:
            phase = .running
            say("Your run starts here. Smooth beats fast.")
        case .left:
            phase = .left
            say("You left the drive, so this run won't be scored.")
        case .finished(let r):
            finish(r, c)
        case nil: break
        }
    }

    private func finish(_ r: CourseTracker.Result, _ c: Course) {
        tracker = nil
        trip.onCourseFix = nil
        let counts = CourseRun.judge(r, kind: trip.kind, overLimit: trip.overLimitCount - overLimitAtStart,
                                     expectedSeconds: c.expectedSeconds)
        let send = post && counts == .yes
        let run = CourseRun(courseID: c.id, serverID: send ? c.serverID : nil, finishedAt: Date(), smooth: r.smooth,
                            inputs: r.inputs, counts: counts, movingSeconds: r.movingSeconds, maxMph: r.maxMph,
                            syncState: send ? .pendingUpload : .localOnly)
        CourseBoards.shared.save(run)
        phase = .done(run)
        fraction = 1
        print("SpeedWatch COURSE finished smooth=\(r.smooth.map { String(format: "%.1f", $0) } ?? "-") inputs=\(r.inputs) counts=\(counts.rawValue)")
        fflush(stdout)
        if counts == .yes, let s = r.smooth { say("Drive finished. Smoothness \(Int(s.rounded())).") } else { say("Drive finished. \(counts.reason)") }
        guard send else { return }
        Task {
            await CourseBoards.shared.send()
            if CourseBoards.shared.standings[run.id]?.record == true { say("New course record. That's yours.") }
        }
    }

    private func say(_ text: String) {
        print("SpeedWatch COURSE SPEAK \(text)"); fflush(stdout)
        guard Voice.shared.mode.speaksTurns else { return }
        trip.speak(text)
    }
}
