import SwiftUI

/// My proposals (`GET /me/proposals`), opened from Profile: the new cats
/// the member added with "A cat that isn't here", newest first, and what
/// became of each. Read each time the page opens. A row says the name idea
/// (or that there was none), when it was sent, the place when it is one
/// this app knows, and its status in words; one an admin approved or
/// merged opens that cat's page. The web app has no such page: the words
/// are the planner's draft, all in `MyProposalsWords`. The system's own
/// `List`.
struct MyProposalsView: View {
    let world: World
    let session: Session
    @StateObject private var model: MyProposalsModel
    /// Read once a page: coming back from a cat it opened shows the list
    /// as it was, and pulling reads it again.
    @State private var opened = false

    init(world: World, session: Session) {
        self.world = world
        self.session = session
        _model = StateObject(wrappedValue: MyProposalsModel(world: world))
    }

    var body: some View {
        List {
            content
        }
        .navigationTitle(MyProposalsWords.title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await model.load()
        }
        .task {
            guard !opened else { return }
            opened = true
            world.trail.mark("my proposals: opened")
            await model.load()
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            Section {
                ProgressView("Loading…")
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("my-proposals.loading")
            }
        case .failed:
            Section {
                Text(MyProposalsWords.failed)
                    .accessibilityIdentifier("my-proposals.failed")
                Button("Try again") {
                    Task { await model.load() }
                }
                .accessibilityIdentifier("my-proposals.retry")
            }
        case .loaded:
            if model.proposals.isEmpty {
                Section {
                    Text(MyProposalsWords.none)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("my-proposals.none")
                }
            } else {
                Section {
                    ForEach(model.proposals) { proposal in
                        if let catId = proposal.opensCat {
                            NavigationLink {
                                CatView(world: world, session: session, catId: catId)
                                    .onAppear {
                                        world.trail.mark("my proposals: opened a cat")
                                    }
                            } label: {
                                row(proposal)
                            }
                            .accessibilityIdentifier("proposal.\(proposal.id)")
                        } else {
                            row(proposal)
                                .accessibilityIdentifier("proposal.\(proposal.id)")
                        }
                    }
                }
            }
        }
    }

    /// The name idea; then when it was sent and where; then what became of
    /// it, and the cat's name when the app has read it. Read as one.
    private func row(_ proposal: Proposal) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(proposal.nameIdea.isEmpty ? MyProposalsWords.noNameIdea : proposal.nameIdea)
                .font(.body.weight(.semibold))
                .foregroundStyle(proposal.nameIdea.isEmpty ? Color.secondary : Color.primary)
            if let under = under(proposal) {
                Text(under)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let status = MyProposalsWords.status(proposal.status) {
                Label(status, systemImage: MyProposalsWords.symbol(proposal.status))
                    .font(.subheadline)
                    .foregroundStyle(proposal.status == "open" ? Color.secondary : Color.primary)
            }
            if let name = catName(proposal) {
                Text(name)
                    .font(.subheadline)
                    .foregroundStyle(.tint)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    /// "Sent 2 days ago · Student Union", with whichever there is.
    private func under(_ proposal: Proposal) -> String? {
        var parts: [String] = []
        if let at = proposal.createdAt {
            parts.append(MyProposalsWords.sent(PostCard.age(of: at, now: world.now())))
        }
        if let area = proposal.area {
            parts.append(area)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The name of the cat a row opens, if the cats read have one for it.
    private func catName(_ proposal: Proposal) -> String? {
        proposal.opensCat.flatMap { model.names[$0] }
    }
}

/// What the page reads. The proposals each time it opens; and, when one
/// of them is a cat now, the campus's cats (`GET /cats`), for its name.
/// A failure of that second read leaves the names out and nothing else.
@MainActor
final class MyProposalsModel: ObservableObject {
    enum Phase {
        case loading
        case loaded
        case failed
    }

    @Published private(set) var proposals: [Proposal] = []
    @Published private(set) var phase: Phase = .loading
    /// The cats' names, by id, once read.
    @Published private(set) var names: [String: String] = [:]

    private let world: World

    init(world: World) {
        self.world = world
    }

    func load() async {
        do {
            let answer = try await world.backend.myProposals()
            proposals = answer
            phase = .loaded
            world.trail.mark("my proposals: \(answer.count) listed")
        } catch {
            world.trail.mark("my proposals: not loaded (\((error as? ApiError)?.status ?? 0))")
            if FeedModel.signInEnded(error) { return }
            // A list on screen stays when a pull fails.
            if case .loaded = phase { return }
            phase = .failed
            return
        }
        guard names.isEmpty, proposals.contains(where: { $0.opensCat != nil }) else { return }
        if let cats = try? await world.backend.cats() {
            names = Dictionary(cats.compactMap { cat in cat.name.map { (cat.id, $0) } }, uniquingKeysWith: { first, _ in first })
        }
    }
}

/// The page's words: the planner's draft (issue #180), since the web app
/// has no such page. Here alone, so they change in one edit.
enum MyProposalsWords {
    static let title = "My proposals"
    static let noNameIdea = "No name idea"
    static let waiting = "Waiting for an admin to look"
    static let added = "Added as a new cat"
    static let known = "It is a cat we already know"
    static let notAdded = "Not added"
    static let none = "You have not added a new cat yet. Scan a cat that isn't here to add one."
    static let failed = "Your proposals could not be loaded."

    /// "Sent 2 days ago", "Sent just now".
    static func sent(_ age: String) -> String {
        age == "Just now" ? "Sent just now" : "Sent \(age)"
    }

    /// What became of it, by `status`; nil for one this app does not know,
    /// and the row has no status line, never the raw word.
    static func status(_ status: String?) -> String? {
        switch status {
        case "open": waiting
        case "approved": added
        case "merged": known
        case "rejected": notAdded
        default: nil
        }
    }

    static func symbol(_ status: String?) -> String {
        switch status {
        case "approved": "checkmark.circle.fill"
        case "merged": "link.circle.fill"
        case "rejected": "xmark.circle"
        default: "clock"
        }
    }
}
