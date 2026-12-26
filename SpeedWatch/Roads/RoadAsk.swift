import CoreLocation
import Foundation
import Observation
import SwiftUI

/// Premium "describe the drive you want". The phone picks candidate roads from
/// the ratings, checks the live forecast and closures on the best of them, then
/// asks the road-finder server function (Claude, key kept on the server) to
/// choose and explain. With no server, it answers on the phone from the same data.
@MainActor
@Observable
final class RoadAsk {
    static let shared = RoadAsk()

    struct Pick: Identifiable, Hashable {
        var roadID: String
        var why: String
        var call: RoadVerdict.Call?
        var conditions: String?
        var distanceMi: Double?
        var id: String { roadID }
    }

    struct Message: Identifiable, Hashable {
        enum Role { case user, answer }
        let id = UUID()
        var role: Role
        var text: String
        var picks: [Pick] = []
        var note: String?
    }

    private(set) var messages: [Message] = []
    private(set) var busy = false
    private(set) var status = ""
    var catalog: BayAreaRoads = .shared

    static let examples = [
        "Fast, windy roads with minimal traffic and few pedestrians at night",
        "Calm coastal drive with my parents this Sunday",
        "Mountain road with big views, within 40 miles",
        "Forest and shade, nothing too tight",
    ]

    func reset() { messages = []; status = "" }

    func send(_ raw: String, origin: CLLocationCoordinate2D?) async {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy, Premium.isActive else { return }
        messages.append(Message(role: .user, text: text))
        busy = true
        defer { busy = false; status = "" }
        if let origin {
            status = "Finding roads near you…"
            await catalog.load(near: origin, radiusMi: 100)
        }

        // Follow-ups ("closer to Marin", "less tight") build on the last question.
        let lastUser = messages.dropLast().last { $0.role == .user }?.text
        var q = RoadQuery.parse(text)
        if let lastUser, q.understood.count < 2 { q = RoadQuery.parse(lastUser + ". " + text) }
        let candidates = q.isEmpty ? RoadQuery.parse("scenic").rank(catalog, origin: origin, limit: 20) : q.rank(catalog, origin: origin, limit: 20)
        guard !candidates.isEmpty else {
            messages.append(Message(role: .answer, text: "Nothing nearby fits all of that. Try a wider area or drop one of the must-haves."))
            return
        }

        status = "Checking the forecast and closures…"
        let checked = await conditions(for: Array(candidates.prefix(10)))
        let now = Date()
        let mid = origin ?? .init(latitude: 37.55, longitude: -122.1)
        let dark = SunCalc.position(at: now, lat: mid.latitude, lng: mid.longitude).elevation < -6

        status = "Choosing roads…"
        do {
            let answer = try await askServer(text, q: q, candidates: candidates, checked: checked, origin: origin, dark: dark, now: now)
            messages.append(answer)
        } catch {
            print("SpeedWatch ROADASK server unavailable: \(error)"); fflush(stdout)
            messages.append(localAnswer(q: q, candidates: candidates, checked: checked, origin: origin, dark: dark, error: error))
        }
    }

    // MARK: Live conditions

    private func conditions(for roads: [AreaRoad]) async -> [String: RoadVerdict] {
        let lines = roads.map { ($0.id, catalog.line($0), $0.bikes >= 4, $0.inCalifornia) }
        return await withTaskGroup(of: (String, RoadVerdict?).self) { g in
            for (id, line, bikes, ca) in lines where !line.isEmpty {
                g.addTask {
                    let input = await ConditionsService.shared.input(for: line, california: ca)
                    if input.weatherFailed && input.hours.isEmpty { return (id, nil) }
                    return (id, RoadVerdict.make(input: input, line: line, cyclists: bikes ? "high" : nil))
                }
            }
            var out: [String: RoadVerdict] = [:]
            for await (id, v) in g { if let v { out[id] = v } }
            return out
        }
    }

    // MARK: Server (Claude via Supabase Edge Function "road-finder")

    private func askServer(_ text: String, q: RoadQuery, candidates: [AreaRoad], checked: [String: RoadVerdict],
                           origin: CLLocationCoordinate2D?, dark: Bool, now: Date) async throws -> Message {
        let fmt = DateFormatter()
        fmt.dateFormat = "EEEE h:mm a"
        let history = messages.dropLast().suffix(6).map { m -> [String: String] in
            ["role": m.role == .user ? "user" : "assistant",
             "text": m.role == .user ? m.text : m.text + " Picks: " + m.picks.compactMap { catalog.road($0.roadID)?.name }.joined(separator: ", ")]
        }
        let cands: [[String: Any]] = candidates.map { r in
            var c: [String: Any] = [
                "id": r.id, "name": r.name, "segment": r.segment, "region": r.region, "length_mi": r.lengthMi,
                "ratings": r.found == nil
                    ? ["twisty": r.twisty, "flow": r.flow, "views": r.views, "traffic": r.traffic,
                       "pedestrians": r.peds, "cyclists": r.bikes, "remote": r.remote]
                    : ["twisty": r.twisty, "flow": r.flow, "views": r.views, "traffic": r.traffic],
                "ratings_from": r.found == nil ? "CurveCrew, by hand" : "estimated from map data; nobody has checked this road",
                "night": r.nightText, "note": r.note, "cautions": r.cautions, "best_time": r.best,
                "moods": r.moods.map(\.title),
            ]
            if let s = catalog.shapes[r.id] {
                c["corners_per_mi"] = (s.cornersPerMile * 10).rounded() / 10
                if let f = s.climbFt { c["climb_ft"] = f.rounded() }
            }
            if let o = origin, let d = catalog.distanceMi(r, from: o) { c["miles_from_user"] = d.rounded() }
            if let v = checked[r.id] { c["conditions_now"] = ["call": v.call.rawValue, "summary": v.summary] }
            return c
        }
        let body: [String: Any] = [
            "question": text, "history": history, "local_time": fmt.string(from: now), "dark_now": dark,
            "understood": q.understood, "candidates": cands,
        ]
        let data = try await callRoadFinder(body)
        struct R: Decodable { struct P: Decodable { var id: String; var why: String }; var reply: String; var picks: [P] }
        let r = try JSONDecoder().decode(R.self, from: data)
        let picks = r.picks.compactMap { p -> Pick? in
            guard let road = candidates.first(where: { $0.id == p.id }) else { return nil }
            return pick(road, why: p.why, checked: checked, origin: origin)
        }
        guard !picks.isEmpty || !r.reply.isEmpty else { throw URLError(.cannotParseResponse) }
        return Message(role: .answer, text: r.reply, picks: picks)
    }

    /// 402 = the server hasn't seen this purchase for this account yet (bought
    /// before signing in, or renewed): show it the purchase, then ask once more.
    private func callRoadFinder(_ body: [String: Any]) async throws -> Data {
        do {
            return try await Supabase.shared.function("road-finder", json: body)
        } catch let e as SupabaseError {
            guard case .http(402, _) = e, await PremiumStore.shared.sync(force: true) else { throw e }
            return try await Supabase.shared.function("road-finder", json: body)
        }
    }

    // MARK: On-phone answer

    private func localAnswer(q: RoadQuery, candidates: [AreaRoad], checked: [String: RoadVerdict],
                             origin: CLLocationCoordinate2D?, dark: Bool, error: Error) -> Message {
        // Prefer roads that aren't a "Wait" right now, keep the ranking otherwise.
        let ordered = candidates.prefix(10).sorted { a, b in
            let wa = checked[a.id]?.call == .wait, wb = checked[b.id]?.call == .wait
            return wa != wb ? !wa : q.score(a) > q.score(b)
        }
        let picks = ordered.prefix(5).map { pick($0, why: RoadQuery.why($0, q), checked: checked, origin: origin) }
        var text = q.understood.isEmpty ? "Here are some of the best roads nearby."
            : "Best matches for " + q.understood.joined(separator: ", ") + "."
        if q.night, !dark { text += " Gated park roads are left out since you'll be driving after dark." }
        if checked.values.contains(where: { $0.call == .wait }) { text += " Anything with bad weather right now is moved down." }
        let note: String
        if case .http(let code, _)? = error as? SupabaseError, code == 404 || code == 501 {
            note = "Matched on your phone. Full AI answers switch on once the server update is in."
        } else if case .aiDeclined? = error as? SupabaseError {
            note = "Matched on your phone. AI answers are off; turn them on in You › Privacy."
        } else if case .http(403, _)? = error as? SupabaseError {
            note = "Matched on your phone. Pick a handle in You › Account to get full AI answers."
        } else if case .http(402, _)? = error as? SupabaseError {
            note = "Matched on your phone. The server couldn't confirm your Premium yet; try again in a minute."
        } else if case .http(429, let why)? = error as? SupabaseError {
            note = why.contains("month") ? "Matched on your phone: your 60 AI answers for the last 30 days are used up."
                                         : "Matched on your phone: today's AI question limit is used up."
        } else {
            note = "Matched on your phone (no connection to the AI right now)."
        }
        return Message(role: .answer, text: text, picks: picks, note: note)
    }

    private func pick(_ r: AreaRoad, why: String, checked: [String: RoadVerdict], origin: CLLocationCoordinate2D?) -> Pick {
        let v = checked[r.id]
        return Pick(roadID: r.id, why: why, call: v?.call, conditions: v?.summary,
                    distanceMi: origin.flatMap { catalog.distanceMi(r, from: $0) })
    }
}

// MARK: - View

struct RoadAskScreen: View {
    var model: RoadAsk = .shared
    var origin: CLLocationCoordinate2D?
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if model.messages.isEmpty { intro }
                        ForEach(model.messages) { m in
                            switch m.role {
                            case .user: userBubble(m.text)
                            case .answer: AnswerView(message: m, catalog: model.catalog)
                            }
                        }
                        if model.busy {
                            HStack(spacing: 8) { ProgressView(); Text(model.status).font(.footnote).foregroundStyle(.secondary) }
                                .id("busy")
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding()
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: model.messages.count) { withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
                .onChange(of: model.busy) { withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
            }
            inputBar
        }
        .appBackground()
        .navigationTitle("Describe your drive")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !model.messages.isEmpty {
                ToolbarItem(placement: .topBarTrailing) { Button("New") { model.reset() }.disabled(model.busy) }
            }
        }
        #if DEBUG
        .task {
            if let q = UserDefaults.standard.string(forKey: "SWRoadAsk"), model.messages.isEmpty {
                await model.send(q, origin: origin)
                for m in model.messages where m.role == .answer {
                    print("SpeedWatch ROADASK picks=\(m.picks.map(\.roadID).joined(separator: ",")) note=\(m.note ?? "-")"); fflush(stdout)
                }
            }
        }
        #endif
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Say what kind of drive you want: the roads, the scenery, how much traffic, when you're going. You'll get roads near you that fit, checked against the forecast for right now, and against Caltrans closures in California.")
                .font(.subheadline)
            DashLabel("Try")
            ForEach(RoadAsk.examples, id: \.self) { e in
                Button { draft = e; focused = true } label: {
                    HStack {
                        Text(e).font(.subheadline).multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "arrow.up.left").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .dashPanel(radius: 12)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func userBubble(_ text: String) -> some View {
        HStack {
            Spacer(minLength: 40)
            Text(text).font(.body).foregroundStyle(.black)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Theme.accent, in: .rect(cornerRadius: 16))
        }
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            TextField("What are you in the mood for?", text: $draft, axis: .vertical)
                .lineLimit(1...4)
                .focused($focused)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(Color.primary.opacity(0.07), in: .rect(cornerRadius: 18))
                .submitLabel(.send)
                .onSubmit(send)
                .accessibilityIdentifier("roadAskField")
            Button(action: send) {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
            }
            .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || model.busy)
            .accessibilityLabel("Send")
        }
        .padding(.horizontal).padding(.vertical, 8)
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Theme.panelStroke).frame(height: 1) }
    }

    private func send() {
        let t = draft
        draft = ""
        Task { await model.send(t, origin: origin) }
    }
}

private struct AnswerView: View {
    let message: RoadAsk.Message
    let catalog: BayAreaRoads

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message.text).font(.body)
            ForEach(Array(message.picks.enumerated()), id: \.element.id) { i, p in
                if let r = catalog.road(p.roadID) {
                    NavigationLink(value: AreaRoadDestination(id: r.id)) { card(i + 1, r, p) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("roadAskPick")
                }
            }
            if let n = message.note { Text(n).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.trailing, 24)
    }

    private func card(_ n: Int, _ r: AreaRoad, _ p: RoadAsk.Pick) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(n)").font(Theme.instrument(14, weight: .bold)).foregroundStyle(Theme.accent)
                Text(r.name).font(.headline)
                Spacer()
                if let d = p.distanceMi { Text(String(format: "%.0f mi", d)).font(Theme.instrument(12)).foregroundStyle(.secondary) }
            }
            Text("\(r.segment) · \(r.region)").font(.caption).foregroundStyle(.secondary)
            Text(p.why).font(.subheadline)
            if let c = p.call {
                Label(p.conditions ?? c.rawValue, systemImage: c == .go ? "checkmark.circle.fill" : c == .caution ? "exclamationmark.triangle.fill" : "hand.raised.fill")
                    .font(.caption).foregroundStyle(c == .go ? .green : c == .caution ? .orange : .red)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashPanel(radius: 12)
    }
}
