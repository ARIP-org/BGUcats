import SwiftUI
import UIKit

/// A person's page (`GET /users/{userId}`; the web app's `PersonPage` in
/// web/social/friends.js, and its words), opened from the friends page,
/// Social's podium or a post's author: Profile's layout without the
/// settings (docs/ui-v4-spec.md, §16a): their face, 104 pt, their name as a
/// large title and "@username"; a card of the cats they found, since when
/// the two are friends and the friends in common; "This is you" on one's
/// own; and their posts (`GET /users/{userId}/posts`) on the feed's own
/// card. The same menu as a friend's row is the bar's `ellipsis`, Remove
/// only while they are friends; blocked, their page goes and the page it
/// came from is back. A person who is not here any more says so.
struct PersonView: View {
    let world: World
    /// As the friends page had them: the bar's title until the page is read.
    let person: Person
    @StateObject private var model: PersonModel
    @StateObject private var posts: FeedModel
    @Environment(\.dismiss) private var dismiss

    init(world: World, session: Session, person: Person) {
        self.world = world
        self.person = person
        _model = StateObject(wrappedValue: PersonModel(world: world, userId: person.userId))
        _posts = StateObject(wrappedValue: FeedModel(world: world, session: session, source: .person(person.userId)))
    }

    var body: some View {
        content
            .navigationTitle(model.detail?.person.shownName ?? person.shownName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let detail = model.detail, !detail.me {
                    ToolbarItem(placement: .topBarTrailing) {
                        menu(detail)
                    }
                }
            }
            .postActions(posts, world: world)
            .personDialogs(
                toRemove: $model.toRemove,
                toBlock: $model.toBlock,
                reporting: $model.reporting,
                note: $model.note,
                world: world,
                remove: { person in Task { await model.remove(person) } },
                block: { person in Task { await model.block(person) } }
            )
            // Blocked: their page is gone, back to where one came from.
            .onChange(of: model.left) { _, left in
                if left {
                    dismiss()
                }
            }
            .task {
                if model.detail == nil {
                    world.trail.mark("person: opened")
                    await model.load()
                }
            }
            .task {
                await posts.open()
            }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView("Loading…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .gone:
            ContentUnavailableView {
                Label(person.shownName, systemImage: "person.crop.circle.badge.xmark")
            } description: {
                Text(FriendsWords.gone)
                    .accessibilityIdentifier("person.gone")
            }
        case .failed(let why):
            ContentUnavailableView {
                Label(person.shownName, systemImage: "wifi.exclamationmark")
            } description: {
                Text(FriendsWords.failure(why))
            } actions: {
                Button("Try again") {
                    Task {
                        await model.load()
                        await posts.refresh()
                    }
                }
                .buttonStyle(.glassProminent)
                .accessibilityIdentifier("person.retry")
            }
        case .loaded(let detail):
            ScrollView {
                VStack(spacing: 22) {
                    header(detail)
                    postsSection(detail)
                }
                .padding(.vertical)
            }
            .refreshable {
                await model.load()
                await posts.refresh()
            }
        }
    }

    /// The face, the names, and the counters the server's answer earns.
    private func header(_ detail: PersonDetail) -> some View {
        VStack(spacing: 14) {
            AvatarView(person: detail.person, photos: world.photos, size: 104)
            VStack(spacing: 2) {
                Text(detail.person.shownName)
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("person.name")
                if let username = detail.person.username {
                    Text("@\(username)")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("person.username")
                }
            }
            if detail.me {
                Text(FriendsWords.thisIsYou)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.orange.opacity(0.18), in: Capsule())
                    .accessibilityIdentifier("person.you")
            }
            HStack(spacing: 0) {
                counter(
                    "\(detail.found)",
                    PersonWords.cats,
                    said: FriendsWords.plural(FriendsWords.personFoundOne, FriendsWords.personFoundOther, detail.found),
                    id: "found"
                )
                if detail.friend, let since = detail.friendSince {
                    Divider()
                    counter(
                        PersonView.monthYear(since),
                        PersonWords.since,
                        said: FriendsWords.fill(FriendsWords.friendsSince, ["date": PersonView.monthYear(since)]),
                        id: "since"
                    )
                }
                if let mutual = detail.mutual, mutual > 0 {
                    Divider()
                    counter(
                        "\(mutual)",
                        PersonWords.inCommon,
                        said: FriendsWords.plural(FriendsWords.mutualOne, FriendsWords.mutualOther, mutual),
                        id: "mutual"
                    )
                }
            }
            .padding(.vertical, 12)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 22))
        }
        .padding(.horizontal)
        .frame(maxWidth: .infinity)
    }

    /// A column of the card: the number large, what it counts under it;
    /// read as the web app's chip says it ("9 cats found").
    private func counter(_ value: String, _ title: String, said: String, id: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title2.bold())
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(said)
        .accessibilityIdentifier("person.stat.\(id)")
    }

    /// Their posts, newest first, on the feed's card.
    @ViewBuilder private func postsSection(_ detail: PersonDetail) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(FriendsWords.posts)
                .font(.headline)
                .padding(.horizontal)
            switch posts.phase {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity)
            case .failed(let why):
                VStack(alignment: .leading, spacing: 8) {
                    Text(why)
                        .foregroundStyle(.secondary)
                    Button("Try again") {
                        Task { await posts.refresh() }
                    }
                    .buttonStyle(.glass)
                }
                .padding(.horizontal)
            case .loaded:
                if posts.posts.isEmpty {
                    Text(FriendsWords.fill(FriendsWords.noPosts, ["name": detail.person.shownName]))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                        .accessibilityIdentifier("person.no-posts")
                }
                LazyVStack(spacing: 28) {
                    ForEach(posts.posts) { post in
                        // No author link: their page is the one open.
                        PostCard(post: post, world: world, model: posts)
                    }
                    if posts.hasMore {
                        ProgressView()
                            .padding()
                            .task {
                                await posts.more()
                            }
                    }
                }
            }
        }
    }

    /// The friend's menu, in the bar: Remove while they are friends,
    /// Block, and Report last and red.
    private func menu(_ detail: PersonDetail) -> some View {
        Menu {
            if detail.friend {
                Button(FriendsWords.remove, systemImage: "person.badge.minus") {
                    model.toRemove = detail.person
                }
            }
            Button(FriendsWords.block, systemImage: "hand.raised") {
                model.toBlock = detail.person
            }
            Button(FriendsWords.report, systemImage: "flag", role: .destructive) {
                model.reporting = detail.person
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel(FriendsWords.fill(FriendsWords.optionsFor, ["name": detail.person.shownName]))
        .accessibilityIdentifier("person.menu")
    }

    /// "Mar 2026", as the web app's `monthYear`.
    static func monthYear(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).year())
    }
}

/// What a person's page reads and sends.
@MainActor
final class PersonModel: ObservableObject {
    enum Phase {
        case loading
        case loaded(PersonDetail)
        /// Nobody, an account going away, or someone a block keeps apart.
        case gone
        case failed(String)
    }

    @Published private(set) var phase: Phase = .loading
    @Published var toRemove: Person?
    @Published var toBlock: Person?
    @Published var reporting: Person?
    @Published var note: String?
    /// Blocked from here: the page goes.
    @Published private(set) var left = false

    private let world: World
    private let userId: String

    init(world: World, userId: String) {
        self.world = world
        self.userId = userId
    }

    var detail: PersonDetail? {
        if case .loaded(let detail) = phase { return detail }
        return nil
    }

    func load() async {
        do {
            phase = .loaded(try await world.backend.person(userId: userId))
        } catch {
            if FeedModel.signInEnded(error) { return }
            let refusal = error as? ApiError
            if refusal?.code == "gone" {
                world.trail.mark("person: gone")
                phase = .gone
                return
            }
            // A page on screen stays when a pull fails.
            if detail != nil { return }
            phase = .failed(refusal?.message ?? "Try again.")
        }
    }

    /// "Remove from friends", confirmed: the page stays, no longer a friend's.
    func remove(_ person: Person) async {
        toRemove = nil
        do {
            try await world.backend.removeFriend(userId: person.userId)
            world.trail.mark("friends: removed")
            if var now = detail {
                now.friend = false
                now.friendSince = nil
                phase = .loaded(now)
            }
            People.post(person.userId, .unfriended)
        } catch {
            world.trail.mark("friends: remove failed (\((error as? ApiError)?.status ?? 0))")
            if FeedModel.signInEnded(error) { return }
            note = FriendsWords.failure((error as? ApiError)?.message ?? "Try again.")
        }
    }

    /// "Block", confirmed: their posts leave the lists on screen and the
    /// page goes.
    func block(_ person: Person) async {
        toBlock = nil
        do {
            try await world.backend.block(userId: person.userId)
            world.trail.mark("block: sent")
            People.post(person.userId, .blocked)
            left = true
        } catch {
            world.trail.mark("block: failed (\((error as? ApiError)?.status ?? 0))")
            if FeedModel.signInEnded(error) { return }
            note = FriendsWords.failure((error as? ApiError)?.message ?? "Try again.")
        }
    }
}

/// The design's words for the card on a person's page (docs/ui-v4-spec.md,
/// §16a), which the web app does not have: each column's name.
enum PersonWords {
    static let cats = "Cats"
    static let since = "Friends since"
    static let inCommon = "In common"
}
