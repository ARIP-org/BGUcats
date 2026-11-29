import SwiftUI

/// Blocked people (`GET /blocks`; the web app's `Blocked` in
/// web/social/friends.js, and its `block.*` words), opened from Profile:
/// the people the member blocked, newest first, each with Unblock. Read
/// each time the page opens. A row does not open the person's page: while
/// the block stands the server answers `gone` for it. The system's own
/// `List` and buttons.
struct BlockedView: View {
    let world: World
    @StateObject private var model: BlockedModel

    init(world: World) {
        self.world = world
        _model = StateObject(wrappedValue: BlockedModel(world: world))
    }

    var body: some View {
        List {
            Section {
                Text(BlockedWords.listLead)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("blocked.lead")
            }
            if let lifted = model.lifted {
                Section {
                    Text(lifted)
                        .accessibilityIdentifier("blocked.lifted")
                }
            }
            content
        }
        .navigationTitle(BlockedWords.listTitle)
        .navigationBarTitleDisplayMode(.inline)
        .alert("That did not work", isPresented: noteShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.note ?? "")
        }
        .refreshable {
            await model.load()
        }
        .task {
            world.trail.mark("blocked: opened")
            await model.load()
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            Section {
                ProgressView("Loading…")
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("blocked.loading")
            }
        case .failed:
            Section {
                Text(BlockedWords.failed)
                    .accessibilityIdentifier("blocked.failed")
                Button("Try again") {
                    Task { await model.load() }
                }
                .accessibilityIdentifier("blocked.retry")
            }
        case .loaded:
            if model.people.isEmpty {
                Section {
                    Text(BlockedWords.none)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("blocked.none")
                }
            } else {
                Section {
                    ForEach(model.people) { person in
                        row(person)
                    }
                }
            }
        }
    }

    /// Their face, their name and their username; Unblock. Not a link.
    private func row(_ person: Person) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                AvatarView(person: person, photos: world.photos, size: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(person.shownName)
                        .font(.body.weight(.semibold))
                    if let username = person.username {
                        Text("@\(username)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(person.username.map { "\(person.shownName), @\($0)" } ?? person.shownName)
            .accessibilityIdentifier("blocked.\(person.userId)")
            Spacer(minLength: 0)
            if model.lifting.contains(person.userId) {
                ProgressView()
            } else {
                Button(BlockedWords.unblock) {
                    Task { await model.lift(person) }
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("\(BlockedWords.unblock) \(person.shownName)")
                .accessibilityIdentifier("unblock.\(person.userId)")
            }
        }
    }

    private var noteShown: Binding<Bool> {
        Binding(get: { model.note != nil }, set: { up in
            if !up {
                model.note = nil
            }
        })
    }
}

/// What the page reads and sends. An unblock takes the row off only once
/// the server has it; one that fails leaves the row and says why.
@MainActor
final class BlockedModel: ObservableObject {
    enum Phase {
        case loading
        case loaded
        case failed
    }

    @Published private(set) var people: [Person] = []
    @Published private(set) var phase: Phase = .loading
    /// "{name} is unblocked", after the last one.
    @Published private(set) var lifted: String?
    /// The people whose unblock is on its way.
    @Published private(set) var lifting: Set<String> = []
    /// Something that failed, in words.
    @Published var note: String?

    private let world: World

    init(world: World) {
        self.world = world
    }

    func load() async {
        do {
            let answer = try await world.backend.blocks()
            people = answer
            phase = .loaded
            world.trail.mark("blocked: \(answer.count) listed")
        } catch {
            world.trail.mark("blocked: not loaded (\((error as? ApiError)?.status ?? 0))")
            if FeedModel.signInEnded(error) { return }
            // A list on screen stays when a pull fails.
            if case .loaded = phase { return }
            phase = .failed
        }
    }

    /// Unblock. They are not friends again, and the page does not say they
    /// are. Asks no terms: the API needs none. The rest of the app hears of
    /// it, so the feed and the friends page read again.
    func lift(_ person: Person) async {
        guard !lifting.contains(person.userId) else { return }
        lifting.insert(person.userId)
        defer { lifting.remove(person.userId) }
        do {
            try await world.backend.unblock(userId: person.userId)
            world.trail.mark("block: lifted")
            people.removeAll { $0.id == person.userId }
            lifted = FriendsWords.fill(BlockedWords.lifted, ["name": person.shownName])
            People.post(person.userId, .unblocked)
        } catch {
            world.trail.mark("block: lift failed (\((error as? ApiError)?.status ?? 0))")
            if FeedModel.signInEnded(error) { return }
            note = FriendsWords.failure((error as? ApiError)?.message ?? "Try again.")
        }
    }
}

/// The web app's words for the list of people blocked (web/i18n/en.json),
/// as written there; a Linux test holds them to it.
enum BlockedWords {
    static let listTitle = "Blocked people"
    static let listLead = "People you blocked do not see your posts or your page, and you do not see theirs."
    static let unblock = "Unblock"
    static let lifted = "{name} is unblocked"
    static let none = "You have not blocked anyone."
    static let failed = "The list could not be loaded."
}
