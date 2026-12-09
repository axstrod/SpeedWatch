import SwiftUI

struct CameraDetailSheet: View {
    let camera: Camera
    @Environment(\.dismiss) private var dismiss

    /// Per-direction limits, shown only when the directions differ.
    private var directionLimits: [(name: String, limit: Int?)] {
        let rows = camera.validZones.map { (name: Self.directionName($0.heading), limit: camera.limit(in: $0)) }
        return Set(rows.map(\.limit)).count > 1 ? rows : []
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Location") {
                    Text(camera.segment)
                    LabeledContent("District", value: "\(camera.district)")
                    LabeledContent("Directions", value: camera.validZones.map { Self.directionName($0.heading) }
                        .joined(separator: ", "))
                }
                Section("Enforcement") {
                    if let limit = camera.speedLimitMph {
                        LabeledContent("Posted limit", value: "\(limit) mph")
                        ForEach(directionLimits, id: \.name) { row in
                            LabeledContent(row.name, value: row.limit.map { "\($0) mph" } ?? "unknown")
                        }
                        LabeledContent("Ticketed at", value: "\(limit + 11) mph or faster")
                        ForEach(Self.tiers, id: \.label) { tier in
                            LabeledContent(tier.label, value: "$\(tier.fine)")
                        }
                        LabeledContent("100+ mph", value: "$500")
                    } else {
                        Text("Posted limit not available for this segment.")
                            .foregroundStyle(.secondary)
                    }
                    Text("Warnings only until early 2027. No DMV points.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .appBackground()
            .navigationTitle(camera.street)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            } }
        }
        .presentationDetents([.medium, .large])
    }

    private static let tiers: [(label: String, fine: Int)] = [
        ("11–15 mph over", 50),
        ("16–25 mph over", 100),
        ("26+ mph over", 200),
    ]

    static func directionName(_ heading: Double) -> String {
        let names = ["Northbound", "Northeast", "Eastbound", "Southeast",
                     "Southbound", "Southwest", "Westbound", "Northwest"]
        let h = (heading.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        return names[Int((h + 22.5) / 45) % 8]
    }
}

#if DEBUG
#Preview("Known limit") {
    Color.clear.sheet(isPresented: .constant(true)) {
        CameraDetailSheet(camera: Camera.samples[1])
    }
}

#Preview("No limit") {
    Color.clear.sheet(isPresented: .constant(true)) {
        CameraDetailSheet(camera: Camera.samples[2])
    }
}
#endif
