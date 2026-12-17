import CoreImage
import CoreImage.CIFilterBuiltins
import CoreLocation
import PhotosUI
import SwiftUI
import Vision

/// Backgrounds the studio can put a car on.
enum StudioBackdrop: String, CaseIterable, Identifiable {
    case keepScene, studioGrey, blackFloor, whiteCyc, dusk
    var id: Self { self }
    var title: String {
        switch self {
        case .keepScene: "Clean blur"
        case .studioGrey: "Studio grey"
        case .blackFloor: "Black floor"
        case .whiteCyc: "White cyc"
        case .dusk: "Dusk lot"
        }
    }
    var detail: String {
        switch self {
        case .keepScene: "Keeps your shot, blurs everything behind the car."
        case .studioGrey: "Grey wall, soft key light, floor shadow."
        case .blackFloor: "Dark showroom with a floor reflection."
        case .whiteCyc: "Seamless white, like a press photo."
        case .dusk: "Warm sky over dark asphalt."
        }
    }
}

enum StudioFrame: String, CaseIterable, Identifiable {
    case landscape, portrait, square
    var id: Self { self }
    var title: String { switch self { case .landscape: "3:2"; case .portrait: "4:5"; case .square: "1:1" } }
    var size: CGSize {
        switch self {
        case .landscape: CGSize(width: 2400, height: 1600)
        case .portrait: CGSize(width: 1600, height: 2000)
        case .square: CGSize(width: 1800, height: 1800)
        }
    }
}

enum StudioError: LocalizedError {
    case noSubject, failed
    var errorDescription: String? {
        switch self {
        case .noSubject: "Couldn't find the car in this photo. Try one where the car fills more of the frame."
        case .failed: "The phone couldn't process this photo."
        }
    }
}

/// On-device backdrop cleanup. Vision lifts the subject (the same thing as
/// touch-and-hold on a photo), then the car is put on a drawn backdrop with
/// a contact shadow. Nothing leaves the phone.
enum PhotoStudio {
    struct Lifted {
        var original: UIImage
        /// The car with a transparent background, cropped to the car.
        var cutout: UIImage
        /// Full-size mask (white = car), same size as `original`.
        var mask: CIImage
    }

    static func lift(_ image: UIImage) async throws -> Lifted {
        let original = PhotoPrep.resize(image)
        guard let cg = original.cgImage else { throw StudioError.failed }
        return try await Task.detached(priority: .userInitiated) {
            let req = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: cg)
            try handler.perform([req])
            guard let obs = req.results?.first, !obs.allInstances.isEmpty else { throw StudioError.noSubject }
            // Biggest instance only when there are several (people next to the car).
            let instances = obs.allInstances
            let maskBuffer = try obs.generateScaledMaskForImage(forInstances: instances, from: handler)
            let cutBuffer = try obs.generateMaskedImage(ofInstances: instances, from: handler, croppedToInstancesExtent: true)
            let ctx = CIContext()
            let cutCI = CIImage(cvPixelBuffer: cutBuffer)
            guard let cutCG = ctx.createCGImage(cutCI, from: cutCI.extent, format: .RGBA8,
                                                colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { throw StudioError.failed }
            return Lifted(original: original, cutout: UIImage(cgImage: cutCG), mask: CIImage(cvPixelBuffer: maskBuffer))
        }.value
    }

    /// Renders the finished photo.
    static func render(_ l: Lifted, backdrop: StudioBackdrop, frame: StudioFrame) -> UIImage? {
        if backdrop == .keepScene { return cleanBlur(l) }
        let size = frame.size
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: size, format: fmt).image { r in
            let cg = r.cgContext
            let horizon = size.height * (frame == .portrait ? 0.62 : 0.66)
            drawBackdrop(backdrop, in: cg, size: size, horizon: horizon)

            // Place the car: 82% of the width (or 70% of the height), wheels on the floor.
            let cut = l.cutout.size
            let scale = min(size.width * 0.82 / cut.width, size.height * 0.58 / cut.height)
            let w = cut.width * scale, h = cut.height * scale
            let floorY = horizon + (size.height - horizon) * 0.42
            let rect = CGRect(x: (size.width - w) / 2, y: floorY - h, width: w, height: h)

            // Floor reflection (showroom floors only), faded out.
            if backdrop == .blackFloor || backdrop == .studioGrey {
                cg.saveGState()
                cg.clip(to: CGRect(x: 0, y: rect.maxY, width: size.width, height: size.height - rect.maxY))
                cg.translateBy(x: 0, y: rect.maxY * 2)
                cg.scaleBy(x: 1, y: -1)
                l.cutout.draw(in: rect, blendMode: .normal, alpha: backdrop == .blackFloor ? 0.22 : 0.12)
                cg.restoreGState()
                let fade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: [floorColor(backdrop).withAlphaComponent(0).cgColor, floorColor(backdrop).cgColor] as CFArray,
                                      locations: [0, 1])!
                cg.drawLinearGradient(fade, start: CGPoint(x: 0, y: rect.maxY), end: CGPoint(x: 0, y: rect.maxY + h * 0.45), options: [.drawsAfterEndLocation])
            }

            // Contact shadow: a soft dark ellipse under the tires.
            cg.saveGState()
            let shadowRect = CGRect(x: rect.minX + w * 0.04, y: rect.maxY - h * 0.05, width: w * 0.92, height: h * 0.10)
            cg.setShadow(offset: .zero, blur: h * 0.08, color: UIColor.black.withAlphaComponent(backdrop == .whiteCyc ? 0.45 : 0.75).cgColor)
            cg.setFillColor(UIColor.black.withAlphaComponent(backdrop == .whiteCyc ? 0.25 : 0.55).cgColor)
            cg.fillEllipse(in: shadowRect)
            cg.restoreGState()

            l.cutout.draw(in: rect)
        }
    }

    /// Portrait-mode style: the real scene, blurred and darkened behind the car.
    static func cleanBlur(_ l: Lifted) -> UIImage? {
        guard let cg = l.original.cgImage else { return nil }
        let base = CIImage(cgImage: cg)
        let blurred = base.clampedToExtent().applyingGaussianBlur(sigma: 28).cropped(to: base.extent)
            .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.08, kCIInputSaturationKey: 0.85])
        let mask = l.mask.transformed(by: CGAffineTransform(scaleX: base.extent.width / l.mask.extent.width,
                                                            y: base.extent.height / l.mask.extent.height))
        let f = CIFilter.blendWithMask()
        f.inputImage = base
        f.backgroundImage = blurred
        f.maskImage = mask
        guard let out = f.outputImage, let res = CIContext().createCGImage(out, from: base.extent) else { return nil }
        return UIImage(cgImage: res)
    }

    private static func floorColor(_ b: StudioBackdrop) -> UIColor {
        switch b {
        case .blackFloor: UIColor(white: 0.07, alpha: 1)
        case .studioGrey: UIColor(red: 0.27, green: 0.28, blue: 0.30, alpha: 1)
        case .whiteCyc: UIColor(white: 0.86, alpha: 1)
        case .dusk: UIColor(red: 0.12, green: 0.11, blue: 0.11, alpha: 1)
        case .keepScene: .black
        }
    }

    private static func drawBackdrop(_ b: StudioBackdrop, in cg: CGContext, size: CGSize, horizon: CGFloat) {
        let space = CGColorSpaceCreateDeviceRGB()
        func grad(_ colors: [UIColor], _ locs: [CGFloat], from y0: CGFloat, to y1: CGFloat) {
            let g = CGGradient(colorsSpace: space, colors: colors.map(\.cgColor) as CFArray, locations: locs)!
            cg.saveGState()
            cg.clip(to: CGRect(x: 0, y: y0, width: size.width, height: y1 - y0))
            cg.drawLinearGradient(g, start: CGPoint(x: 0, y: y0), end: CGPoint(x: 0, y: y1), options: [])
            cg.restoreGState()
        }
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> UIColor { UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1) }
        switch b {
        case .studioGrey:
            grad([rgb(46, 48, 52), rgb(98, 101, 106)], [0, 1], from: 0, to: horizon)
            grad([rgb(84, 87, 92), floorColor(b)], [0, 1], from: horizon, to: size.height)
            // Key light: a soft bright patch on the wall behind the car.
            let glow = CGGradient(colorsSpace: space, colors: [UIColor(white: 1, alpha: 0.16).cgColor, UIColor(white: 1, alpha: 0).cgColor] as CFArray, locations: [0, 1])!
            cg.drawRadialGradient(glow, startCenter: CGPoint(x: size.width / 2, y: horizon * 0.7), startRadius: 0,
                                  endCenter: CGPoint(x: size.width / 2, y: horizon * 0.7), endRadius: size.width * 0.5, options: [])
        case .blackFloor:
            grad([rgb(10, 10, 11), rgb(30, 31, 34)], [0, 1], from: 0, to: horizon)
            grad([rgb(24, 24, 26), floorColor(b)], [0, 1], from: horizon, to: size.height)
            // Strip lights reflected at the horizon.
            cg.setFillColor(UIColor(white: 1, alpha: 0.05).cgColor)
            cg.fill(CGRect(x: 0, y: horizon - 2, width: size.width, height: 4))
        case .whiteCyc:
            // Seamless: no hard horizon, just a gentle falloff toward the floor.
            grad([rgb(246, 246, 244), rgb(236, 236, 233), rgb(214, 214, 210)], [0, 0.6, 1], from: 0, to: size.height)
        case .dusk:
            grad([rgb(38, 52, 84), rgb(122, 92, 120), rgb(232, 136, 92), rgb(246, 196, 134)], [0, 0.45, 0.82, 1], from: 0, to: horizon)
            grad([rgb(58, 52, 50), floorColor(b)], [0, 1], from: horizon, to: size.height)
        case .keepScene:
            break
        }
    }

    /// Photo advice that actually helps, keyed to the sun.
    struct Tip: Hashable { var icon: String; var text: String }
    static let tips: [Tip] = [
        Tip(icon: "steeringwheel", text: "Turn the front wheels so the face of the rim points at the camera."),
        Tip(icon: "camera.viewfinder", text: "Shoot from headlight height, not eye height. Step back and zoom in (2x or 3x) so the car doesn't look stretched."),
        Tip(icon: "sun.haze", text: "Side light shows body lines. Put the sun at 90° to the car, low in the sky."),
        Tip(icon: "circle.lefthalf.filled", text: "A polarizing filter cuts the reflections on the windshield and paint."),
        Tip(icon: "sparkles", text: "Clean the wheels and tires last. They're what people look at first."),
        Tip(icon: "exclamationmark.triangle", text: "Pull fully off the road, hazards on. No shots from the travel lane."),
    ]
}

/// Garage > Photo studio.
struct PhotoStudioScreen: View {
    var location: LocationService? = AppModel.shared.trip.location
    @State private var item: PhotosPickerItem?
    @State private var lifted: PhotoStudio.Lifted?
    @State private var result: UIImage?
    @State private var backdrop: StudioBackdrop = .studioGrey
    @State private var aspect: StudioFrame = .landscape
    @State private var blurPlates = true
    @State private var working = false
    @State private var error: String?
    @State private var saved = false
    @State private var now = Date()

    private var here: CLLocationCoordinate2D {
        location?.fix?.coordinate ?? .init(latitude: 37.3382, longitude: -121.8863)
    }

    var body: some View {
        List {
            Section {
                lightCard
                NavigationLink { GoldenHourScreen() } label: {
                    Label("Shoot spots near you", systemImage: "mappin.and.ellipse")
                }
                .accessibilityIdentifier("studioSpots")
            } header: {
                Text("Light")
            }

            Section {
                ZStack {
                    RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.06))
                    if let result {
                        Image(uiImage: result).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    } else if working {
                        ProgressView("Lifting the car…")
                    } else {
                        PhotosPicker(selection: $item, matching: .images) {
                            VStack(spacing: 8) {
                                Image(systemName: "car.side.rear.open").font(.system(size: 34))
                                Text("Pick a photo of your car").font(.headline)
                                Text("Side or three-quarter shots work best").font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 200)
                        }
                        .accessibilityIdentifier("studioPick")
                    }
                }
                .frame(minHeight: 200)
                .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
                if lifted != nil {
                    Picker("Backdrop", selection: $backdrop) {
                        ForEach(StudioBackdrop.allCases) { Text($0.title).tag($0) }
                    }
                    Text(backdrop.detail).font(.caption).foregroundStyle(.secondary)
                    if backdrop != .keepScene {
                        Picker("Frame", selection: $aspect) {
                            ForEach(StudioFrame.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    Toggle("Blur license plates", isOn: $blurPlates)
                }
            } header: {
                Text("Backdrop cleanup")
            } footer: {
                Text("Done on the phone. The photo isn't uploaded anywhere unless you share it.")
            }

            if let result {
                Section {
                    Button { save(result) } label: {
                        Label(saved ? "Saved to Photos" : "Save to Photos", systemImage: saved ? "checkmark.circle.fill" : "square.and.arrow.down")
                    }
                    .disabled(saved)
                    ShareLink(item: Image(uiImage: result), preview: SharePreview("Car photo", image: Image(uiImage: result))) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    PhotosPicker(selection: $item, matching: .images) {
                        Label("Use another photo", systemImage: "photo.on.rectangle")
                    }
                }
            }

            Section("Before you shoot") {
                ForEach(PhotoStudio.tips, id: \.self) { t in
                    Label(t.text, systemImage: t.icon).font(.subheadline)
                }
            }
        }
        .appBackground()
        .navigationTitle("Photo studio")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: item) { _, new in Task { await load(new) } }
        .onChange(of: backdrop) { _, _ in Task { await rerender() } }
        .onChange(of: aspect) { _, _ in Task { await rerender() } }
        .onChange(of: blurPlates) { _, _ in Task { await rerender() } }
    }

    @ViewBuilder private var lightCard: some View {
        let next = GoldenHour.next(after: now, lat: here.latitude, lng: here.longitude)
        VStack(alignment: .leading, spacing: 4) {
            if let w = next {
                if w.start <= now {
                    Text("Golden hour now").font(.headline).foregroundStyle(.orange)
                    Text("Good light until \(w.end.formatted(date: .omitted, time: .shortened)).").font(.subheadline)
                } else {
                    Text("Next golden hour \(w.start.formatted(.dateTime.weekday(.abbreviated).hour().minute()))")
                        .font(.headline).foregroundStyle(.orange)
                    Text("In \(GoldenHourScreen.duration(w.start.timeIntervalSince(now))), lasts until \(w.end.formatted(date: .omitted, time: .shortened)).")
                        .font(.subheadline)
                }
                let sun = SunCalc.position(at: max(w.start, now), lat: here.latitude, lng: here.longitude)
                Text("Sun from the \(GoldenHour.compass(sun.azimuth)). Park so it hits the side of the car.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("studioLight")
    }

    private func load(_ new: PhotosPickerItem?) async {
        guard let new, let data = try? await new.loadTransferable(type: Data.self), let img = UIImage(data: data) else { return }
        working = true; error = nil; result = nil; saved = false
        defer { working = false }
        do {
            lifted = try await PhotoStudio.lift(img)
            await rerender()
        } catch {
            lifted = nil
            self.error = (error as? LocalizedError)?.errorDescription ?? StudioError.failed.errorDescription
            print("SpeedWatch STUDIO lift failed \(error)"); fflush(stdout)
        }
    }

    private func rerender() async {
        guard let l = lifted else { return }
        saved = false
        guard var img = PhotoStudio.render(l, backdrop: backdrop, frame: aspect) else { error = StudioError.failed.errorDescription; return }
        if blurPlates, let b = await PhotoPrep.blurPlates(img) { img = b }
        result = img
    }

    private func save(_ img: UIImage) {
        UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
        saved = true
    }
}
