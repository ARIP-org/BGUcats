import SwiftUI

/// Home: the feed. Posts and friends' votes on a cat's name, newest first,
/// in the server's order, a page at a time. A post's author opens their
/// page, a vote card's cat its page, on Home's own stack.
struct FeedView: View {
    let world: World
    let session: Session
    @StateObject private var model: FeedModel
    /// The person whose page is open, from a post's author.
    @State private var author: Person?
    /// Home's stack, by value: the cats' gallery (the leading circle, the
    /// design's `square.grid.2x2.fill`) and the cats opened from it or from
    /// a vote card. A page pushed by `isPresented` stays above every page
    /// pushed by value, so a cat opened from a gallery pushed that way went
    /// under it (the walk, 2026-12-01).
    @State private var path = NavigationPath()
    /// A post made in Scan a cat reaches the server: the feed reads itself
    /// again, so the member finds it first when they come Home.
    @ObservedObject private var outbox: Outbox

    init(world: World, session: Session) {
        self.world = world
        self.session = session
        _model = StateObject(wrappedValue: FeedModel(world: world, session: session))
        _outbox = ObservedObject(wrappedValue: world.outbox)
    }

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle("Home")
                .postActions(model, world: world)
                .navigationDestination(item: $author) { person in
                    PersonView(world: world, session: session, person: person)
                }
                .navigationDestination(for: CatRoute.self) { route in
                    CatView(world: world, session: session, catId: route.id)
                }
                .navigationDestination(for: GalleryRoute.self) { _ in
                    CatsView(world: world, session: session, embedded: true)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Cats", systemImage: "square.grid.2x2.fill") {
                            world.trail.mark("feed: gallery")
                            path.append(GalleryRoute())
                        }
                        .accessibilityIdentifier("feed.gallery")
                    }
                }
        }
        .task {
            await model.open()
        }
        // While Home is open, and when it is opened again: a tab out of
        // sight may not hear the change.
        .onChange(of: outbox.postsSent) { _, sent in
            Task { await model.catchUp(sent) }
        }
        .onAppear {
            Task {
                await model.catchUp(outbox.postsSent)
                await model.catchUpUnblocks()
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView("Loading…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let why):
            ContentUnavailableView {
                Label("The feed could not be read", systemImage: "wifi.exclamationmark")
            } description: {
                Text(why)
            } actions: {
                Button("Try again") {
                    Task { await model.refresh() }
                }
                .buttonStyle(.glassProminent)
            }
        case .loaded:
            if model.cards.isEmpty {
                ContentUnavailableView(
                    "No posts yet",
                    systemImage: "cat",
                    description: Text("When someone posts a cat they met, it shows here.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 28) {
                        ForEach(model.cards) { card in
                            switch card {
                            case .post(let post):
                                PostCard(post: post, world: world, model: model) { person in
                                    world.trail.mark("feed: opened an author")
                                    author = person
                                }
                            case .vote(let vote):
                                VoteCard(vote: vote, world: world, model: model)
                            }
                        }
                        if model.hasMore {
                            ProgressView()
                                .padding()
                                .task {
                                    await model.more()
                                }
                        }
                    }
                    .padding(.vertical)
                }
                .refreshable {
                    await model.refresh()
                }
            }
        }
    }
}

/// What a post's card can ask for, wherever its cards are drawn (Home, a
/// cat's page): the confirmation before a delete, the report sheet, and
/// the words when something the person did failed.
struct PostActions: ViewModifier {
    @ObservedObject var model: FeedModel
    let world: World

    func body(content: Content) -> some View {
        content
            .alert("That did not work", isPresented: noteShown) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.note ?? "")
            }
            // The system's confirmation before a post goes for everyone.
            .alert("Delete this post?", isPresented: deleteAsked, presenting: model.toDelete) { post in
                Button("Delete", role: .destructive) {
                    Task { await model.delete(post) }
                }
                .accessibilityIdentifier("post.delete.confirm")
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("It disappears from the feed for everyone. The photos stay with the cat's records.")
            }
            .sheet(item: $model.reporting) { post in
                ReportView(post: post, world: world)
            }
            // Someone blocked, from a friend's menu or their page: their
            // posts leave the list already on screen (`keptApart` in the
            // web app's feed).
            .onReceive(NotificationCenter.default.publisher(for: People.changed)) { note in
                if let change = People.read(note), change.kind == .blocked {
                    model.keepApart(change.userId)
                }
                // Someone unblocked, from Blocked people: the list is read
                // again, and the server puts their posts back.
                if let change = People.read(note), change.kind == .unblocked {
                    Task { await model.catchUpUnblocks() }
                }
            }
    }

    private var noteShown: Binding<Bool> {
        Binding(get: { model.note != nil }, set: { shown in
            if !shown {
                model.note = nil
            }
        })
    }

    private var deleteAsked: Binding<Bool> {
        Binding(get: { model.toDelete != nil }, set: { shown in
            if !shown {
                model.toDelete = nil
            }
        })
    }
}

extension View {
    func postActions(_ model: FeedModel, world: World) -> some View {
        modifier(PostActions(model: model, world: world))
    }
}

/// A list of posts read a page at a time, with what a card can do to
/// them: Home's feed, or one cat's posts on its page.
@MainActor
final class FeedModel: ObservableObject {
    enum Phase {
        case loading
        case loaded
        case failed(String)
    }

    /// Which posts: the feed's, one cat's (`GET /cats/{catId}/posts`), the
    /// member's own (`GET /me/posts`, with each one's state), or one
    /// person's (`GET /users/{userId}/posts`).
    enum Source {
        case feed
        case cat(String)
        case mine
        case person(String)
    }

    /// In the server's order: posts, and on the feed friends' votes on a
    /// cat's name.
    @Published private(set) var cards: [FeedCard] = []
    @Published private(set) var phase: Phase = .loading
    @Published private(set) var hasMore = false
    /// Something the person did that failed, in words for them.
    @Published var note: String?
    /// The member's own post they asked to delete, while the confirmation is up.
    @Published var toDelete: Post?
    /// Someone else's post being reported, while its sheet is up.
    @Published var reporting: Post?
    /// The vote cards whose vote is on its way: their names wait for it.
    @Published private(set) var voting: Set<String> = []

    private let world: World
    /// Whose terms come first (`Session.termsFirst`).
    private let session: Session
    private let source: Source
    private var cursor: String?
    private var opened = false
    private var reading = false
    /// The outbox's count of posts sent when the feed was last caught up.
    private var postsRead = 0
    /// `People.unblocks` when this list was last read.
    private var unblocksRead = People.unblocks

    init(world: World, session: Session, source: Source = .feed) {
        self.world = world
        self.session = session
        self.source = source
    }

    /// The posts among the cards, in their order.
    var posts: [Post] {
        cards.compactMap(\.post)
    }

    private func place(of postId: String) -> Int? {
        cards.firstIndex { $0.post?.id == postId }
    }

    /// Changes the post on its card, if it is still there.
    private func change(_ postId: String, _ edit: (inout Post) -> Void) {
        guard let at = place(of: postId), case .post(var post) = cards[at] else { return }
        edit(&post)
        cards[at] = .post(post)
    }

    /// What the trail says a page held: "3 posts", and the vote cards when
    /// there are any, never whose or which cat.
    private static func counted(_ page: FeedPage, _ more: Bool) -> String {
        let votes = page.cards.count - page.posts.count
        var words = more ? "\(page.posts.count) more" : "\(page.posts.count) posts"
        if votes > 0 {
            words += votes == 1 ? ", 1 vote card" : ", \(votes) vote cards"
        }
        return words
    }

    /// What the trail calls this list: "feed" or "cat", never which cat.
    private var kind: String {
        switch source {
        case .feed: "feed"
        case .cat: "cat"
        case .mine: "my posts"
        case .person: "person"
        }
    }

    private func read(_ cursor: String?) async throws -> FeedPage {
        switch source {
        case .feed:
            try await world.backend.feed(cursor: cursor)
        case .cat(let id):
            try await world.backend.catPosts(id: id, cursor: cursor)
        case .mine:
            try await world.backend.myPosts()
        case .person(let id):
            try await world.backend.personPosts(userId: id, cursor: cursor)
        }
    }

    /// The first read. Coming back to the tab reads nothing again: pulling
    /// down does.
    func open() async {
        guard !opened else { return }
        opened = true
        await refresh()
    }

    func refresh() async {
        guard !reading else { return }
        reading = true
        defer { reading = false }
        // A read from here on has every unblock so far in it.
        unblocksRead = People.unblocks
        do {
            let page = try await read(nil)
            cards = page.cards
            cursor = page.cursor
            hasMore = page.cursor != nil
            phase = .loaded
            world.trail.mark("\(kind): \(FeedModel.counted(page, false))")
        } catch {
            // A sign-in that ended is the session's to say: the sign-in
            // screen is on its way up.
            if FeedModel.signInEnded(error) { return }
            let why = (error as? ApiError)?.message ?? "Try again."
            if cards.isEmpty {
                phase = .failed(why)
            } else {
                // What is on screen stays; the pull says it failed.
                note = why
            }
        }
    }

    /// Reads the feed again if a post was made since it was last read.
    func catchUp(_ postsSent: Int) async {
        // A read under way may have begun before the post: the next
        // change or the next look at Home catches up.
        guard postsSent != postsRead, !reading else { return }
        postsRead = postsSent
        await refresh()
    }

    /// Reads the list again if someone was unblocked since it was last
    /// read: their posts are back on the server's side.
    func catchUpUnblocks() async {
        guard People.unblocks != unblocksRead, opened, !reading else { return }
        await refresh()
    }

    func more() async {
        guard !reading, let from = cursor else { return }
        reading = true
        defer { reading = false }
        do {
            let page = try await read(from)
            let known = Set(cards.map(\.id))
            cards += page.cards.filter { !known.contains($0.id) }
            cursor = page.cursor
            hasMore = page.cursor != nil
            world.trail.mark("\(kind): \(FeedModel.counted(page, true))")
        } catch {
            // The spinner at the end goes; pulling down reads again.
            hasMore = false
        }
    }

    /// Counts at once, then asks the server; a refusal puts it back and
    /// says why. A like is a write: the terms come first, and a "no" sends
    /// nothing and counts nothing. Taking a like back writes nothing for
    /// others, and the API asks no terms for it.
    func toggleLike(_ post: Post, termsChanged: Bool = false) async {
        guard let before = posts.first(where: { $0.id == post.id }) else { return }
        let on = !before.liked
        if on || termsChanged {
            do {
                guard try await session.termsFirst(changed: termsChanged) else { return }
            } catch {
                if FeedModel.signInEnded(error) { return }
                note = (error as? ApiError)?.message ?? "Try again."
                return
            }
        }
        // The dialog may have been up a while: the post as it is now.
        guard posts.first(where: { $0.id == post.id })?.liked == before.liked else { return }
        change(post.id) {
            $0.liked = on
            $0.likes = max(0, before.likes + (on ? 1 : -1))
        }
        do {
            let count = try await world.backend.like(postId: post.id, on: on)
            change(post.id) { $0.likes = count }
        } catch {
            change(post.id) {
                $0.liked = before.liked
                $0.likes = before.likes
            }
            world.trail.mark("\(kind): a like failed")
            if FeedModel.signInEnded(error) { return }
            if (error as? ApiError)?.code == "terms_required" && !termsChanged {
                // The terms changed since the account was read: ask once
                // more instead of showing the server's word.
                await toggleLike(before, termsChanged: true)
                return
            }
            note = (error as? ApiError)?.message ?? "Try again."
        }
    }

    /// Leaves the feed at once, then asks the server; a refusal puts the
    /// card back where it was and says why.
    func delete(_ post: Post) async {
        toDelete = nil
        guard let index = place(of: post.id) else { return }
        let card = cards.remove(at: index)
        do {
            try await world.backend.deletePost(postId: post.id)
            world.trail.mark("post: deleted")
        } catch {
            if !cards.contains(where: { $0.id == card.id }) {
                cards.insert(card, at: min(index, cards.count))
            }
            world.trail.mark("post: delete failed (\((error as? ApiError)?.status ?? 0))")
            if FeedModel.signInEnded(error) { return }
            note = (error as? ApiError)?.message ?? "Try again."
        }
    }

    /// A person blocked: their posts leave this list at once. The server
    /// leaves them out of every list read after.
    func keepApart(_ userId: String) {
        cards.removeAll { $0.post?.author.userId == userId }
    }

    /// A tap on a name on a vote card: the member's vote moves to it, or,
    /// on their own choice, is taken back, through the cat page's own code
    /// (`PollModel`): the terms first, the same refusals in the same
    /// words. The card is drawn again from the server's answer, keeping
    /// which friends chose what; a vote that fails changes nothing on
    /// screen and says why. The trail says what happened, never which cat
    /// or which name.
    func choose(_ vote: NameVote, _ option: Poll.Option) async {
        guard !voting.contains(vote.id) else { return }
        voting.insert(vote.id)
        defer { voting.remove(vote.id) }
        let taking = option.mine
        let poll = PollModel(world: world, session: session, catId: vote.catId)
        let went = await poll.choose(option)
        guard went, let answer = poll.poll else {
            if let why = poll.note {
                world.trail.mark("\(kind): a vote failed")
                note = why
            }
            return
        }
        world.trail.mark(taking ? "\(kind): vote taken back" : "\(kind): voted")
        guard let at = cards.firstIndex(where: { $0.id == FeedCard.vote(vote).id }), case .vote(var now) = cards[at] else { return }
        now.poll = answer
        now.catName = answer.name
        cards[at] = .vote(now)
    }

    /// The sign-in is over: the server refused the token, or the account
    /// is being deleted (`gone`, 403). The session puts the sign-in screen
    /// up and says which; a screen says nothing of its own over it.
    static func signInEnded(_ error: Error) -> Bool {
        guard let refusal = error as? ApiError else { return false }
        return refusal.status == 401 || Session.isGone(refusal)
    }
}

/// One post: who, the photos, the like, which cat, the words; and its
/// menu: Delete on the member's own, Report on anyone else's. Its author,
/// photo and name, opens their page where the list says so (`openAuthor`
/// in web/social/feed.js); one's own opens one's own page, as there.
struct PostCard: View {
    let post: Post
    let world: World
    let like: () -> Void
    let delete: () -> Void
    let report: () -> Void
    /// Nil where the author's page is the one open, or is not a page to go
    /// to: a person's page, My posts.
    let openAuthor: ((Person) -> Void)?

    /// A card whose like, delete and report go to the list it is in
    /// (`FeedModel`), with `postActions` on a view around it.
    init(post: Post, world: World, model: FeedModel, openAuthor: ((Person) -> Void)? = nil) {
        self.post = post
        self.world = world
        like = { Task { await model.toggleLike(post) } }
        delete = { model.toDelete = post }
        report = { model.reporting = post }
        self.openAuthor = openAuthor
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                author
                Spacer()
                menu
            }
            .padding(.horizontal)

            pictures

            HStack(spacing: 12) {
                Button(action: like) {
                    Label("\(post.likes)", systemImage: post.liked ? "heart.fill" : "heart")
                }
                .buttonStyle(.glass)
                .tint(post.liked ? Color.red : nil)
                .accessibilityIdentifier("like.\(post.id)")
                // The count is in the label, so a test (and VoiceOver) can read it.
                .accessibilityLabel("Like, \(post.likes)")
                .accessibilityValue(post.liked ? "liked" : "not liked")

                if let cat = post.catName {
                    Label(cat, systemImage: "cat")
                        .font(.subheadline.weight(.medium))
                }
                Spacer()
                // Its author's alone: why others do not see it (yet).
                if let words = post.stateWords {
                    Label(words, systemImage: post.state == "hidden" ? "eye.slash" : "clock")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        // One element, read as its words: a Label's
                        // identifier otherwise lands on the symbol too,
                        // which answers "Clock" (2026-11-27).
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(words)
                        .accessibilityIdentifier("post.state.\(post.id)")
                }
            }
            .padding(.horizontal)

            if !post.text.isEmpty {
                Text(post.text)
                    .padding(.horizontal)
            }
        }
    }

    /// The photo, the name, and "@name · when". Where there is a page to
    /// open, the photo and the name are each a button to it, as on the web
    /// (`post-author` and `post-name`); "@name · when" stays text.
    private var author: some View {
        HStack(spacing: 10) {
            if let openAuthor {
                Button {
                    openAuthor(post.author)
                } label: {
                    AvatarView(person: post.author, photos: world.photos)
                }
                .buttonStyle(.plain)
                // `post.openAuthor` in web/i18n/en.json.
                .accessibilityLabel("Open \(post.author.shownName)'s page")
                .accessibilityIdentifier("author.\(post.id)")
            } else {
                AvatarView(person: post.author, photos: world.photos)
            }
            VStack(alignment: .leading, spacing: 1) {
                if let openAuthor {
                    Button {
                        openAuthor(post.author)
                    } label: {
                        name
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("author.name.\(post.id)")
                } else {
                    name
                }
                when
            }
        }
    }

    /// "@name · when", then the area it was met in, when the post has one
    /// this app knows: the system's pin and the place's name, as the web
    /// card's `post-place`. Text, not a button: there is no map here yet.
    /// One element to VoiceOver, read as one phrase (`spoken`).
    private var when: some View {
        HStack(spacing: 6) {
            Text(under)
                .layoutPriority(1)
            if let area = post.area {
                Label(area, systemImage: "mappin.and.ellipse")
                    .labelStyle(PlaceLabelStyle())
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(under: under, area: post.area))
        .accessibilityIdentifier("post.when.\(post.id)")
    }

    /// What VoiceOver reads for the line under the name: "@name · 2 hr.
    /// ago, at Aranne Library", or without the place when there is none.
    static func spoken(under: String, area: String?) -> String {
        guard let area else { return under }
        return under.isEmpty ? "At \(area)" : "\(under), at \(area)"
    }

    private var name: some View {
        Text(post.author.displayName)
            .font(.subheadline.weight(.semibold))
    }

    /// The system's menu on an ellipsis.
    private var menu: some View {
        Menu {
            if post.mine {
                Button("Delete post", systemImage: "trash", role: .destructive, action: delete)
                    .accessibilityIdentifier("post.delete")
            } else {
                Button("Report", systemImage: "flag", action: report)
                    .accessibilityIdentifier("post.report")
            }
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .foregroundStyle(.secondary)
        .accessibilityLabel("More")
        .accessibilityIdentifier("menu.\(post.id)")
    }

    /// "@name · 2 hr. ago", with whichever of the two there is.
    private var under: String {
        var parts: [String] = []
        if let username = post.author.username {
            parts.append("@\(username)")
        }
        if let at = post.createdAt {
            parts.append(Self.age(of: at, now: world.now()))
        }
        return parts.joined(separator: " · ")
    }

    /// How old a post is, as the web app says it (`ago` in
    /// web/social/i18n.js): under a minute either way is "Just now". A
    /// post made a moment ago carries the server's clock, which can be a
    /// second ahead of the phone's, and read "in 0s" (2026-11-26).
    static func age(of at: Date, now: Date) -> String {
        if abs(at.timeIntervalSince(now)) < 60 {
            return "Just now"
        }
        let ago = RelativeDateTimeFormatter()
        ago.unitsStyle = .abbreviated
        return ago.localizedString(for: at, relativeTo: now)
    }

    /// The photos, square, one at a time; more than one can be swiped.
    @ViewBuilder private var pictures: some View {
        if post.photos.isEmpty {
            EmptyView()
        } else {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if post.photos.count == 1 {
                        PhotoView(url: post.photos[0].medium ?? post.photos[0].thumb, photos: world.photos)
                    } else {
                        TabView {
                            ForEach(post.photos) { photo in
                                PhotoView(url: photo.medium ?? photo.thumb, photos: world.photos)
                            }
                        }
                        .tabViewStyle(.page)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .padding(.horizontal)
        }
    }
}

/// A place on a post's card: the pin close to its name.
private struct PlaceLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) {
            configuration.icon
            configuration.title
        }
    }
}

/// The cats' gallery on Home's stack.
struct GalleryRoute: Hashable {}
