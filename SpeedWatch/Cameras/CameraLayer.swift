import MapKit
import SwiftUI

/// Speed cameras as a map layer: one polyline per enforced direction plus a pin.
/// Used by the Drive map (toggle in the layer sheet) and by the Cameras screen.
struct CameraLayer: MapContent {
    let cameras: [Camera]
    /// Handles pin taps itself, for a map whose selection is used for named
    /// places instead of tags (the Drive map). Nil leaves taps to the map.
    var onTap: (@MainActor (Camera) -> Void)?

    var body: some MapContent {
        ForEach(cameras) { cam in
            ForEach(Array(cam.validZones.enumerated()), id: \.offset) { _, zone in
                MapPolyline(coordinates: zone.coordinates)
                    .stroke(cam.isActive ? Color.blue.opacity(0.75) : Color.gray.opacity(0.5),
                            style: StrokeStyle(lineWidth: 6, lineCap: .round))
            }
            Annotation(cam.street, coordinate: cam.coordinate, anchor: .center) {
                if let onTap {
                    pin(cam).onTapGesture { onTap(cam) }
                } else {
                    pin(cam)
                }
            }
            .annotationTitles(.hidden)
            .tag(cam.id)
        }
    }

    private func pin(_ cam: Camera) -> some View {
        Image(systemName: "camera.fill")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(cam.isActive ? Color.red : .gray, in: Circle())
            .overlay(Circle().stroke(.white, lineWidth: 2))
            .shadow(radius: 2)
            .accessibilityElement()
            .accessibilityLabel("Speed camera, \(cam.street)")
            .accessibilityValue(cam.speedLimitMph.map { "limit \($0) miles per hour" }
                                ?? "limit unknown")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("cameraPin")
    }

    /// Rect framing every camera's zones, with margin for the bars.
    static func frame(_ cameras: [Camera]) -> MapCameraPosition? {
        guard let first = cameras.first else { return nil }
        var rect = first.boundingRect
        for cam in cameras.dropFirst() { rect = rect.union(cam.boundingRect) }
        return .rect(rect.insetBy(dx: -rect.width * 0.15, dy: -rect.height * 0.25))
    }
}
