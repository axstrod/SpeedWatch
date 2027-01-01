#if DEBUG
import Foundation

/// Made-up people for screenshots and UI tests (-SWFeedDemo YES). No server.
extension PeopleStore {
    private static func ago(_ minutes: Double) -> Date { Date().addingTimeInterval(-minutes * 60) }
    static func demoID(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }

    static var demoFriends: [Person] {
        [Person(id: demoID(101), handle: "e30_andre", car: "1991 BMW 318is", avatar: "demo-e30", state: .friends),
         Person(id: demoID(103), handle: "mk4_marcus", car: "1994 Toyota Supra", avatar: "demo-supra", state: .friends),
         Person(id: demoID(105), handle: "miata_mel", car: "2002 Mazda Miata", avatar: "demo-miata", state: .askedYou)]
    }

    static var demoInbox: [InboxRow] {
        [InboxRow(id: demoID(101), handle: "e30_andre", car: "1991 BMW 318is", avatar: "demo-e30", body: "Hicks on Sunday, 7 am? Bring the wagon.",
                  mine: false, createdAt: ago(6), unread: 2, friends: true),
         InboxRow(id: demoID(103), handle: "mk4_marcus", car: "1994 Toyota Supra", avatar: "demo-supra", body: "Those wheels look great on it.",
                  mine: true, createdAt: ago(1500), unread: 0, friends: true)]
    }

    static func demoPage(_ handle: String) -> PersonPage? {
        let post = FeedStore.demo.first { $0.handle == handle }
        let f = demoFriends.first { $0.handle == handle }
        return PersonPage(id: post?.author ?? f?.id ?? demoID(900), handle: handle, car: post?.car ?? f?.car, state: f?.state ?? .none,
                          bio: handle == "e30_andre" ? "Two E30s, one that runs. South Bay, up early on Sundays." : nil,
                          avatar: post?.photoKey, requestsFrom: nil, canAsk: true, friends: 38, photos: 1,
                          roads: DriveStore.demo.filter { $0.handle == handle }.count,
                          meets: handle == "e30_andre" ? [.init(id: demoID(700), title: "Sunday E30 breakfast", place: "Los Gatos", startsAt: ago(-60 * 40))] : [])
    }

    static func demoMessages(_ chat: Chat) -> [ChatMessage] {
        func m(_ n: Int, _ h: String, _ who: Int, _ b: String, _ min: Double) -> ChatMessage {
            ChatMessage(id: demoID(500 + n), author: demoID(who), handle: h, body: b, createdAt: ago(min))
        }
        switch chat {
        case .person:
            return [m(5, "e30_andre", 101, "Join my convoy Sunday Hicks run: https://curvecrew.com/join#K7M2QXR4TB", 6),
                    m(4, "e30_andre", 101, "Hicks on Sunday, 7 am? Bring the wagon.", 7),
                    m(3, "you", 1, "Just got tires. So yes.", 40),
                    m(2, "you", 1, "Saw the new coilovers, they sit right.", 41),
                    m(1, "e30_andre", 101, "Thanks! You driving this weekend?", 43)]
        case .convoy:
            return [m(14, "k20_dan", 211, "Copy, grabbing coffee.", 2),
                    m(13, "you", 1, "Two minutes, waiting at the gate.", 3),
                    m(12, "alex", 212, "Stopping for gas on Camden", 5),
                    m(11, "maya_gr86", 213, "Everyone at the lot?", 14)]
        }
    }

    static var demoTalk: [TalkComment] {
        [("mk4_marcus", "1994 Toyota Supra", "demo-supra", "That back half is the best bit.", 80.0),
         ("miata_mel", "2002 Mazda Miata", "demo-miata", "Any gravel after the reservoir?", 52),
         ("e30_andre", "1991 BMW 318is", "demo-e30", "Clean all the way when I went.", 47)].enumerated().map { n, c in
            TalkComment(id: demoID(600 + n), author: demoID(610 + n), handle: c.0, car: c.1, avatar: c.2, body: c.3, createdAt: ago(c.4))
        }
    }
}

extension DriveStore {
    /// Real road shapes from the app's own data, with made-up drivers and
    /// speeds that slow down where the road bends.
    static var demo: [SharedDrive] {
        let store = BayAreaRoads.shared
        let picks = store.roads.filter { store.line($0).count > 60 && $0.lengthMi > 5 }.sorted { $0.twisty > $1.twisty }.prefix(3)
        let who: [(Int, String, String, String)] = [(101, "e30_andre", "1991 BMW 318is", "demo-e30"), (103, "mk4_marcus", "1994 Toyota Supra", "demo-supra"),
                                                    (102, "z06_dana", "2008 Chevrolet Corvette Z06", "demo-corvette")]
        return zip(picks, who).enumerated().map { (n, p) -> SharedDrive in
            let c = store.line(p.0).map { [$0.latitude, $0.longitude] }
            let line = DriveCut.thin(c, to: 300).map { c[$0] }
            let speeds = demoSpeeds(line)
            let top = Int(speeds.max() ?? 0) + 2, time = Int(p.0.lengthMi / 31 * 3600)
            let posted = Date().addingTimeInterval(Double(-n * 9000 - 4000))
            return SharedDrive(id: PeopleStore.demoID(800 + n), author: PeopleStore.demoID(p.1.0), handle: p.1.1, avatar: p.1.3, title: p.0.name,
                               roadID: p.0.id, kind: "car", car: p.1.2, miles: p.0.lengthMi, drivenOn: "2026-12-2\(6 - n)", line: line,
                               speeds: n == 2 ? nil : speeds, topMph: n == 2 ? nil : top, seconds: n == 2 ? nil : time,
                               smooth: 88, audience: "everyone", status: "visible", createdAt: posted,
                               likes: 41 - n * 12, liked: n == 1, comments: 3)
        }
    }

    /// A drive along a real road with made-up times, for the posting screen.
    static var demoTrip: TripRecord {
        let d = demo[0], speeds = demoSpeeds(d.line)
        var t = 0.0
        let path = d.line.indices.map { i -> [Double] in
            if i > 0 { t += TripRecorder.metres(d.line[i - 1][0], d.line[i - 1][1], d.line[i][0], d.line[i][1]) / (speeds[i] / 2.236936) }
            return [d.line[i][0], d.line[i][1], t]
        }
        let start = Date().addingTimeInterval(-86_400)
        return TripRecord(start: start, end: start.addingTimeInterval(t), miles: d.miles, startLat: path[0][0], startLng: path[0][1],
                          endLat: path.last![0], endLng: path.last![1], maxSpeedMph: 47, path: path, smooth: 88)
    }

    private static func demoSpeeds(_ l: [[Double]]) -> [Double] {
        var v = l.indices.map { i -> Double in
            guard i > 0, i < l.count - 1 else { return 22 }
            func dir(_ a: [Double], _ b: [Double]) -> Double { atan2((b[1] - a[1]) * 0.8, b[0] - a[0]) }
            var turn = abs(dir(l[i], l[i + 1]) - dir(l[i - 1], l[i]))
            if turn > .pi { turn = 2 * .pi - turn }
            return max(17, 44 - turn * 40)
        }
        for _ in 0..<3 {
            let w = v
            for i in w.indices {
                let before: Double = w[max(0, i - 1)], after: Double = w[min(w.count - 1, i + 1)]
                v[i] = (before + w[i] * 2 + after) / 4
            }
        }
        return v.map { $0.rounded() }
    }
}
#endif
