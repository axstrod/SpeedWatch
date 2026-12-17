import CoreLocation
import MapKit
import SwiftUI

/// Market tab (test build): guides, GPS packs and bookings from riders and
/// operators. Browse as a list or on a map; everything is checked for access.
struct MarketScreen: View {
    enum Mode: String, CaseIterable, Identifiable {
        case browse = "Browse", map = "Map"
        var id: Self { self }
    }
    enum Sheet: String, Identifiable {
        case sell, onboarding, filters, purchases, dashboard, admin
        var id: Self { self }
    }

    @State private var store = MarketStore.shared
    @State private var query = ""
    @State private var filters = MarketStore.Filters()
    @State private var sort: MarketStore.Sort = .recommended
    @State private var mode: Mode = .browse
    @State private var sheet: Sheet?
    @State private var path = NavigationPath()

    private var results: [Listing] { store.search(query, filters: filters, sort: sort) }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                TestModeStrip()
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases) { m in Text(m.rawValue).tag(m) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal).padding(.vertical, 6)
                categoryBar
                switch mode {
                case .browse: browse
                case .map: MarketMapView(listings: results) { path.append($0) }
                }
            }
            .appBackground()
            .navigationTitle("Market")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Trails, regions, rides")
            .onSubmit(of: .search) { store.logSearch(query, results: results.count) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button { sheet = .purchases } label: { Label("Purchases", systemImage: "bag") }
                        Button { sheet = store.mySeller == nil ? .onboarding : .dashboard } label: {
                            Label("Seller dashboard", systemImage: "chart.bar.xaxis")
                        }
                        Divider()
                        Button { sheet = .admin } label: { Label("Admin (test build)", systemImage: "lock.shield") }
                    } label: { Image(systemName: "person.crop.circle") }
                    .accessibilityIdentifier("marketMenu")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { sheet = store.mySeller == nil ? .onboarding : .sell } label: {
                        Label("Sell", systemImage: "plus.circle.fill").labelStyle(.titleAndIcon)
                    }
                    .accessibilityIdentifier("marketSell")
                }
            }
            .navigationDestination(for: Listing.self) { l in ListingDetailView(listingID: l.id) }
            .sheet(item: $sheet) { s in
                switch s {
                case .sell: CreateListingView()
                case .onboarding: SellerOnboardingView { sheet = .sell }
                case .filters: MarketFiltersSheet(filters: $filters, sort: $sort).presentationDetents([.medium, .large])
                case .purchases: NavigationStack { PurchasesView() }
                case .dashboard: NavigationStack { SellerDashboardView() }
                case .admin: NavigationStack { AdminDashboardView() }
                }
            }
            .onAppear { store.releaseDue() }
            #if DEBUG
            .onAppear(perform: applyDebug)
            #endif
        }
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button { sheet = .filters } label: {
                    Label(filters.activeCount > 0 ? "Filters \(filters.activeCount)" : "Filters", systemImage: "slider.horizontal.3")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
                .tint(filters.activeCount > 0 ? Theme.accent : .secondary)
                .accessibilityIdentifier("marketFilters")
                chip(nil, "All", "square.grid.2x2")
                ForEach(ListingCategory.allCases) { c in chip(c, c.short, c.icon) }
            }
            .padding(.horizontal).padding(.bottom, 6)
        }
    }

    private func chip(_ c: ListingCategory?, _ title: String, _ icon: String) -> some View {
        let on = filters.category == c
        return Button { filters.category = c } label: {
            Label(title, systemImage: icon).font(.caption.weight(.semibold))
        }
        .buttonStyle(.bordered).buttonBorderShape(.capsule)
        .tint(on ? Theme.accent : .secondary)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var browse: some View {
        let items = results
        if items.isEmpty {
            MarketEmptyState(searching: !query.isEmpty || filters.activeCount > 0 || filters.category != nil,
                             sell: { sheet = store.mySeller == nil ? .onboarding : .sell },
                             demo: store.hasDemo ? nil : { store.seedDemo(withSales: false) })
        } else {
            List {
                let bookings = items.filter { $0.delivery == .booking }
                let guides = items.filter { $0.delivery == .digital }
                if filters.category == nil && query.isEmpty && !bookings.isEmpty && !guides.isEmpty {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(bookings) { l in
                                    NavigationLink(value: l) { BookingTile(listing: l) }.buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                    } header: { DashLabel("Rides and bookings") }
                    Section {
                        ForEach(guides) { l in NavigationLink(value: l) { ListingRow(listing: l) } }
                    } header: { DashLabel("Guides and GPS packs") }
                } else {
                    Section {
                        ForEach(items) { l in NavigationLink(value: l) { ListingRow(listing: l) } }
                    } header: {
                        HStack {
                            DashLabel("\(items.count) listing\(items.count == 1 ? "" : "s")")
                            Spacer()
                            Text(sort.title).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    FeeFooter(config: store.config)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
        }
    }

    #if DEBUG
    private func applyDebug() {
        let d = UserDefaults.standard
        if d.bool(forKey: "SWMarketReset") { store.resetAll() }
        if d.bool(forKey: "SWMarketDemo") { store.seedDemo(withSales: d.bool(forKey: "SWMarketSales")) }
        if d.string(forKey: "SWMarketMode") == "map" { mode = .map }
        if let c = d.string(forKey: "SWMarketCategory"), let cat = ListingCategory(rawValue: c) { filters.category = cat }
        if let t = d.string(forKey: "SWMarketOpen"), path.isEmpty,
           let l = store.published.first(where: { $0.title.lowercased().contains(t.lowercased()) }) {
            path.append(l)
        }
        if d.bool(forKey: "SWMarketSeller") && store.mySeller == nil {
            try? store.becomeSeller(handle: "ridgeline_rider", bio: "Weekend MTB in the Santa Cruz Mountains.", region: "Santa Cruz", agreed: true)
            store.connectTestPayouts()
        }
        // A listing of this phone's own seller, bought once by a demo buyer, to fill the seller dashboard.
        if d.bool(forKey: "SWMarketSellerSale"), store.mySeller != nil, store.myListings.isEmpty,
           var l = store.published.first(where: { $0.isDemo && $0.delivery == .digital }) {
            l.id = UUID()
            l.title = "My UCSC after-work loop"
            l.isDemo = true
            l.views = 0
            if let mine = try? store.submit(l, confirmedRights: true, confirmedAccurate: true) {
                _ = try? store.purchase(listingID: mine.id, idempotencyKey: "demo-own-\(mine.id)", buyer: UUID(),
                                        now: Date().addingTimeInterval(-9 * 86400), demo: true)
                _ = try? store.purchase(listingID: mine.id, idempotencyKey: "demo-own2-\(mine.id)", buyer: UUID(), demo: true)
                store.releaseDue()
            }
        }
        if let s = d.string(forKey: "SWMarketSheet"), let sh = Sheet(rawValue: s) { sheet = sh }
        print("SpeedWatch MARKET listings=\(store.published.count) orders=\(store.state.orders.count) ledgerBalanced=\(store.ledgerBalances())")
        fflush(stdout)
    }
    #endif
}

/// Orange strip across the top of every market screen in the test build.
struct TestModeStrip: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "testtube.2")
            Text("MARKETPLACE TEST VERSION · payments simulated, no money moves")
        }
        .font(Theme.label(.caption2))
        .tracking(0.6)
        .foregroundStyle(.black)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .background(Color.orange)
        .accessibilityIdentifier("marketTestStrip")
    }
}

struct FeeFooter: View {
    let config: CommissionConfig
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("How fees work", systemImage: "info.circle").font(.footnote.weight(.semibold))
            Text("Buyers pay the listed price, nothing added. SpeedWatch keeps \(Commission.bpsText(config.standardBps)) of each completed sale\(config.processingPayer == .seller ? ", and the card processor's fee comes out of the seller's share" : ""). Refunded sales earn SpeedWatch nothing.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

struct MarketEmptyState: View {
    var searching: Bool
    var sell: () -> Void
    var demo: (() -> Void)?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: searching ? "magnifyingglass" : "storefront")
                    .font(.system(size: 44, weight: .light)).foregroundStyle(Theme.accent)
                Text(searching ? "Nothing matches yet" : "The market is empty").font(.title3.weight(.semibold))
                Text(searching
                     ? "No listing fits those filters. Searches like this one show sellers what riders want."
                     : "No one has listed a guide or ride yet. Riders who know a legal trail well, and operators who run guided days, can be first.")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button(action: sell) { Label("Sell a guide or ride", systemImage: "plus.circle.fill").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                if let demo, !searching {
                    Button(action: demo) { Label("Load DEMO listings (test build)", systemImage: "testtube.2") }
                        .buttonStyle(.bordered).tint(.orange)
                        .accessibilityIdentifier("marketLoadDemo")
                    Text("Demo listings are examples to try the screens. They are labelled DEMO and never appear in the real marketplace.")
                        .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            .padding(24)
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Cards

struct MarketAccessBadge: View {
    let access: AccessClass
    var compact = false
    var color: Color {
        switch access {
        case .publicLegal, .designatedArea: .green
        case .privateAuthorized: .teal
        case .permissionRequired: .orange
        case .unverified: .yellow
        }
    }
    var body: some View {
        Label(compact ? (access.isVerified ? "Verified access" : access.title) : access.title, systemImage: access.icon)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: Capsule())
    }
}

struct DemoBadge: View {
    var body: some View {
        Text("DEMO")
            .font(.caption2.weight(.heavy)).tracking(1)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .foregroundStyle(.black)
            .background(Color.orange, in: RoundedRectangle(cornerRadius: 4))
            .accessibilityLabel("Demo listing, not real")
    }
}

/// Category art when a listing has no photo: icon over a dark gradient.
struct ListingArt: View {
    let listing: Listing
    var size: CGFloat = 64
    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.accent.opacity(0.55), Theme.panel], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let name = listing.photos.first, let img = MarketPhotos.image(name) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                Image(systemName: listing.category.icon)
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
        .clipped()
    }
}

struct ListingRow: View {
    let listing: Listing
    @State private var store = MarketStore.shared

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ListingArt(listing: listing).frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if listing.isDemo { DemoBadge() }
                    Text(listing.category.title.uppercased()).font(Theme.label(.caption2)).foregroundStyle(Theme.dim)
                }
                Text(listing.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                HStack(spacing: 8) {
                    if let mi = listing.distanceMi { Text(String(format: "%.1f mi", mi)) }
                    if let g = listing.elevGainFt { Text("↑\(g) ft") }
                    Text(listing.difficulty.title)
                    Text(listing.region).lineLimit(1)
                }
                .font(.caption).foregroundStyle(.secondary)
                MarketAccessBadge(access: listing.access, compact: true)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                Text(listing.priceCents.dollarsShort).font(Theme.instrument(17))
                Text(listing.delivery == .booking ? "per rider" : "guide").font(.caption2).foregroundStyle(.secondary)
                if store.owns(listing) { Text("OWNED").font(.caption2.weight(.bold)).foregroundStyle(.green) }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

struct BookingTile: View {
    let listing: Listing
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                ListingArt(listing: listing, size: 90).frame(width: 220, height: 110)
                HStack {
                    if listing.isDemo { DemoBadge() }
                    Spacer()
                    Text(listing.priceCents.dollarsShort).font(Theme.instrument(15, weight: .bold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.black.opacity(0.55), in: Capsule()).foregroundStyle(.white)
                }
                .padding(8)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(listing.title).font(.subheadline.weight(.semibold)).lineLimit(2, reservesSpace: true)
                HStack(spacing: 6) {
                    Image(systemName: "clock")
                    Text(MarketFormat.duration(listing.durationMin))
                    Image(systemName: "person.2")
                    Text("max \(listing.capacity ?? 0)")
                }
                .font(.caption).foregroundStyle(.secondary)
                MarketAccessBadge(access: listing.access, compact: true)
            }
            .padding(10)
        }
        .frame(width: 220)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.panelStroke))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - Map

struct MarketMapView: View {
    let listings: [Listing]
    var open: (Listing) -> Void
    @State private var camera: MapCameraPosition = .region(MKCoordinateRegion(
        center: .init(latitude: 37.05, longitude: -121.95), span: .init(latitudeDelta: 1.1, longitudeDelta: 1.1)))
    @State private var selected: Listing?

    var body: some View {
        Map(position: $camera) {
            ForEach(listings.filter { $0.area != nil }) { l in
                // Approximate area only: the exact route is for buyers.
                MapCircle(center: l.area!, radius: 1200)
                    .foregroundStyle(Theme.accent.opacity(0.18))
                    .stroke(Theme.accent, lineWidth: 1)
                Annotation(l.title, coordinate: l.area!) {
                    Button { selected = l } label: {
                        Text(l.priceCents.dollarsShort)
                            .font(Theme.instrument(12, weight: .bold))
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(selected?.id == l.id ? Theme.accent : Theme.panel, in: Capsule())
                            .foregroundStyle(selected?.id == l.id ? .black : .primary)
                            .overlay(Capsule().stroke(Theme.accent))
                    }
                }
            }
            UserAnnotation()
        }
        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
        .mapControls { MapUserLocationButton(); MapCompass(); MapScaleView() }
        .safeAreaInset(edge: .bottom) {
            if let s = selected {
                Button { open(s) } label: { ListingRow(listing: s).padding(12).dashPanel() }
                    .buttonStyle(.plain).padding(.horizontal).padding(.bottom, 8)
            } else {
                Text("Circles show the rough area. Exact routes unlock after purchase.")
                    .font(.caption).padding(8).dashPanel(radius: 10).padding(.bottom, 8)
            }
        }
    }
}

// MARK: - Filters

struct MarketFiltersSheet: View {
    @Binding var filters: MarketStore.Filters
    @Binding var sort: MarketStore.Sort
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Sort") {
                    Picker("Sort by", selection: $sort) { ForEach(MarketStore.Sort.allCases) { Text($0.title).tag($0) } }
                }
                Section {
                    Toggle("Verified access only", isOn: $filters.verifiedOnly)
                } footer: {
                    Text("Public trails, official riding areas, and private land with the owner's permission on file.")
                }
                Section("What") {
                    Picker("Type", selection: $filters.delivery) {
                        Text("Any").tag(DeliveryKind?.none)
                        ForEach(DeliveryKind.allCases) { Text($0.title).tag(DeliveryKind?.some($0)) }
                    }
                    Picker("Vehicle", selection: $filters.vehicle) {
                        Text("Any").tag(MarketVehicle?.none)
                        ForEach(MarketVehicle.allCases) { Text($0.title).tag(MarketVehicle?.some($0)) }
                    }
                    Picker("Difficulty", selection: $filters.difficulty) {
                        Text("Any").tag(Difficulty?.none)
                        ForEach(Difficulty.allCases) { Text($0.title).tag(Difficulty?.some($0)) }
                    }
                }
                Section("Price") {
                    Picker("Up to", selection: $filters.maxPriceCents) {
                        Text("Any price").tag(Int?.none)
                        ForEach([500, 1000, 2500, 5000, 10000], id: \.self) { Text($0.dollarsShort).tag(Int?.some($0)) }
                    }
                }
                Section {
                    Picker("Within", selection: $filters.withinMiles) {
                        Text("Anywhere").tag(Double?.none)
                        ForEach([10.0, 25, 50, 100], id: \.self) { Text("\(Int($0)) mi").tag(Double?.some($0)) }
                    }
                    .onChange(of: filters.withinMiles) { _, v in
                        filters.near = v == nil ? nil : AppModel.shared.trip.location.fix?.coordinate
                    }
                } header: { Text("Distance") } footer: {
                    if filters.withinMiles != nil && filters.near == nil { Text("Needs your location. Turn on location for SpeedWatch.") }
                }
                Section {
                    Button("Clear filters", role: .destructive) {
                        let c = filters.category
                        filters = MarketStore.Filters()
                        filters.category = c
                    }
                }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
