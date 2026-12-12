import CoreLocation
import XCTest
@testable import SpeedWatch

final class BikeTests: XCTestCase {
    private let net = BikeNetwork.load()

    func testBundledNetworkLoads() {
        XCTAssertGreaterThan(net.trails.count, 100)
        XCTAssertEqual(Set(net.trails.map(\.id)).count, net.trails.count, "no duplicate trail ids")
        XCTAssertEqual(Set(net.trails.map(\.name)).count, net.trails.count, "no duplicate trail names")
        XCTAssertEqual(net.accessPoints.count, 5)
        XCTAssertFalse(net.unnamed.isEmpty)
        let ids = Set(net.trails.map(\.id))
        for t in net.trails {
            XCTAssertFalse(t.lines.isEmpty, t.name)
            XCTAssertTrue(t.lines.allSatisfy { $0.count >= 2 }, t.name)
            XCTAssertTrue(t.connects.allSatisfy(ids.contains), "\(t.name) connects to a missing trail")
            XCTAssertFalse(t.sources.isEmpty, t.name)
            if let tech = t.tech { XCTAssertTrue((1...5).contains(tech)) }
            if let s = t.steepness { XCTAssertTrue((1...5).contains(s)) }
        }
        for r in net.routes { XCTAssertTrue(r.trails.allSatisfy(ids.contains), r.name) }
    }

    func testAccessLabels() {
        func t(_ name: String) -> BikeTrail? { net.trails.first { $0.name == name } }
        XCTAssertEqual(t("U-Con Trail")?.access, .open)
        XCTAssertEqual(t("Emma McCrary Trail")?.access, .open)
        XCTAssertEqual(t("Chinquapin Road")?.access, .open)
        XCTAssertEqual(t("Ridge Fire Road")?.access, .open)
        XCTAssertEqual(t("Sweetness")?.access, .unsanctioned)
        XCTAssertEqual(t("Star Wars")?.access, .unsanctioned)
        XCTAssertEqual(BikeTrail.Access.unsanctioned.label, "Unsanctioned: not official, riding tolerated, rarely enforced")
        XCTAssertEqual(t("Lower Magic Carpet")?.kind, .segment)
        XCTAssertEqual(t("Rincon Connector Trail")?.kind, .connector)
        XCTAssertEqual(t("U-Con Trail")?.alt, ["University Connector"])
    }

    private func trail(_ id: String, tech: Int?, maxGrade: Double?, drop: Int?, access: BikeTrail.Access = .open, kind: BikeTrail.Kind = .trail) -> BikeTrail {
        BikeTrail(id: id, name: id, alt: [], kind: kind, parent: nil, area: "UCSC campus", access: access, accessNote: "",
                  verification: .probable, lengthMi: 0.5, tech: tech, techSource: nil, surface: nil, start: [37, -122], end: [37, -122],
                  connects: [], sources: [], lines: [[[37, -122], [37.001, -122]]], elevationFt: nil,
                  gainFt: drop, lossFt: drop.map { $0 / 2 }, avgGradePct: nil, maxGradePct: maxGrade, steepness: nil, elevationSource: nil)
    }

    func testRankings() {
        let all = [
            trail("a", tech: 1, maxGrade: 5, drop: 50),
            trail("b", tech: 4, maxGrade: 20, drop: 300, access: .unsanctioned),
            trail("c", tech: 3, maxGrade: 30, drop: 200),
            trail("d", tech: nil, maxGrade: 12, drop: 100),
            trail("x", tech: 5, maxGrade: 40, drop: 900, kind: .connector),
        ]
        XCTAssertEqual(BikeRanking.easiest.rank(all)?.map(\.id), ["a", "c", "b"])
        XCTAssertEqual(BikeRanking.technical.rank(all)?.map(\.id), ["b", "c", "a"], "connectors never rank")
        XCTAssertEqual(BikeRanking.steepest.rank(all)?.map(\.id), ["c", "b", "d", "a"])
        XCTAssertEqual(BikeRanking.descent.rank(all)?.first?.id, "b")
        XCTAssertEqual(BikeRanking.feet(in: "about a 12ft high step down"), 12)
        XCTAssertEqual(BikeRanking.feet(in: "tabletops, all 8 ft+"), 8)
        XCTAssertEqual(BikeRanking.feet(in: "a 10-foot gap"), 10)
        XCTAssertNil(BikeRanking.feet(in: "steep rooty step-down"))
        XCTAssertEqual(BikeRanking.drops.title, "Biggest drops")
        XCTAssertEqual(BikeRanking.descent.title, "Most descent")
        XCTAssertEqual(BikeRanking.enduro.rank(all)?.map(\.id), ["b", "c"])
        XCTAssertEqual(BikeRanking.technical.rank(all, legalOnly: true)?.map(\.id), ["c", "a"])
        // Flow and jumps come from rider reports only.
        let jumps = BikeRanking.jumps.rank(net.trails) ?? []
        XCTAssertEqual(jumps.first?.name, "Zzz's", "Zzz's has the most reported jump features")
        XCTAssertTrue(jumps.allSatisfy { !$0.riderReports.isEmpty })
        let flow = BikeRanking.flow.rank(net.trails) ?? []
        XCTAssertTrue(flow.contains { $0.name == "Upper Magic Carpet" })
        XCTAssertFalse(flow.contains { $0.name == "Zzz's" })
        XCTAssertEqual(BikeRanking.jumps.rank(net.trails, legalOnly: true)?.count, 0, "no reported jump trail is legal")
        let jugs = net.trails.first { $0.name == "Jugs" }
        XCTAssertEqual(jugs?.access, .unsanctioned)
        XCTAssertTrue(jugs?.reported("enduro") ?? false)
    }

    func testTapDistance() {
        let line = [[37.0, -122.0], [37.001, -122.0]]
        XCTAssertEqual(BikeGeo.distance(from: .init(latitude: 37.0005, longitude: -122.0), toLine: line), 0, accuracy: 0.5)
        let off = BikeGeo.distance(from: .init(latitude: 37.0005, longitude: -121.9995), toLine: line)
        XCTAssertEqual(off, 44.4, accuracy: 1.5)
    }

    func testRatingsText() {
        XCTAssertEqual(BikeRatings.techName(1), "Beginner")
        XCTAssertEqual(BikeRatings.steepName(5), "Extremely steep")
        let unrated = trail("u", tech: nil, maxGrade: nil, drop: nil)
        XCTAssertEqual(unrated.techText, "Not rated")
        XCTAssertEqual(unrated.techExplanation, "Not rated yet.")
    }
}
