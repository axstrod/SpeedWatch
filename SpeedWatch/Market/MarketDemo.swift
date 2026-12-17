import Foundation

/// Example listings for the TEST BUILD only, so the screens can be seen
/// working. Every one is marked isDemo and shows a DEMO badge; the real
/// marketplace starts empty. Routes and access labels come from SpeedWatch's
/// own UCSC trail data and legal OHV list, so the places are real and their
/// access class is the one the app already shows; the sellers, prices and
/// rides are made up and say so.
@MainActor
enum MarketDemo {
    static let sellerID = UUID(uuidString: "00000000-0000-4000-8000-00000000DE70")!

    static func seed(into state: inout MarketStore.State) {
        if !state.sellers.contains(where: { $0.id == sellerID }) {
            state.sellers.append(SellerProfile(id: sellerID, handle: "demo_seller", bio: "Example seller for the test build. Not a real person or business.",
                                               region: "Santa Cruz and South Bay", payoutsConnected: true, verified: false,
                                               agreedRulesAt: Date()))
        }
        let bike = BikeStore.shared
        func route(_ ids: [String]) -> [RoutePoint] {
            var pts: [RoutePoint] = []
            for id in ids {
                guard let t = bike.trail(id), let line = t.lines.max(by: { $0.count < $1.count }) else { continue }
                pts += line.compactMap { $0.count >= 2 ? RoutePoint(lat: $0[0], lng: $0[1]) : nil }
            }
            return pts
        }
        func stats(_ ids: [String]) -> (mi: Double, gain: Int, loss: Int) {
            var mi = 0.0, gain = 0, loss = 0
            for t in ids.compactMap({ bike.trail($0) }) {
                mi += t.lengthMi
                gain += t.gainFt ?? 0
                loss += t.lossFt ?? 0
            }
            return (mi, gain, loss)
        }
        let now = Date()
        func daysAgo(_ n: Int) -> Date { Calendar.current.date(byAdding: .day, value: -n, to: now) ?? now }
        func rounded(_ v: Double) -> Double { (v / 0.015).rounded() * 0.015 }

        var out: [Listing] = []

        let meadow = ["b-long-meadow-trail", "b-twin-oaks-trail"]
        let m = stats(meadow)
        out.append(Listing(sellerID: sellerID, sellerHandle: "demo_seller",
                           title: "UCSC open trails: Long Meadow to Twin Oaks",
                           category: .mtb, delivery: .digital,
                           summary: "A climb-then-flow guide on UCSC trails that are open to bikes. Turn-by-turn notes at each junction, where the sandy patches are after rain, and the cleanest line through the Twin Oaks roots.",
                           region: "UCSC, Santa Cruz", route: route(meadow), priceCents: 800,
                           vehicles: [.mtb], difficulty: .intermediate, terrain: "Fire road and singletrack", surface: "Dirt, some sand",
                           distanceMi: m.mi, durationMin: 50, elevGainFt: m.gain, elevLossFt: m.loss, season: "All year; muddy after rain",
                           restrictions: "Bikes on open trails only. Yield to hikers.", equipment: "Helmet, 2 L water",
                           hazards: "Hikers and runners on blind corners; poison oak at trail edges.",
                           whatYouGet: ["GPX route you can open in Drive", "Junction-by-junction notes", "Rain and sand notes"],
                           access: .publicLegal, lastVerified: daysAgo(12), status: .published, createdAt: daysAgo(14), views: 41, isDemo: true))

        let pack = ["b-engelsman-loop-trail", "b-eucalyptus-loop", "b-red-hill-road", "b-old-cabin-trail"]
        let p = stats(pack)
        out.append(Listing(sellerID: sellerID, sellerHandle: "demo_seller",
                           title: "UCSC fire-road GPX pack (4 routes)",
                           category: .digital, delivery: .digital,
                           summary: "Four short routes on UCSC roads and trails that are open to bikes, made for after-work laps. Each route is a separate GPX with distance and climbing, plus where to park and refill water.",
                           region: "UCSC, Santa Cruz", route: route(pack), priceCents: 500,
                           vehicles: [.mtb], difficulty: .easy, terrain: "Fire road", surface: "Gravel and dirt",
                           distanceMi: p.mi, durationMin: 90, elevGainFt: p.gain, elevLossFt: p.loss, season: "All year",
                           whatYouGet: ["4 GPX routes", "Parking and water stops", "Free updates when a route changes"],
                           access: .publicLegal, lastVerified: daysAgo(20), status: .published, createdAt: daysAgo(9), views: 63, isDemo: true))

        let dirt = DirtCatalog.all
        if let h = dirt.first(where: { $0.id == "hollister" }) {
            out.append(Listing(sellerID: sellerID, sellerHandle: "demo_seller",
                               title: "First dirt bike day at Hollister Hills",
                               category: .dirt, delivery: .booking,
                               summary: "A coached half day for new riders at the state vehicle recreation area: bike check, body position, braking and the beginner loops. You bring the bike and gear; park entry is paid separately at the gate.",
                               region: "Hollister", areaLat: rounded(h.lat), areaLng: rounded(h.lng), priceCents: 9500,
                               vehicles: [.dirtBike], difficulty: .easy, terrain: "Beginner loops and practice area", surface: "Loam and hardpack",
                               durationMin: 240, season: "Open most of the year; check park closures",
                               restrictions: "Green or red sticker per park rules. Under-16 riders need an adult.",
                               equipment: "DOT helmet, boots, gloves, goggles, chest protector",
                               hazards: "Dust and two-way traffic on shared loops.",
                               whatYouGet: ["4 hours with a coach", "Small group (max 4)", "Booking confirmation and meet-up pin"],
                               access: .designatedArea, lastVerified: daysAgo(5), capacity: 4, status: .published, createdAt: daysAgo(6), views: 28, isDemo: true))
            out.append(Listing(sellerID: sellerID, sellerHandle: "demo_seller",
                               title: "4x4 skills morning on the Hollister Hills course",
                               category: .offroad, delivery: .booking,
                               summary: "Tire pressure, spotting, line choice and recovery basics on the park's 4x4 obstacle course, in your own truck. Ends with an easy trail run if conditions allow.",
                               region: "Hollister", areaLat: rounded(h.lat), areaLng: rounded(h.lng), priceCents: 12000,
                               vehicles: [.fourByFour, .atv], difficulty: .intermediate, terrain: "4x4 course and trails", surface: "Clay and rock",
                               durationMin: 210, season: "Dry months best", restrictions: "Street-legal or green-sticker vehicle. Recovery points front and rear.",
                               equipment: "Tire deflator, gauge, recovery strap", hazards: "Rollover risk on off-camber obstacles.",
                               whatYouGet: ["3.5 hours of coaching", "Spotter on every obstacle", "Recovery gear demo"],
                               access: .designatedArea, lastVerified: daysAgo(8), capacity: 5, status: .published, createdAt: daysAgo(3), views: 17, isDemo: true))
        }
        out.append(Listing(sellerID: sellerID, sellerHandle: "demo_seller",
                           title: "Guided UCSC ride for new mountain bikers",
                           category: .experience, delivery: .booking,
                           summary: "Two easy hours on UCSC's open fire roads with a guide: shifting, braking on loose ground and trail manners. Loaner helmets available. Meets at the upper campus lot.",
                           region: "UCSC, Santa Cruz", areaLat: rounded(37.0005), areaLng: rounded(-122.0625), priceCents: 4500,
                           vehicles: [.mtb], difficulty: .easy, terrain: "Fire road", surface: "Gravel",
                           durationMin: 120, season: "Weekends", whatYouGet: ["2-hour guided ride", "Max 6 riders", "Route sent after the ride"],
                           access: .publicLegal, lastVerified: daysAgo(2), capacity: 6, status: .published, createdAt: daysAgo(1), views: 9, isDemo: true))
        out.append(Listing(sellerID: sellerID, sellerHandle: "demo_seller",
                           title: "Private ranch moto day near Gilroy",
                           category: .dirt, delivery: .booking,
                           summary: "Example of a private-land listing waiting for review: the seller has sent the owner's written permission, and an admin must check it before the listing goes live.",
                           region: "South County", areaLat: rounded(37.03), areaLng: rounded(-121.6), priceCents: 7500,
                           vehicles: [.dirtBike], difficulty: .intermediate, terrain: "Grass track and hills", surface: "Dirt",
                           durationMin: 300, whatYouGet: ["Day pass on the booked date", "Max 8 riders"],
                           access: .privateAuthorized, accessEvidence: "DEMO: written agreement with the landowner, dated and signed (example text only).",
                           lastVerified: daysAgo(1), capacity: 8, status: .inReview, createdAt: daysAgo(0), isDemo: true))
        state.listings.append(contentsOf: out)
    }
}
