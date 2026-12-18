import MapKit
import PhotosUI
import SwiftUI

enum MarketFormat {
    static func duration(_ min: Int?) -> String {
        guard let min, min > 0 else { return "" }
        if min < 60 { return "\(min) min" }
        let h = Double(min) / 60
        return h == h.rounded() ? "\(Int(h)) h" : String(format: "%.1f h", h)
    }
    static let day: DateFormatter = { let f = DateFormatter(); f.dateStyle = .medium; return f }()
    static let dayTime: DateFormatter = { let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short; return f }()
}

/// Listing photos, saved as JPEGs next to the market data.
enum MarketPhotos {
    static var folder: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("market-photos")
    }
    static func save(_ data: Data) -> String? {
        guard let folder, let img = UIImage(data: data) else { return nil }
        let scale = min(1, 1600 / max(img.size.width, img.size.height))
        let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
        let resized = UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        guard let jpg = resized.jpegData(compressionQuality: 0.8) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = UUID().uuidString + ".jpg"
        do { try jpg.write(to: folder.appendingPathComponent(name)); return name } catch { return nil }
    }
    static func image(_ name: String) -> UIImage? {
        guard let folder else { return nil }
        return UIImage(contentsOfFile: folder.appendingPathComponent(name).path)
    }
}

// MARK: - Listing page

struct ListingDetailView: View {
    let listingID: UUID
    @State private var store = MarketStore.shared
    @State private var showCheckout = false
    @State private var showReport = false
    @State private var gpxURL: URL?
    @State private var viewed = false

    var body: some View {
        if let l = store.listing(listingID) {
            content(l)
                .onAppear {
                    guard !viewed else { return }
                    viewed = true
                    store.recordView(l)
                    if store.canSeeRoute(l) && !l.sensitive && l.route.count >= 2 { gpxURL = GPX.file(name: l.title, points: l.route) }
                    #if DEBUG
                    print("SpeedWatch MARKET detail \(l.title) owned=\(store.owns(l))"); fflush(stdout)
                    if UserDefaults.standard.bool(forKey: "SWMarketCheckout") { showCheckout = true }
                    #endif
                }
        } else {
            ContentUnavailableView("Listing removed", systemImage: "nosign", description: Text("The seller or SpeedWatch took this listing down."))
        }
    }

    private func content(_ l: Listing) -> some View {
        let owned = store.owns(l)
        let mine = l.sellerID == store.me
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ListingArt(listing: l, size: 120)
                    .frame(height: 200).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(alignment: .topLeading) { if l.isDemo { DemoBadge().padding(10) } }
                header(l)
                accessCard(l)
                specs(l)
                routeMap(l, unlocked: store.canSeeRoute(l))
                if !l.whatYouGet.isEmpty {
                    section("What you get") {
                        ForEach(l.whatYouGet, id: \.self) { item in
                            Label(item, systemImage: "checkmark").font(.subheadline)
                        }
                        if l.delivery == .digital && l.access == .publicLegal {
                            Text("You're buying the seller's guide. The trails are public: anyone can ride them without buying.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Text(l.summary).font(.body)
                section("Safety and access") {
                    row("Hazards", l.hazards)
                    row("Bring", l.equipment)
                    row("Rules", l.restrictions)
                    row("Season", l.season)
                    row("Last checked", MarketFormat.day.string(from: l.lastVerified))
                }
                section("Refunds") {
                    Text(l.delivery == .digital
                         ? "Full refund within 7 days if the guide doesn't match this page. Refunds come from SpeedWatch, not the seller."
                         : "Full refund up to 48 hours before the booked day, or if the seller cancels.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if owned || mine { ownerActions(l, mine: mine) }
                Button { showReport = true } label: { Label("Report wrong access info or a problem", systemImage: "flag") }
                    .font(.footnote).tint(.secondary)
                    .padding(.bottom, 90)
            }
            .padding()
        }
        .appBackground()
        .navigationTitle(l.category.title)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { if !mine { buyBar(l, owned: owned) } }
        .sheet(isPresented: $showCheckout) { CheckoutSheet(listing: l) }
        .sheet(isPresented: $showReport) { ReportSheet(listing: l).presentationDetents([.medium]) }
    }

    private func header(_ l: Listing) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(l.title).font(.title2.weight(.bold))
            HStack(spacing: 6) {
                Image(systemName: "mappin.and.ellipse"); Text(l.region)
                Text("·"); Text(l.delivery.title)
            }
            .font(.subheadline).foregroundStyle(.secondary)
            let r = store.rating(of: l.sellerID)
            let seller = store.seller(l.sellerID)
            HStack(spacing: 8) {
                Image(systemName: "person.crop.circle.fill").font(.title2).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text("@\(l.sellerHandle)").font(.subheadline.weight(.semibold))
                        if seller?.verified == true { Image(systemName: "checkmark.seal.fill").foregroundStyle(.blue).font(.caption) }
                    }
                    Text(r.sold == 0 ? "New seller · no sales yet" : "\(r.sold) sold · \(r.refunds) refunded")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("No reviews yet").font(.caption).foregroundStyle(.secondary)
            }
            .padding(10).dashPanel(radius: 12)
        }
    }

    private func accessCard(_ l: Listing) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            MarketAccessBadge(access: l.access)
            Text(l.access.explainer).font(.footnote)
            if l.sensitive {
                Label("Sensitive area: the exact route stays private, even after purchase.", systemImage: "leaf.fill")
                    .font(.caption).foregroundStyle(.green)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashPanel(radius: 12)
    }

    private func specs(_ l: Listing) -> some View {
        let items: [(String, String)] = [
            ("Distance", l.distanceMi.map { String(format: "%.1f mi", $0) } ?? "—"),
            ("Time", l.durationMin.map { MarketFormat.duration($0) } ?? "—"),
            ("Climb", l.elevGainFt.map { "\($0) ft" } ?? "—"),
            ("Descent", l.elevLossFt.map { "\($0) ft" } ?? "—"),
            ("Level", l.difficulty.title),
            (l.delivery == .booking ? "Group" : "Surface", l.delivery == .booking ? "max \(l.capacity ?? 0)" : (l.surface.isEmpty ? "—" : l.surface)),
        ]
        return VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(items.indices, id: \.self) { i in
                    let item = items[i]
                    VStack(alignment: .leading, spacing: 2) {
                        DashLabel(item.0)
                        Text(item.1).font(Theme.instrument(15)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10).dashPanel(radius: 10)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(l.vehicles) { v in
                        Label(v.title, systemImage: v.icon).font(.caption.weight(.semibold))
                            .padding(.horizontal, 8).padding(.vertical, 4).background(Theme.panel, in: Capsule())
                    }
                    if !l.terrain.isEmpty {
                        Text(l.terrain).font(.caption).padding(.horizontal, 8).padding(.vertical, 4).background(Theme.panel, in: Capsule())
                    }
                }
            }
        }
    }

    @ViewBuilder private func routeMap(_ l: Listing, unlocked: Bool) -> some View {
        let showRoute = unlocked && !l.sensitive && l.route.count >= 2
        if showRoute || l.area != nil {
            VStack(alignment: .leading, spacing: 6) {
                Map(initialPosition: showRoute ? MapCameraPosition.automatic : MapCameraPosition.region(MKCoordinateRegion(center: l.area!, latitudinalMeters: 6000, longitudinalMeters: 6000)),
                    interactionModes: [.pan, .zoom]) {
                    if showRoute {
                        MapPolyline(coordinates: l.route.map(\.coordinate)).stroke(Theme.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        if let s = l.start { Marker("Start", systemImage: "flag.fill", coordinate: s).tint(.green) }
                    } else if let a = l.area {
                        MapCircle(center: a, radius: 1600).foregroundStyle(Theme.accent.opacity(0.2)).stroke(Theme.accent, lineWidth: 1)
                    }
                }
                .mapStyle(.hybrid(elevation: .realistic))
                .frame(height: 200)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                Label(showRoute ? "Full route" : (l.delivery == .booking ? "Meet-up details come with your booking confirmation." : "Rough area. The exact route unlocks after purchase."),
                      systemImage: showRoute ? "lock.open" : "lock")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func ownerActions(_ l: Listing, mine: Bool) -> some View {
        section(mine ? "Your listing" : "You own this") {
            if mine {
                Text("\(l.views) views · \(store.sales(of: l)) sold · status: \(l.status == .published ? "live" : l.status == .inReview ? "in review" : "removed")")
                    .font(.subheadline)
                if l.status != .removed {
                    Button("Take down listing", role: .destructive) { store.withdraw(l) }
                }
            } else {
                if let s = l.start {
                    Button { AppRouter.shared.drive(to: s, name: "\(l.title) start") } label: {
                        Label("Route to the start in Drive", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                    }
                    .buttonStyle(.borderedProminent)
                } else if let a = l.area, l.delivery == .booking {
                    Button { AppRouter.shared.drive(to: a, name: l.title) } label: {
                        Label("Directions to the area", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                    }
                    .buttonStyle(.borderedProminent)
                }
                if let gpxURL {
                    ShareLink(item: gpxURL) { Label("Export GPX", systemImage: "square.and.arrow.up") }
                }
            }
        }
    }

    private func buyBar(_ l: Listing, owned: Bool) -> some View {
        let digitalOwned = owned && l.delivery == .digital
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(l.priceCents.dollars).font(Theme.instrument(22, weight: .bold))
                Text(l.delivery == .booking ? "per rider · no added fees" : "one-time · no added fees").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            Button { showCheckout = true } label: {
                Text(digitalOwned ? "Owned" : (l.delivery == .booking ? "Book" : "Buy guide"))
                    .font(.headline).frame(minWidth: 130).padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(digitalOwned || l.status != .published)
            .accessibilityIdentifier("marketBuy")
        }
        .padding(.horizontal).padding(.vertical, 10)
        .background(.bar)
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            DashLabel(title)
            c()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func row(_ k: String, _ v: String) -> some View {
        if !v.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text(k).font(.subheadline.weight(.semibold)).frame(width: 96, alignment: .leading)
                Text(v).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Checkout

struct CheckoutSheet: View {
    let listing: Listing
    @State private var store = MarketStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var key = UUID().uuidString
    @State private var date = Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()
    @State private var error: String?
    @State private var order: Order?
    @State private var paying = false

    var body: some View {
        NavigationStack {
            if let order {
                ReceiptView(order: order, listing: listing) { dismiss() }
            } else {
                form
            }
        }
    }

    private var form: some View {
        let q = Commission.quote(priceCents: listing.priceCents, seller: listing.sellerID, config: store.config)
        return Form {
            Section { TestModeStrip().listRowInsets(EdgeInsets()) }
            Section {
                HStack(spacing: 12) {
                    ListingArt(listing: listing).frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading) {
                        Text(listing.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                        Text("@\(listing.sellerHandle) · \(listing.delivery.title)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if listing.delivery == .booking {
                    DatePicker("Ride day", selection: $date, in: Date()..., displayedComponents: .date)
                }
            }
            Section {
                LabeledContent("Price", value: q.priceCents.dollars)
                LabeledContent("Fees added", value: "$0.00")
                LabeledContent { Text(q.buyerPaysCents.dollars).font(Theme.instrument(17, weight: .bold)) } label: { Text("You pay").bold() }
            }
            Section {
                LabeledContent("Seller receives", value: q.sellerNetCents.dollars)
                LabeledContent("SpeedWatch (\(Commission.bpsText(q.rateBps)))", value: q.commissionCents.dollars)
                LabeledContent("Card processing", value: q.processingCents.dollars)
            } header: { Text("Where your money goes") } footer: {
                Text(q.processingPayer == .seller
                     ? "The card fee comes out of the seller's share, not on top of your price."
                     : "SpeedWatch pays the card fee out of its share.")
            }
            Section {
                Label(listing.delivery == .digital ? "Card via secure web checkout (Stripe, test mode)" : "Card or Apple Pay (Stripe, test mode)",
                      systemImage: "creditcard")
                    .font(.subheadline)
                Text(listing.delivery == .digital
                     ? "Delivered right away to Purchases: route, notes and GPX. Refund within 7 days if it doesn't match the listing."
                     : "Confirmation goes to Purchases. Full refund up to 48 hours before the ride day.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Payment") }
            if let error { Section { Text(error).foregroundStyle(.red).font(.footnote) } }
            Section {
                Button {
                    pay()
                } label: {
                    HStack { Spacer(); Text(paying ? "Processing…" : "Pay \(q.buyerPaysCents.dollars) (test)").bold(); Spacer() }
                }
                .disabled(paying)
                .accessibilityIdentifier("marketPay")
            }
        }
        .navigationTitle("Checkout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }

    private func pay() {
        paying = true
        error = nil
        do {
            // The same key is reused if Pay is tapped twice, so only one order is made.
            order = try store.purchase(listingID: listing.id, idempotencyKey: key,
                                       bookingDate: listing.delivery == .booking ? date : nil)
        } catch {
            self.error = error.localizedDescription
        }
        paying = false
    }
}

struct ReceiptView: View {
    let order: Order
    let listing: Listing
    var done: () -> Void

    var body: some View {
        List {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 48)).foregroundStyle(.green)
                    Text(listing.delivery == .booking ? "Booked" : "It's yours").font(.title2.bold())
                    Text("TEST PAYMENT · no money moved").font(Theme.label(.caption)).foregroundStyle(.orange)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            Section("Receipt") {
                LabeledContent("Item", value: order.listingTitle)
                if let d = order.bookingDate { LabeledContent("Ride day", value: MarketFormat.day.string(from: d)) }
                LabeledContent("Paid", value: order.quote.buyerPaysCents.dollars)
                LabeledContent("Date", value: MarketFormat.dayTime.string(from: order.paidAt ?? order.createdAt))
                LabeledContent("Order", value: String(order.id.uuidString.prefix(8)))
            }
            Section {
                Text(listing.delivery == .digital
                     ? "Find it any time in Market › Purchases. Open the route in Drive or export the GPX from the listing page."
                     : "Your booking is in Market › Purchases. The seller gets your handle and ride day, never your card.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Receipt")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) } }
    }
}

// MARK: - Purchases

struct PurchasesView: View {
    @State private var store = MarketStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if store.myPurchases.isEmpty {
                ContentUnavailableView("No purchases yet", systemImage: "bag",
                                       description: Text("Guides you buy and rides you book show up here, ready to open in Drive."))
            }
            ForEach(store.myPurchases) { o in
                NavigationLink {
                    ListingDetailView(listingID: o.listingID)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(o.listingTitle).font(.subheadline.weight(.semibold)).lineLimit(2)
                            Spacer()
                            Text(o.quote.priceCents.dollars).font(Theme.instrument(14))
                        }
                        HStack(spacing: 6) {
                            Text(MarketFormat.day.string(from: o.createdAt))
                            if let d = o.bookingDate { Text("· ride \(MarketFormat.day.string(from: d))") }
                            Spacer()
                            Text(o.status == .refunded ? "REFUNDED" : "PAID").font(.caption2.weight(.bold))
                                .foregroundStyle(o.status == .refunded ? .orange : .green)
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .swipeActions {
                    if o.status == .paid {
                        Button("Refund") { try? store.refund(o.id, reason: "Buyer asked (test build)", actor: "buyer") }.tint(.orange)
                    }
                }
            }
            if !store.myPurchases.isEmpty {
                Section { Text("Swipe left on an order to try a refund (test build).").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Purchases")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}

// MARK: - Report

struct ReportSheet: View {
    let listing: Listing
    @State private var store = MarketStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var reason = "Wrong access info"
    @State private var note = ""
    static let reasons = ["Wrong access info", "Trespassing or closed land", "Sensitive or protected area", "Copied from someone else",
                          "Misleading listing", "Scam or fraud", "Other"]

    var body: some View {
        NavigationStack {
            Form {
                Picker("Problem", selection: $reason) { ForEach(Self.reasons, id: \.self) { Text($0) } }
                TextField("What's wrong? (optional)", text: $note, axis: .vertical).lineLimit(3...6)
                Section {
                    Text("Three reports take a listing down for review. A listing is removed if access has changed or permission was withdrawn.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Report listing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") { store.report(listing, reason: reason, note: note); dismiss() }
                }
            }
        }
    }
}
