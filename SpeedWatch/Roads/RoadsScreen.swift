import SwiftUI

/// [SECTION] tab: roads and runs. Phase 2 fills this with the road index
/// (split map and sortable list) and road detail.
struct RoadsScreen: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView {
                Label("Roads are next", systemImage: SectionName.icon)
            } description: {
                Text("22 roads from Nine to Highland Way, scored two ways: how technical, and how hard on the car. Each one gets corners, hazards, bail-outs and the best time to go.")
            }
            .navigationTitle(SectionName.title)
        }
    }
}
