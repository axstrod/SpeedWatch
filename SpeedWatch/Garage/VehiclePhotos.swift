import ImageIO
import PhotosUI
import SwiftUI
import UIKit

/// Your own photo of each garage car, kept on the phone (never uploaded).
enum VehiclePhotos {
    static var folder: URL? {
        guard let base = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                      appropriateFor: nil, create: true) else { return nil }
        let dir = base.appendingPathComponent("vehicle-photos", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func url(_ id: UUID) -> URL? { folder?.appendingPathComponent("\(id.uuidString).jpg") }

    static func image(_ id: UUID) -> UIImage? {
        guard let u = url(id), let data = try? Data(contentsOf: u) else { return nil }
        return UIImage(data: data)
    }

    /// A small copy for lists, read once. Rows redraw often, and a full-size
    /// photo unpacks to about 8 MB each time.
    @MainActor static func thumbnail(_ id: UUID) -> UIImage? {
        #if CRASH_REPORT
        if UserDefaults.standard.bool(forKey: "fullSizeThumbs") { crashCount("photo read"); return image(id) }   // to compare in CI
        #endif
        if let known = thumbnails[id] { return known }
        crashCount("photo read")
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 160]
        let small = url(id)
            .flatMap { CGImageSourceCreateWithURL($0 as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) }
            .flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }
            .map { UIImage(cgImage: $0) }
        thumbnails[id] = .some(small)
        return small
    }
    /// nil inside: looked, and that car has no photo.
    @MainActor private static var thumbnails: [UUID: UIImage?] = [:]

    /// Scales to at most 1600 px on the long side and saves as JPEG.
    @MainActor @discardableResult
    static func save(_ image: UIImage, for id: UUID) -> Bool {
        guard let u = url(id) else { return false }
        thumbnails[id] = nil
        let longSide = max(image.size.width, image.size.height)
        let scale = min(1, 1600 / max(longSide, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let fmt = UIGraphicsImageRendererFormat.default(); fmt.scale = 1
        let scaled = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let data = scaled.jpegData(compressionQuality: 0.85) else { return false }
        do { try data.write(to: u, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]); return true }
        catch { return false }
    }

    @MainActor static func delete(_ id: UUID) {
        thumbnails[id] = nil
        if let u = url(id) { try? FileManager.default.removeItem(at: u) }
    }
}

/// Small round thumbnail for garage rows: the car's photo, or its type icon.
struct VehicleThumb: View {
    let vehicle: Vehicle
    var size: CGFloat = 28
    var version = 0

    var body: some View {
        let _ = crashCount("car photo row")
        if let img = VehiclePhotos.thumbnail(vehicle.id) {
            Image(uiImage: img).resizable().scaledToFill()
                .frame(width: size, height: size).clipShape(Circle())
                .id(version)
                .accessibilityHidden(true)
        } else {
            Image(systemName: vehicle.kind.icon).foregroundStyle(VehicleColor.color(vehicle.colorName))
                .frame(width: size)
        }
    }
}

/// Vehicle editor section: pick, replace or remove your own photo, and pair the car's Bluetooth.
struct VehiclePhotoAndLinkSection: View {
    let vehicleID: UUID
    @State private var item: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var carLink = CarLink.shared
    @State private var pairNote: String?

    var body: some View {
        Section {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(maxWidth: .infinity).frame(height: 180).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    .accessibilityLabel("Your car photo")
            }
            PhotosPicker(selection: $item, matching: .images) {
                Label(image == nil ? "Add your own photo" : "Change photo", systemImage: "photo.on.rectangle")
            }
            .accessibilityIdentifier("vehiclePhotoPicker")
            if image != nil {
                Button("Remove photo", role: .destructive) { VehiclePhotos.delete(vehicleID); image = nil }
            }
        } header: {
            Text("Photo")
        } footer: {
            Text("Use any photo of your car. It stays on this phone.")
        }
        .onAppear { image = VehiclePhotos.image(vehicleID) }
        .onChange(of: item) { _, new in
            guard let new else { return }
            Task {
                if let data = try? await new.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                    VehiclePhotos.save(img, for: vehicleID)
                    image = VehiclePhotos.image(vehicleID)
                }
                item = nil
            }
        }

        Section {
            if let p = carLink.pairing(for: vehicleID) {
                LabeledContent("Paired with", value: p.name)
                Button("Unpair", role: .destructive) { carLink.unpair(vehicleID); pairNote = nil }
            } else {
                Button {
                    if let name = carLink.pairCurrent(with: vehicleID) {
                        pairNote = "Paired with \(name)."
                    } else {
                        pairNote = "No Bluetooth audio is connected. Get in the car, connect the phone to its stereo, then tap again."
                    }
                } label: {
                    Label("Pair this car's Bluetooth", systemImage: "dot.radiowaves.left.and.right")
                }
                .accessibilityIdentifier("pairCarBluetooth")
            }
            if let pairNote { Text(pairNote).font(.caption).foregroundStyle(.secondary) }
        } header: {
            Text("Car Bluetooth")
        } footer: {
            Text("When this stereo is connected, drives are logged to this car on their own. You can also limit automatic drives to times your car is connected (Garage › Drives).")
        }
    }
}
