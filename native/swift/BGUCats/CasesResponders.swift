import SwiftUI

/// Cases, the responders' side (docs/app-plan/09-cases.md, H3): "Cases to
/// look at" in Profile, the open cases most urgent first; the closed ones a
/// page at a time; and a case's page as a responder reads it
/// (`CaseView(asResponder: true)`). All of it only while `GET /me` says
/// `cases.responder`. The words are in `CasesWords`, with the reporter's.

/// The open cases (`GET /cases`), in the server's order: `now` first, then
/// `today`, then `wait`, the oldest first within each. Read each time it
/// shows, so a case moved on its page is where the server now has it.
struct ResponderCasesView: View {
    let world: World
    let session: Session
    @State private var cases: [CatCase] = []
    @State private var phase: Phase = .loading

    enum Phase {
        case loading
        case loaded
        case failed
    }

    var body: some View {
        List {
            switch phase {
            case .loading:
                Section {
                    ProgressView(CasesWords.loading)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("cases.loading")
                }
            case .failed:
                Section {
                    Text(CasesWords.casesFailed)
                        .accessibilityIdentifier("cases.failed")
                    Button(CasesWords.tryAgain) {
                        Task { await load() }
                    }
                    .accessibilityIdentifier("cases.retry")
                }
            case .loaded:
                if cases.isEmpty {
                    Section {
                        Text(CasesWords.noneOpen)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("cases.none")
                    }
                } else {
                    Section {
                        ForEach(cases) { shown in
                            NavigationLink {
                                CaseView(world: world, session: session, caseId: shown.id, asResponder: true)
                            } label: {
                                CaseRow(world: world, shown: shown)
                            }
                            .accessibilityIdentifier("case.\(shown.id)")
                        }
                    }
                }
            }
            Section {
                NavigationLink {
                    ClosedCasesView(world: world, session: session)
                } label: {
                    Label(CasesWords.closedTitle, systemImage: "checkmark.circle")
                }
                .accessibilityIdentifier("cases.closed")
            }
        }
        .navigationTitle(CasesWords.toLookAt)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await load()
        }
        .task {
            world.trail.mark("cases: list")
            await load()
        }
    }

    private func load() async {
        do {
            let answer = try await world.backend.openCases()
            cases = answer
            phase = .loaded
            world.trail.mark("cases: \(answer.count) open")
        } catch {
            world.trail.mark("cases: not loaded (\((error as? ApiError)?.status ?? 0))")
            if FeedModel.signInEnded(error) { return }
            // A list on screen stays when a pull fails.
            if case .loaded = phase { return }
            phase = .failed
        }
    }
}

/// The closed cases (`GET /cases?state=closed`), the newest closed first,
/// a page at a time: the next is read with the server's `cursor` when the
/// last row comes into view.
struct ClosedCasesView: View {
    let world: World
    let session: Session
    @State private var cases: [CatCase] = []
    @State private var cursor: String?
    @State private var phase: Phase = .loading
    @State private var more = false
    @State private var moreFailed = false

    enum Phase {
        case loading
        case loaded
        case failed
    }

    var body: some View {
        List {
            switch phase {
            case .loading:
                Section {
                    ProgressView(CasesWords.loading)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("closed-cases.loading")
                }
            case .failed:
                Section {
                    Text(CasesWords.casesFailed)
                        .accessibilityIdentifier("closed-cases.failed")
                    Button(CasesWords.tryAgain) {
                        Task { await load() }
                    }
                    .accessibilityIdentifier("closed-cases.retry")
                }
            case .loaded:
                if cases.isEmpty {
                    Section {
                        Text(CasesWords.noneClosed)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("closed-cases.none")
                    }
                } else {
                    Section {
                        ForEach(cases) { shown in
                            NavigationLink {
                                CaseView(world: world, session: session, caseId: shown.id, asResponder: true)
                            } label: {
                                CaseRow(world: world, shown: shown)
                            }
                            .accessibilityIdentifier("case.\(shown.id)")
                            .onAppear {
                                if shown.id == cases.last?.id {
                                    Task { await loadMore() }
                                }
                            }
                        }
                        if more {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                        } else if moreFailed {
                            Button(CasesWords.moreFailed + " " + CasesWords.tryAgain) {
                                Task { await loadMore() }
                            }
                            .accessibilityIdentifier("closed-cases.more-retry")
                        }
                    }
                }
            }
        }
        .navigationTitle(CasesWords.closedTitle)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await load()
        }
        .task {
            world.trail.mark("cases: closed list")
            await load()
        }
    }

    /// The first page, again: what was read before is replaced.
    private func load() async {
        do {
            let page = try await world.backend.closedCases(cursor: nil)
            cases = page.cases
            cursor = page.cursor
            moreFailed = false
            phase = .loaded
            world.trail.mark("cases: \(page.cases.count) closed")
        } catch {
            world.trail.mark("cases: closed not loaded (\((error as? ApiError)?.status ?? 0))")
            if FeedModel.signInEnded(error) { return }
            if case .loaded = phase { return }
            phase = .failed
        }
    }

    /// The next page, once, while the server sent a cursor.
    private func loadMore() async {
        guard let next = cursor, !more else { return }
        more = true
        defer { more = false }
        do {
            let page = try await world.backend.closedCases(cursor: next)
            let known = Set(cases.map(\.id))
            cases += page.cases.filter { !known.contains($0.id) }
            cursor = page.cursor
            moreFailed = false
            world.trail.mark("cases: \(page.cases.count) more closed")
        } catch {
            world.trail.mark("cases: more closed not loaded (\((error as? ApiError)?.status ?? 0))")
            if FeedModel.signInEnded(error) { return }
            moreFailed = true
        }
    }
}

/// One case in a responders' list: its first photo, what is wrong, how
/// urgent and how long ago, and where it is (how it ended, once closed).
/// Read as one.
struct CaseRow: View {
    let world: World
    let shown: CatCase

    var body: some View {
        let wrong = shown.kinds.compactMap(CasesWords.kind)
        let urgency = shown.urgency.flatMap(CasesWords.urgency)
        let age = shown.createdAt.map { PostCard.age(of: $0, now: world.now()) }
        let status = shown.status == "closed"
            ? (CasesWords.outcome(shown.outcome) ?? CasesWords.status(shown.status))
            : CasesWords.status(shown.status)
        HStack(spacing: 12) {
            PhotoView(url: shown.photos.first.flatMap { $0.thumb ?? $0.medium }, photos: world.photos)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(wrong.isEmpty ? CasesWords.aCase : wrong.joined(separator: ", "))
                    .font(.body.weight(.semibold))
                Text([urgency, age].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(urgency == CasesWords.urgency("now") ? Color.red : Color.secondary)
                if let status {
                    Label(status, systemImage: CasesWords.symbol(shown.status))
                        .font(.subheadline)
                        .foregroundStyle(shown.status == "closed" ? Color.secondary : Color.primary)
                }
                // Marked, not moved: the order stays the server's.
                if shown.overdue {
                    Label(CasesWords.waitingLong, systemImage: "clock.badge.exclamationmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// Where the cat is, on a responder's page of a case (CA3; #221): a small
/// map of the system's (`CaseMap`, drawn in MapView.swift with the map)
/// with a pin, and the phone's accuracy as a circle
/// when it was sent; "Open in Maps", which hands the place to Apple's
/// Maps. A closed case's place is rounded, and the page says it is
/// approximate; a case with none says no location was sent. The place
/// goes in no trail line: the trail says only that Maps was opened.
struct CasePlaceSection: View {
    let world: World
    let place: CatCase.Place?
    let closed: Bool
    @Environment(\.openURL) private var openURL

    /// Apple's Maps, by its own address (maps.apple.com), with a pin at the
    /// place: iOS hands it to the Maps app.
    static func maps(_ place: CatCase.Place) -> URL? {
        var parts = URLComponents(string: "https://maps.apple.com/")
        parts?.queryItems = [
            URLQueryItem(name: "ll", value: "\(place.lat),\(place.lon)"),
            URLQueryItem(name: "q", value: CasesWords.mapsName),
        ]
        return parts?.url
    }

    var body: some View {
        Section(CasesWords.placeTitle) {
            if let place {
                CaseMap(lat: place.lat, lon: place.lon, accuracyM: place.accuracyM, pin: CasesWords.placeTitle)
                    .frame(height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(CasesWords.placeTitle)
                    .accessibilityIdentifier("case.place.map")
                if closed || place.accuracyM == nil {
                    Text(CasesWords.placeApproximate)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("case.place.approximate")
                } else if let accuracy = place.accuracyM {
                    Text(CasesWords.accuracy(accuracy))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("case.place.accuracy")
                }
                Button {
                    world.trail.mark("case: opened in Maps")
                    if let address = CasePlaceSection.maps(place) {
                        openURL(address)
                    }
                } label: {
                    Label(CasesWords.openInMaps, systemImage: "map")
                }
                .accessibilityIdentifier("case.place.open")
            } else {
                Label(CasesWords.noPlaceSent, systemImage: "location.slash")
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(CasesWords.noPlaceSent)
                    .accessibilityIdentifier("case.place.none")
            }
        }
    }
}
