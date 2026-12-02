import SwiftUI

/// A cat's page (`docs/ui-v4-spec.md`, §7; Figma `50:345`), pushed on the
/// stack it is opened from, the tab bar under it (`GET /cats/{catId}`):
/// the cat's cover across the top under the bar's glass circles (back,
/// and the map on this cat), its name, and two glass pills, its likes and
/// its GPA (shown, opening nothing yet: grading is #234); **About**, its
/// bio with two numbers, Posts and Last seen; when it was last fed and "I
/// fed this cat" (`FeedingView.swift`, the app's own, with the `feeding`
/// flag on); the name poll (`NamePoll.swift`); and **Met by**, the people
/// whose posts met it (`GET /cats/{catId}/posts`), each with their photo,
/// name, time and the post's picture, and "See all", the cat's posts on
/// the feed's own card, like and menu and all. What the server leaves
/// out is left out here, never a zero in its place.
struct CatView: View {
    let world: World
    let session: Session
    let catId: String
    /// False on a page opened from the map, which is in the stack already.
    let showsMap: Bool
    /// The map, open on this cat.
    @State private var map: MapRoute?
    /// The person whose page is open, from "Met by".
    @State private var author: Person?
    /// "See all": the cat's posts.
    @State private var allPosts = false
    /// The cat the feeding sheet is up for.
    @State private var feeding: Cat?
    /// "Thanks! …", once a feeding from this page went.
    @State private var thanks: String?
    @State private var phase: Phase = .loading
    @StateObject private var posts: FeedModel
    @StateObject private var poll: PollModel

    enum Phase {
        case loading
        case loaded(CatDetail)
        case failed(String)
    }

    init(world: World, session: Session, catId: String, showsMap: Bool = true) {
        self.world = world
        self.session = session
        self.catId = catId
        self.showsMap = showsMap
        _posts = StateObject(wrappedValue: FeedModel(world: world, session: session, source: .cat(catId)))
        _poll = StateObject(wrappedValue: PollModel(world: world, session: session, catId: catId))
    }

    var body: some View {
        content
            // The bar's name, for VoiceOver and the page above; the name
            // is drawn on the photo, so the bar's middle is left empty.
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .navigationDestination(item: $author) { person in
                PersonView(world: world, session: session, person: person)
            }
            .navigationDestination(item: $map) { route in
                MapView(world: world, session: session, catId: route.catId)
            }
            .navigationDestination(isPresented: $allPosts) {
                CatPostsView(world: world, session: session, posts: posts, name: title)
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Color.clear
                        .frame(width: 1, height: 1)
                        .accessibilityHidden(true)
                }
                if showsMap, case .loaded(let detail) = phase {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(MapWords.showOnMap, systemImage: "map") {
                            map = MapRoute(catId: detail.cat.id)
                        }
                        .accessibilityIdentifier("cat.map")
                    }
                }
            }
            .sheet(item: $feeding) { cat in
                FeedingSheet(world: world, session: session, cat: cat, name: title) { at in
                    fed(at)
                }
            }
            .task {
                if case .loading = phase {
                    world.trail.mark("cats: opened a cat")
                    await load()
                }
            }
            .task {
                await posts.open()
            }
            .task {
                if poll.poll == nil {
                    await poll.read()
                }
            }
    }

    private var title: String {
        if case .loaded(let detail) = phase {
            return CatHero.name(detail.cat, poll: poll.poll)
        }
        return ""
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .loading:
            ProgressView("Loading…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let why):
            ContentUnavailableView {
                Label("This cat could not be read", systemImage: "wifi.exclamationmark")
            } description: {
                Text(why)
            } actions: {
                Button("Try again") {
                    Task { await load() }
                }
                .buttonStyle(.glassProminent)
                .accessibilityIdentifier("cat.retry")
            }
        case .loaded(let detail):
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    CatHero(detail: detail, poll: poll.poll, photos: world.photos)
                    CatAbout(detail: detail, now: world.now())
                        .padding(.horizontal, 16)
                    FedCard(session: session, cat: detail.cat, now: world.now(), thanks: thanks) {
                        thanks = nil
                        feeding = detail.cat
                    }
                    .padding(.horizontal, 16)
                    NamePollSection(model: poll)
                    metBy
                }
                .padding(.bottom, 24)
            }
            // The cover runs under the bar, to the top of the screen.
            .ignoresSafeArea(edges: .top)
            .scrollMovesTabBar()
            .refreshable {
                await load()
                await poll.read()
                await posts.refresh()
            }
        }
    }

    /// The people whose posts met the cat, newest first, one row each:
    /// their photo, their name, how long ago, and the post's picture. A
    /// row opens the person's page; "See all", the posts themselves.
    @ViewBuilder private var metBy: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Met by")
                    .font(.headline)
                Spacer()
                if !posts.posts.isEmpty {
                    Button("See all") {
                        world.trail.mark("cat: all posts")
                        allPosts = true
                    }
                    .font(.subheadline)
                    .accessibilityIdentifier("cat.see-all")
                }
            }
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
                    .controlSize(.large)
                }
            case .loaded:
                if posts.posts.isEmpty {
                    Text("Nobody has posted this cat yet.")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("cat.no-posts")
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(CatView.meetings(posts.posts).enumerated()), id: \.element.id) { index, post in
                            if index > 0 {
                                Divider()
                                    .padding(.leading, 52)
                            }
                            MetByRow(post: post, now: world.now(), photos: world.photos) {
                                world.trail.mark("cat: opened an author")
                                author = post.author
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 24))
        .padding(.horizontal, 16)
    }

    /// One post a person, their newest, at most three: "Met by" is who,
    /// and "See all" is every post.
    static func meetings(_ posts: [Post]) -> [Post] {
        var seen = Set<String>()
        var shown: [Post] = []
        for post in posts where !seen.contains(post.author.userId) {
            seen.insert(post.author.userId)
            shown.append(post)
            if shown.count == 3 {
                break
            }
        }
        return shown
    }

    /// The feeding went: the card shows the cat's new "last fed", and the
    /// page thanks the member, as the web app's toast does.
    private func fed(_ at: Date) {
        guard case .loaded(let detail) = phase else { return }
        var cat = detail.cat
        cat.lastFedAt = at
        phase = .loaded(CatDetail(cat: cat, bio: detail.bio, met: detail.met, photos: detail.photos))
        thanks = FeedingWords.done(title)
    }

    private func load() async {
        do {
            phase = .loaded(try await world.backend.cat(id: catId))
        } catch {
            // A sign-in that ended is the session's to say.
            if FeedModel.signInEnded(error) { return }
            let why = (error as? ApiError)?.message ?? "Try again."
            // A page on screen stays when a pull fails.
            if case .loaded = phase { return }
            phase = .failed(why)
        }
    }
}

/// Where a cat's page opens the map: on this cat.
struct MapRoute: Hashable {
    let catId: String
}

/// The top of the page: the cat's cover across the screen's width, fading
/// into the page, its name over it, and the two glass pills. The photo is
/// an overlay on a colour of the page's width: a photo scaled to fill on
/// its own is as wide as it is scaled (#233).
private struct CatHero: View {
    let detail: CatDetail
    let poll: Poll?
    let photos: Photos

    private var cat: Cat { detail.cat }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color(.secondarySystemBackground)
                .frame(maxWidth: .infinity)
                .frame(height: 440)
                .overlay {
                    // The small cover first, often read already from
                    // the gallery, and the larger one over it.
                    if let cover {
                        PhotoView(url: cover, photos: photos, preview: cat.cover)
                    }
                }
                .clipped()
                .overlay {
                    LinearGradient(colors: [.clear, .clear, Color(.systemBackground)], startPoint: .top, endPoint: .bottom)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Photo")
                .accessibilityIdentifier("cat.hero")
            VStack(alignment: .leading, spacing: 12) {
                Text(CatHero.name(cat, poll: poll))
                    .font(.largeTitle.bold())
                    .accessibilityIdentifier("cat.name")
                if cat.likes != nil || cat.gpa != nil {
                    HStack(spacing: 10) {
                        if let likes = cat.likes {
                            CatPill(symbol: "heart.fill", color: .red, words: "\(likes)", said: likes == 1 ? "1 like" : "\(likes) likes")
                                .accessibilityIdentifier("cat.likes")
                        }
                        if let gpa = cat.gpa {
                            let grade = String(format: "GPA %.1f", gpa)
                            CatPill(symbol: "graduationcap.fill", color: .orange, words: grade, said: grade)
                                .accessibilityIdentifier("cat.gpa")
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    /// The cover, else the newest photo; nil: the colour alone.
    private var cover: URL? {
        cat.coverMedium ?? cat.cover ?? detail.photos.first.flatMap { $0.medium ?? $0.thumb }
    }

    /// The name the cat goes by: the poll's, once read, which counts the
    /// vote just cast (as the web app's `cat.js`).
    static func name(_ cat: Cat, poll: Poll?) -> String {
        guard let poll, poll.nameSource != nil else { return cat.shownName }
        return poll.name ?? Cat.noName
    }
}

/// A pill of regular glass: a symbol in its colour and a number.
private struct CatPill: View {
    let symbol: String
    let color: Color
    let words: String
    /// What VoiceOver says.
    let said: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .foregroundStyle(color)
            Text(words)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(said)
    }
}

/// **About**: the bio, and two numbers, Posts and Last seen. Each is
/// shown only if the server sent it; no card at all when none was.
private struct CatAbout: View {
    let detail: CatDetail
    let now: Date

    private var cat: Cat { detail.cat }

    var body: some View {
        if detail.bio != nil || cat.posts != nil || cat.lastSeenAt != nil {
            VStack(alignment: .leading, spacing: 14) {
                Text("About")
                    .font(.headline)
                if let bio = detail.bio {
                    Text(bio)
                        .accessibilityIdentifier("cat.bio")
                }
                if cat.posts != nil || cat.lastSeenAt != nil {
                    HStack(spacing: 0) {
                        if let posts = cat.posts {
                            figure(value: "\(posts)", label: posts == 1 ? "Post" : "Posts")
                                .accessibilityIdentifier("cat.number.posts")
                        }
                        if cat.posts != nil, cat.lastSeenAt != nil {
                            Divider()
                                .frame(height: 36)
                        }
                        if let seen = cat.lastSeenAt {
                            figure(value: PostCard.age(of: seen, now: now), label: "Last seen")
                                .accessibilityIdentifier("cat.number.last-seen")
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 24))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("cat.about")
        }
    }

    /// A number over its name, one element for VoiceOver.
    private func figure(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title3.bold())
                .monospacedDigit()
            Text(label)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(value)")
    }
}

/// One person in "Met by": their photo, their name, how long ago, and
/// the post's first picture. A tap opens their page.
private struct MetByRow: View {
    let post: Post
    let now: Date
    let photos: Photos
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                AvatarView(person: post.author, photos: photos, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(post.author.shownName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let at = post.createdAt {
                        Text(PostCard.age(of: at, now: now))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if let picture = post.photos.first {
                    PhotoView(url: picture.thumb ?? picture.medium, photos: photos)
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("cat.met-by.\(post.id)")
    }

    private var label: String {
        guard let at = post.createdAt else { return post.author.shownName }
        return "\(post.author.shownName), \(PostCard.age(of: at, now: now))"
    }
}

/// "See all": the cat's posts, newest first, on the feed's own card, like
/// and menu and all, the same list the page read (`FeedModel`), so a like
/// here is the page's too. An author opens their page.
struct CatPostsView: View {
    let world: World
    let session: Session
    @ObservedObject var posts: FeedModel
    let name: String
    /// The person whose page is open, from a post's author.
    @State private var author: Person?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 28) {
                ForEach(posts.posts) { post in
                    PostCard(post: post, world: world, model: posts) { person in
                        world.trail.mark("cat: opened an author")
                        author = person
                    }
                }
                if posts.hasMore {
                    ProgressView()
                        .padding()
                        .task {
                            await posts.more()
                        }
                }
            }
            .padding(.vertical)
        }
        .overlay {
            if posts.posts.isEmpty {
                ContentUnavailableView("Nobody has posted this cat yet.", systemImage: "pawprint")
            }
        }
        .refreshable {
            await posts.refresh()
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .postActions(posts, world: world)
        .navigationDestination(item: $author) { person in
            PersonView(world: world, session: session, person: person)
        }
    }
}
