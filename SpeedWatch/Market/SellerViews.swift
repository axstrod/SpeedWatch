import CoreLocation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Onboarding

struct SellerOnboardingView: View {
    var onDone: () -> Void
    @State private var store = MarketStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var handle = ""
    @State private var bio = ""
    @State private var region = ""
    @State private var agreed = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section { TestModeStrip().listRowInsets(EdgeInsets()) }
                Section {
                    TextField("Handle", text: $handle).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Area you ride or operate in", text: $region)
                    TextField("A line about you (optional)", text: $bio, axis: .vertical).lineLimit(2...4)
                } header: { Text("Seller profile") } footer: {
                    Text("Same account you already use. Buyers see your handle and area, never your email.")
                }
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        rule("Only sell what you made or have the right to sell.")
                        rule("Every place gets an honest access class. Private land needs the owner's permission on file.")
                        rule("No closed, protected or trespass-only spots, and no ways around closures.")
                        rule("Public trails: sell your guide, never \"access\". Anyone can ride them free.")
                        rule("SpeedWatch keeps \(Commission.bpsText(store.config.standardBps)) of each completed sale. The card fee comes out of your share. No other fees.")
                    }
                    .font(.footnote)
                    Toggle("I agree to the seller rules", isOn: $agreed)
                } header: { Text("Seller rules") }
                if let error { Section { Text(error).foregroundStyle(.red).font(.footnote) } }
                Section {
                    Button { save() } label: { HStack { Spacer(); Text("Create seller profile").bold(); Spacer() } }
                        .accessibilityIdentifier("marketCreateSeller")
                }
            }
            .navigationTitle("Start selling")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear {
                if handle.isEmpty { handle = store.mySeller?.handle ?? Community.shared.profile?.handle ?? "" }
            }
        }
    }

    private func rule(_ s: String) -> some View {
        Label(s, systemImage: "checkmark.circle").labelStyle(.titleAndIcon)
    }

    private func save() {
        do {
            try store.becomeSeller(handle: handle, bio: bio, region: region, agreed: agreed)
            dismiss()
            onDone()
        } catch { self.error = error.localizedDescription }
    }
}

/// Stands in for Stripe Connect onboarding in the test build.
struct PayoutConnectCard: View {
    @State private var store = MarketStore.shared
    var body: some View {
        if let s = store.mySeller {
            if s.payoutsConnected {
                Label("Payouts connected (Stripe test mode)", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.subheadline)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Connect payouts to start selling").font(.subheadline.weight(.semibold))
                    Text("In the real app this opens Stripe's own sign-up, where you add your ID and bank. SpeedWatch never sees or stores them.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button { store.connectTestPayouts() } label: { Label("Connect test payouts", systemImage: "building.columns") }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("marketConnectPayouts")
                }
            }
        }
    }
}

// MARK: - Create listing

struct CreateListingView: View {
    @State private var store = MarketStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Listing
    @State private var priceText = ""
    @State private var whatText = ""
    @State private var confirmedRights = false
    @State private var confirmedAccurate = false
    @State private var problems: [String] = []
    @State private var importing = false
    @State private var gpxNote: String?
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var published: Listing?

    init() {
        let me = MarketStore.shared.me
        _draft = State(initialValue: Listing(sellerID: me, sellerHandle: MarketStore.shared.mySeller?.handle ?? "",
                                             title: "", category: .mtb, delivery: .digital, summary: "", region: MarketStore.shared.mySeller?.region ?? "",
                                             priceCents: 0, vehicles: [.mtb], difficulty: .intermediate, access: .publicLegal, lastVerified: Date()))
    }

    private var priceCents: Int {
        let t = priceText.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "")
        return Int(((Double(t) ?? 0) * 100).rounded())
    }

    var body: some View {
        NavigationStack {
            if let published {
                publishedView(published)
            } else {
                form
            }
        }
    }

    private var form: some View {
        Form {
            Section { TestModeStrip().listRowInsets(EdgeInsets()) }
            Section { PayoutConnectCard() }
            Section("1 · Category") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                    ForEach(ListingCategory.allCases) { c in
                        Button {
                            draft.category = c
                            if c == .experience { draft.delivery = .booking }
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: c.icon).font(.title3)
                                Text(c.title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                            .background(draft.category == c ? Theme.accent.opacity(0.25) : Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(draft.category == c ? Theme.accent : Theme.panelStroke))
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text(draft.category.examples).font(.caption).foregroundStyle(.secondary)
                Picker("Selling", selection: $draft.delivery) {
                    ForEach(DeliveryKind.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(draft.category == .experience)
            }
            Section("2 · Title") {
                TextField("e.g. Wilder Ridge climb and Twin Oaks descent", text: $draft.title)
            }
            Section {
                TextField("What a rider gets, what makes it good, who it suits", text: $draft.summary, axis: .vertical).lineLimit(4...10)
                TextField("What's included, one per line", text: $whatText, axis: .vertical).lineLimit(2...6)
            } header: { Text("3 · Description") }
            Section {
                PhotosPicker(selection: $photoItems, maxSelectionCount: 5, matching: .images) {
                    Label(draft.photos.isEmpty ? "Add photos" : "\(draft.photos.count) photo\(draft.photos.count == 1 ? "" : "s") added", systemImage: "photo.on.rectangle")
                }
                .onChange(of: photoItems) { _, items in
                    Task {
                        var names: [String] = []
                        for i in items {
                            if let d = try? await i.loadTransferable(type: Data.self), let n = MarketPhotos.save(d) { names.append(n) }
                        }
                        draft.photos = names
                    }
                }
            } header: { Text("4 · Photos") } footer: { Text("Your own photos only. Strip faces and plates of people who didn't agree.") }
            Section {
                TextField("Region, e.g. Santa Cruz Mountains", text: $draft.region)
                if draft.delivery == .digital {
                    Button { importing = true } label: { Label(draft.route.isEmpty ? "Import GPX route" : "Replace GPX route", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
                        .accessibilityIdentifier("marketImportGPX")
                    if let gpxNote { Text(gpxNote).font(.caption).foregroundStyle(.secondary) }
                } else {
                    Button {
                        if let c = AppModel.shared.trip.location.fix?.coordinate { draft.areaLat = c.latitude; draft.areaLng = c.longitude }
                    } label: { Label(draft.area == nil ? "Use my location as the meet-up area" : "Meet-up area set", systemImage: "location") }
                    Stepper("Group size: \(draft.capacity ?? 1)", value: Binding(get: { draft.capacity ?? 1 }, set: { draft.capacity = $0 }), in: 1...30)
                }
            } header: { Text("5 · Where") } footer: {
                Text("Buyers see only a rough circle until they pay. The exact route goes to buyers alone.")
            }
            Section("6 · Vehicles") {
                ForEach(MarketVehicle.allCases) { v in
                    Toggle(isOn: Binding(get: { draft.vehicles.contains(v) }, set: { on in
                        if on { draft.vehicles.append(v) } else { draft.vehicles.removeAll { $0 == v } }
                    })) { Label(v.title, systemImage: v.icon) }
                }
            }
            Section("7 · Trail details") {
                Picker("Difficulty", selection: $draft.difficulty) { ForEach(Difficulty.allCases) { Text($0.title).tag($0) } }
                TextField("Terrain (singletrack, fire road, rock…)", text: $draft.terrain)
                TextField("Surface", text: $draft.surface)
                Stepper("Time: \(MarketFormat.duration(draft.durationMin ?? 60))",
                        value: Binding(get: { draft.durationMin ?? 60 }, set: { draft.durationMin = $0 }), in: 15...720, step: 15)
                TextField("Season and conditions", text: $draft.season)
                TextField("Known hazards", text: $draft.hazards)
                TextField("Recommended gear", text: $draft.equipment)
                TextField("Rules and vehicle limits", text: $draft.restrictions)
            }
            Section {
                HStack {
                    Text("$").font(Theme.instrument(20))
                    TextField("0.00", text: $priceText).keyboardType(.decimalPad).font(Theme.instrument(20))
                        .accessibilityIdentifier("marketPrice")
                    Text(draft.delivery == .booking ? "per rider" : "").foregroundStyle(.secondary)
                }
                if priceCents > 0 {
                    let q = Commission.quote(priceCents: priceCents, seller: store.me, config: store.config)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack { Text("You receive"); Spacer(); Text(q.sellerNetCents.dollars).font(Theme.instrument(15, weight: .bold)).foregroundStyle(.green) }
                        HStack { Text("SpeedWatch \(Commission.bpsText(q.rateBps))"); Spacer(); Text(q.commissionCents.dollars).font(Theme.instrument(13)) }
                        HStack { Text("Card fee (\(q.processingPayer == .seller ? "yours" : "SpeedWatch's"))"); Spacer(); Text(q.processingCents.dollars).font(Theme.instrument(13)) }
                    }
                    .font(.subheadline)
                }
            } header: { Text("8 · Price") } footer: { Text("$1 to $500. Buyers pay exactly this; nothing is added at checkout.") }
            Section {
                Picker("Access", selection: $draft.access) { ForEach(AccessClass.allCases) { Label($0.title, systemImage: $0.icon).tag($0) } }
                Text(draft.access.explainer).font(.caption).foregroundStyle(.secondary)
                if draft.access.needsEvidence || draft.access == .permissionRequired {
                    TextField("Your permission: owner's name, written agreement, dates", text: $draft.accessEvidence, axis: .vertical).lineLimit(2...5)
                    if draft.access.needsEvidence {
                        Text("Private-land listings go live after SpeedWatch checks this.").font(.caption).foregroundStyle(.orange)
                    }
                }
                Toggle("Sensitive area (wildlife, erosion, closures nearby)", isOn: $draft.sensitive)
                Toggle("I have the right to sell this", isOn: $confirmedRights)
                Toggle("The access class and details are accurate", isOn: $confirmedAccurate)
            } header: { Text("9 · Access and rights") } footer: {
                Text("Wrong access info gets listings removed and sellers suspended. Never list closed, protected or trespass-only places.")
            }
            if !problems.isEmpty {
                Section("Fix these first") {
                    ForEach(problems, id: \.self) { Label($0, systemImage: "exclamationmark.circle").foregroundStyle(.red).font(.footnote) }
                }
            }
            Section {
                Button { publish() } label: {
                    HStack { Spacer(); Text(draft.access.needsEvidence ? "10 · Send for review" : "10 · Publish").bold(); Spacer() }
                }
                .disabled(!(store.mySeller?.payoutsConnected ?? false))
                .accessibilityIdentifier("marketPublish")
            } footer: {
                if !(store.mySeller?.payoutsConnected ?? false) { Text("Connect payouts at the top first.") }
            }
        }
        .navigationTitle("New listing")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "gpx") ?? .xml, .xml]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), let g = GPX.parse(data) else {
                gpxNote = "Couldn't read a route from that file."
                return
            }
            draft.route = g.points
            draft.distanceMi = (g.miles * 10).rounded() / 10
            draft.elevGainFt = g.gainFt
            draft.elevLossFt = g.lossFt
            if draft.title.isEmpty, let n = g.name { draft.title = n }
            gpxNote = String(format: "%d points · %.1f mi", g.points.count, g.miles) +
                (g.gainFt.map { " · ↑\($0) ft ↓\(g.lossFt ?? 0) ft" } ?? " · no elevation in file")
        }
    }

    private func publish() {
        draft.priceCents = priceCents
        draft.whatYouGet = whatText.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        draft.lastVerified = Date()
        do {
            published = try store.submit(draft, confirmedRights: confirmedRights, confirmedAccurate: confirmedAccurate)
            problems = []
        } catch MarketError.invalid(let p) {
            problems = p
        } catch {
            problems = [error.localizedDescription]
        }
    }

    private func publishedView(_ l: Listing) -> some View {
        VStack(spacing: 14) {
            Image(systemName: l.status == .published ? "checkmark.seal.fill" : "hourglass")
                .font(.system(size: 52)).foregroundStyle(l.status == .published ? .green : .orange)
            Text(l.status == .published ? "Your listing is live" : "Sent for review").font(.title2.bold())
            Text(l.status == .published
                 ? "Riders can find it in Market now. You'll see views and sales in your seller dashboard."
                 : "Private-land listings go live once SpeedWatch checks the owner's permission.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Done") { dismiss() }.buttonStyle(.borderedProminent)
        }
        .padding(30)
    }
}

// MARK: - Seller dashboard

struct SellerDashboardView: View {
    @State private var store = MarketStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var lastPayout: Int?
    @State private var showSell = false

    var body: some View {
        let t = store.totals(seller: store.me)
        let mine = store.myListings
        let orders = store.state.orders.filter { $0.sellerID == store.me && $0.status != .pending }.sorted { $0.createdAt > $1.createdAt }
        let views = mine.reduce(0) { $0 + $1.views }
        List {
            Section { TestModeStrip().listRowInsets(EdgeInsets()) }
            Section { PayoutConnectCard() }
            Section {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    tile("Earnings", (t.gmv - t.commission - (store.config.processingPayer == .seller ? t.processing : 0)).dollars, .green)
                    tile("Sales", "\(t.completed)", nil)
                    tile("Pending (held)", t.heldCents.dollars, nil)
                    tile("Available", t.availableCents.dollars, Theme.accent)
                    tile("Paid out", t.paidOutCents.dollars, nil)
                    tile("Refunds", "\(t.refundedCount)", t.refundedCount > 0 ? Color.orange : nil)
                    tile("Avg order", t.aov.dollars, nil)
                    tile("Conversion", views == 0 ? "—" : String(format: "%.1f%%", Double(t.completed) / Double(views) * 100), nil)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                Button {
                    lastPayout = store.payOut(seller: store.me)
                } label: { Label("Pay out \(t.availableCents.dollars) to bank (test)", systemImage: "arrow.down.to.line") }
                .disabled(t.availableCents == 0)
                if let p = lastPayout { Text(p > 0 ? "Sent \(p.dollars) (test payout)." : "Nothing available yet.").font(.caption) }
            } header: { DashLabel("Your money") } footer: {
                Text("Sales are held \(store.config.holdDays) days for refunds, then become available. Earnings are after SpeedWatch's \(Commission.bpsText(store.config.standardBps)) and the card fee.")
            }
            Section {
                if mine.isEmpty {
                    Button { showSell = true } label: { Label("Create your first listing", systemImage: "plus.circle.fill") }
                }
                ForEach(mine) { l in
                    NavigationLink { ListingDetailView(listingID: l.id) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(l.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Spacer()
                                Text(l.status == .published ? "LIVE" : l.status == .inReview ? "REVIEW" : "OFF")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(l.status == .published ? .green : l.status == .inReview ? .orange : .secondary)
                            }
                            let s = store.sales(of: l)
                            Text("\(l.views) views · \(s) sold · \(l.views == 0 ? "—" : String(format: "%.0f%%", Double(s) / Double(l.views) * 100)) converted · \(l.priceCents.dollarsShort)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: { DashLabel("Listings") }
            Section {
                if orders.isEmpty { Text("No sales yet.").foregroundStyle(.secondary) }
                ForEach(orders.prefix(30)) { o in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(o.listingTitle).font(.subheadline).lineLimit(1)
                            Text("\(MarketFormat.day.string(from: o.createdAt)) · \(o.status == .refunded ? "refunded" : o.payout.rawValue)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(o.status == .refunded ? "−" + o.quote.priceCents.dollars : "+" + o.quote.sellerNetCents.dollars)
                                .font(Theme.instrument(14)).foregroundStyle(o.status == .refunded ? .orange : .green)
                            Text("of \(o.quote.priceCents.dollars)").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: { DashLabel("Transactions") }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle(store.mySeller.map { "@\($0.handle)" } ?? "Seller")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            ToolbarItem(placement: .topBarLeading) { Button { showSell = true } label: { Image(systemName: "plus") } }
        }
        .sheet(isPresented: $showSell) { CreateListingView() }
        .onAppear { store.releaseDue() }
    }

    private func tile(_ k: String, _ v: String, _ color: Color?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            DashLabel(k)
            Text(v).font(Theme.instrument(19, weight: .bold)).foregroundStyle(color ?? .primary).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12).dashPanel(radius: 12)
    }
}
