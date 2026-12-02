import SwiftUI

/// Feed (docs/ui-v4-spec.md, §4, §5): no title, a pinned row of glass
/// (the gallery, "Search", "+"), and under it two tabs, Feed and Help
/// needed. Feed is the posts and friends' votes on a cat's name, newest
/// first, in the server's order, a page at a time; Help needed the open
/// cases (`HelpModel`). A post's author opens their page, its cat and a
/// vote card's cat the cat's page, a case its page, all on Feed's stack.
/// Scrolling down folds the row: the search pill becomes a magnifier
/// joined to "+", and the tabs fade up.
struct FeedView: View {
    let world: World
    let session: Session
    let me: Me
    /// Opens Scan over the tabs; `true` in its case mode.
    let scan: (Bool) -> Void
    @StateObject private var model: FeedModel
    @StateObject private var help: HelpModel
    /// The person whose page is open, from a post's author.
    @State private var author: Person?
    /// Feed's stack, by value: the cats' gallery (the leading circle, the
    /// design's `square.grid.2x2.fill`), the cats opened from it, from a
    /// post or from a vote card, a case, and "Report missing". A page
    /// pushed by `isPresented` stays above every page pushed by value, so
    /// a cat opened from a gallery pushed that way went under it (the
    /// walk, 2026-12-01).
    @State private var path = NavigationPath()
    /// A post made in Scan a cat reaches the server: the feed reads itself
    /// again, so the member finds it first when they come Home.
    @ObservedObject private var outbox: Outbox
    /// Feed or Help needed.
    @State private var tab: FeedTab = .feed
    /// What the search pill filters by, on the phone.
    @State private var search = ""
    @FocusState private var searching: Bool
    /// The row folded by scrolling down.
    @State private var folded = false
    @State private var fold = BarFold()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var glass
    @Namespace private var underline

    enum FeedTab: String {
        case feed
        case help
    }

    init(world: World, session: Session, me: Me, scan: @escaping (Bool) -> Void) {
        self.world = world
        self.session = session
        self.me = me
        self.scan = scan
        _model = StateObject(wrappedValue: FeedModel(world: world, session: session))
        _help = StateObject(wrappedValue: HelpModel(world: world))
        _outbox = ObservedObject(wrappedValue: world.outbox)
    }

    var body: some View {
        NavigationStack(path: $path) {
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .top, spacing: 0) {
                    header
                }
                .toolbar(.hidden, for: .navigationBar)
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
                .navigationDestination(for: CaseRoute.self) { route in
                    CaseView(world: world, session: session, caseId: route.id)
                }
                .navigationDestination(for: MissingRoute.self) { _ in
                    ReportMissingView()
                }
        }
        .task {
            await model.open()
        }
        // The red dot after "Help needed" needs the cases from the start.
        .task {
            await help.open(me)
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
        // Back from a case's page to Help needed: the list as the server
        // has it now (someone going, a case closed or deleted there).
        .onChange(of: path.count) { before, now in
            if now < before && now == 0 && tab == .help {
                Task { await help.refresh(me) }
            }
        }
        .alert(CasesWords.notChanged, isPresented: helpSaid) {
            Button(CasesWords.ok, role: .cancel) {}
        } message: {
            Text(help.said ?? "")
        }
    }

    /// An "I can help" refused on a card, said in an alert.
    private var helpSaid: Binding<Bool> {
        Binding(get: { help.said != nil }, set: { shown in
            if !shown {
                help.said = nil
            }
        })
    }

    /// The design's spring, or a short cross-fade with Reduce Motion.
    private var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.86)
    }

    /// Whether Help needed is there at all: for every member while the
    /// account has cases (`cases.open`).
    private var helpShown: Bool {
        HelpModel.reads(me)
    }

    @ViewBuilder private var page: some View {
        switch tab {
        case .feed:
            content
        case .help:
            helpContent
        }
    }

    // MARK: The top bar

    /// The row and the tabs under it: solid at rest; folded, the row alone
    /// floats over the posts, which go soft under it.
    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            row
            tabs
                .opacity(folded ? 0 : 1)
                .offset(y: folded && !reduceMotion ? -20 : 0)
                .allowsHitTesting(!folded)
                .accessibilityHidden(folded)
        }
        .padding(.horizontal)
        .padding(.top, 4)
        .background {
            Color(.systemBackground)
                .opacity(folded ? 0 : 1)
                .ignoresSafeArea(edges: .top)
        }
    }

    /// Leading the gallery, in the middle the search pill, trailing "+".
    /// Folded, the pill is a magnifier joined to "+" in one piece of glass.
    private var row: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    world.trail.mark("feed: gallery")
                    path.append(GalleryRoute())
                } label: {
                    glyph("square.grid.2x2.fill")
                }
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("Cats")
                .accessibilityIdentifier("feed.gallery")

                if folded {
                    Spacer(minLength: 0)
                    Button {
                        withAnimation(motion) {
                            folded = false
                        }
                        searching = true
                    } label: {
                        glyph("magnifyingglass")
                    }
                    // A capsule, not a circle: a union is drawn in its
                    // pieces' shape over both, and a circle there is one
                    // empty circle between the two glyphs.
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .glassEffectID("search", in: glass)
                    .glassEffectUnion(id: "tools", namespace: glass)
                    .accessibilityLabel(HelpWords.search)
                    .accessibilityIdentifier("feed.search.open")
                    newButton
                        .glassEffectID("new", in: glass)
                        .glassEffectUnion(id: "tools", namespace: glass)
                } else {
                    searchPill
                        .glassEffectID("search", in: glass)
                    newButton
                        .glassEffectID("new", in: glass)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chrome.top")
    }

    /// "Search": filters the cards on screen by cat and words, on the phone.
    private var searchPill: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(HelpWords.search, text: $search)
                .focused($searching)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("feed.search")
            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(HelpWords.clear)
                .accessibilityIdentifier("feed.search.clear")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, search.isEmpty ? 14 : 6)
        .frame(maxWidth: .infinity, minHeight: 44)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    /// "+": on Feed a new post, which starts with the camera until the
    /// composer is reached from here; on Help needed a menu, "Report
    /// emergency" (Scan in its case mode, while the member may open a
    /// case: `cases.member`, false when stopped for false reports)
    /// and "Report missing" (not designed yet). Its glass is a capsule,
    /// which at 44 pt is a circle, so that folded it joins the magnifier
    /// in one pill.
    @ViewBuilder private var newButton: some View {
        if tab == .help {
            Menu {
                if me.mayOpenCase {
                    Button(HelpWords.reportEmergency, systemImage: "cross.case.fill") {
                        scan(true)
                    }
                    .accessibilityIdentifier("feed.report-emergency")
                }
                Button(HelpWords.reportMissing, systemImage: "magnifyingglass") {
                    world.trail.mark("feed: report missing")
                    path.append(MissingRoute())
                }
                .accessibilityIdentifier("feed.report-missing")
            } label: {
                glyph("plus")
            }
            .glassEffect(.regular.interactive(), in: .capsule)
            .accessibilityLabel(HelpWords.newReport)
            .accessibilityIdentifier("feed.new")
        } else {
            Button {
                scan(false)
            } label: {
                glyph("plus")
            }
            .glassEffect(.regular.interactive(), in: .capsule)
            .accessibilityLabel(HelpWords.newPost)
            .accessibilityIdentifier("feed.new")
        }
    }

    /// A 44 pt circle's symbol.
    private func glyph(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.body.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
    }

    /// Feed · Help needed, leading; the chosen one primary with a line as
    /// wide as its word, which slides to the other; a red dot after Help
    /// needed while a case is open.
    private var tabs: some View {
        HStack(spacing: 20) {
            tabButton(.feed, HelpWords.feed, dot: false)
            if helpShown {
                tabButton(.help, HelpWords.helpNeeded, dot: help.anyOpen)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feed.switch")
    }

    private func tabButton(_ which: FeedTab, _ title: String, dot: Bool) -> some View {
        let chosen = tab == which
        return Button {
            choose(which)
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(chosen ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
                    .padding(.vertical, 8)
                    .overlay(alignment: .bottom) {
                        if chosen {
                            Capsule()
                                .fill(Color.primary)
                                .frame(height: 3)
                                .matchedGeometryEffect(id: "underline", in: underline)
                        }
                    }
                if dot {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 8, height: 8)
                        .accessibilityIdentifier("feed.help.dot")
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(dot ? HelpWords.casesOpen : title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("feed.tab.\(which.rawValue)")
    }

    private func choose(_ which: FeedTab) {
        guard which != tab else { return }
        world.trail.mark(which == .help ? "feed: help needed" : "feed: feed")
        withAnimation(motion) {
            tab = which
            folded = false
        }
        fold.reset()
        if which == .help {
            Task { await help.refresh(me) }
        }
    }

    /// Follows a page's scrolling: the row folds and opens with the
    /// design's spring, and nothing is drawn while it stays as it is.
    private func scrolled(to offset: CGFloat) {
        let next = fold.follow(offset, folded: folded)
        guard next != folded else { return }
        if next {
            searching = false
        }
        withAnimation(motion) {
            folded = next
        }
    }

    // MARK: Feed

    /// The first photos of the three posts after `card`, fetched to the
    /// phone (not drawn) so they are there when the feed reaches them.
    private func fetchAhead(after card: FeedCard) {
        let cards = found
        guard let at = cards.firstIndex(where: { $0.id == card.id }) else { return }
        let next = cards[(at + 1)...].prefix(3).compactMap { $0.post?.photos.first }
        world.photos.prefetch(next.compactMap { $0.medium ?? $0.thumb })
    }

    /// The cards the search leaves: a post by its cat or its words, a vote
    /// card by its cat or the name voted for.
    private var found: [FeedCard] {
        let wanted = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return model.cards }
        let has = { (text: String?) -> Bool in
            text?.range(of: wanted, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        return model.cards.filter { card in
            switch card {
            case .post(let post): has(post.catName) || has(post.text)
            case .vote(let vote): has(vote.catName) || has(vote.name)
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
            } else if found.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                ScrollView {
                    LazyVStack(spacing: 28) {
                        ForEach(found) { card in
                            Group {
                                switch card {
                                case .post(let post):
                                    PostCard(post: post, world: world, model: model) { person in
                                        world.trail.mark("feed: opened an author")
                                        author = person
                                    }
                                    .opensCat { catId in
                                        world.trail.mark("feed: opened a cat")
                                        path.append(CatRoute(id: catId))
                                    }
                                case .vote(let vote):
                                    VoteCard(vote: vote, world: world, model: model)
                                }
                            }
                            // The next posts' photos are fetched to the
                            // phone while this one is read.
                            .onAppear {
                                fetchAhead(after: card)
                            }
                        }
                        // More pages while the whole feed is shown: a
                        // search filters what is here.
                        if model.hasMore && search.isEmpty {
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
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top
                } action: { _, offset in
                    scrolled(to: offset)
                }
                // Up anywhere brings the tab bar back, as it does this row.
                .scrollMovesTabBar()
                .scrollEdgeEffectStyle(folded ? ScrollEdgeEffectStyle.soft : ScrollEdgeEffectStyle.hard, for: .top)
            }
        }
    }

    // MARK: Help needed

    @ViewBuilder private var helpContent: some View {
        switch help.phase {
        case .loading:
            ProgressView(CasesWords.loading)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("help.loading")
        case .failed:
            ContentUnavailableView {
                Label(CasesWords.casesFailed, systemImage: "wifi.exclamationmark")
            } actions: {
                Button(CasesWords.tryAgain) {
                    Task { await help.refresh(me) }
                }
                .buttonStyle(.glassProminent)
                .accessibilityIdentifier("help.retry")
            }
        case .loaded:
            let shown = help.cases.filter { HelpWords.matches($0, search) }
            if help.cases.isEmpty {
                ScrollView {
                    ContentUnavailableView {
                        Label(HelpWords.noneOpen, systemImage: "heart")
                    }
                    .accessibilityIdentifier("help.none")
                    .padding(.top, 60)
                }
                .refreshable {
                    await help.refresh(me)
                }
            } else if shown.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                ScrollView {
                    LazyVStack(spacing: 16) {
                        ForEach(shown) { open in
                            EmergencyCard(
                                shown: open,
                                world: world,
                                helping: help.helping == open.id,
                                help: {
                                    Task { await help.help(open, session: session) }
                                },
                                open: {
                                    world.trail.mark("help: opened a case")
                                    path.append(CaseRoute(id: open.id))
                                },
                                openCat: { catId in
                                    world.trail.mark("help: opened a cat")
                                    path.append(CatRoute(id: catId))
                                }
                            )
                        }
                    }
                    .padding()
                }
                .refreshable {
                    await help.refresh(me)
                }
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top
                } action: { _, offset in
                    scrolled(to: offset)
                }
                // Up anywhere brings the tab bar back, as it does this row.
                .scrollMovesTabBar()
                .scrollEdgeEffectStyle(folded ? ScrollEdgeEffectStyle.soft : ScrollEdgeEffectStyle.hard, for: .top)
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
            // A post deleted in another list (My posts, a cat's page, one's
            // own page) leaves this one too, at once. Feed never reads
            // itself again unasked, so it kept a post deleted elsewhere,
            // and the post looked undeleted (build 134, 2026-12-02).
            .onReceive(NotificationCenter.default.publisher(for: Posts.deleted)) { note in
                if let postId = Posts.read(note) {
                    model.forget(postId)
                }
            }
            // A list out of sight that did not hear it drops it when it
            // shows next.
            .onAppear {
                model.forgetDeleted()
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

/// The member's posts deleted this launch, told to every list of posts
/// (`People` does the same for a block). A list read again a moment after
/// a delete leaves the post out too, whatever the server's lists still
/// hold of it (`_posts_now` in src/app/handler.py).
enum Posts {
    static let deleted = Notification.Name("bgucats.posts.deleted")

    private(set) static var gone: Set<String> = []

    static func post(deleted postId: String) {
        gone.insert(postId)
        NotificationCenter.default.post(name: deleted, object: nil, userInfo: ["postId": postId])
    }

    static func read(_ note: Notification) -> String? {
        note.userInfo?["postId"] as? String
    }

    /// The cards without the posts deleted this launch.
    static func kept(_ cards: [FeedCard]) -> [FeedCard] {
        cards.filter { card in
            guard let post = card.post else { return true }
            return !gone.contains(post.id)
        }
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
            cards = Posts.kept(page.cards)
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
            cards += Posts.kept(page.cards).filter { !known.contains($0.id) }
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
    /// card back where it was and says why. The server is asked even when
    /// the list was read again while the question was up and the card is
    /// no longer in it: the member said delete. Once deleted, every other
    /// list drops it too (`Posts`).
    func delete(_ post: Post) async {
        toDelete = nil
        let index = place(of: post.id)
        let card = index.map { cards.remove(at: $0) }
        do {
            try await world.backend.deletePost(postId: post.id)
            world.trail.mark("post: deleted")
            Posts.post(deleted: post.id)
        } catch {
            if let card, let index, !cards.contains(where: { $0.id == card.id }) {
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

    /// A post deleted in another list leaves this one.
    func forget(_ postId: String) {
        cards.removeAll { $0.post?.id == postId }
    }

    /// Every post deleted this launch leaves this list: for a list that
    /// was out of sight when it was deleted.
    func forgetDeleted() {
        let kept = Posts.kept(cards)
        if kept.count != cards.count {
            cards = kept
        }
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

/// One post, as the design's encounter card (docs/ui-v4-spec.md, §5,
/// `26:248`): the author's photo, "{name} met {cat}" with the cat in
/// orange, the time alone (never a place: §1), the menu; the photos, 4:5
/// with the cat's name on a glass chip; the like; the words. The menu has
/// Delete on the member's own post, Report on anyone else's. Its author,
/// photo and name, opens their page where the list says so (`openAuthor`
/// in web/social/feed.js); one's own opens one's own page, as there. Its
/// cat opens the cat's page where the list says so (`opensCat`).
struct PostCard: View {
    let post: Post
    let world: World
    let like: () -> Void
    let delete: () -> Void
    let report: () -> Void
    /// Nil where the author's page is the one open, or is not a page to go
    /// to: a person's page, My posts.
    let openAuthor: ((Person) -> Void)?
    /// Nil where the cat's page is the one open, or is not on the stack.
    private var openCat: ((String) -> Void)?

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

    /// The same card, its cat's name a button to the cat's page.
    func opensCat(_ open: @escaping (String) -> Void) -> PostCard {
        var card = self
        card.openCat = open
        return card
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                author
                Spacer(minLength: 0)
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

    /// The photo, "{name} met {cat}", and when. Where there is a page to
    /// open, the photo and the name are each a button to it, as on the web
    /// (`post-author` and `post-name`); when stays text.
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
                HStack(spacing: 4) {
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
                    met
                }
                when
            }
        }
    }

    /// "met {cat}", the cat in orange: a button to its page where there is
    /// one to go to. A post that names no cat says only who.
    @ViewBuilder private var met: some View {
        if let cat = post.catName {
            Text("met")
                .font(.subheadline)
                .lineLimit(1)
                .layoutPriority(1)
            if let openCat, let catId = post.catId, !post.heldForNewCat {
                Button {
                    openCat(catId)
                } label: {
                    catName(cat)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(VoteWords.open(cat))
                .accessibilityIdentifier("post.cat.\(post.id)")
            } else {
                catName(cat)
            }
        }
    }

    private func catName(_ cat: String) -> some View {
        Text(cat)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.orange)
            .lineLimit(1)
    }

    /// The time alone: "2 hr. ago", "Just now". No place, ever (the
    /// design's §1): the area the server may send is not shown.
    private var when: some View {
        Text(under)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .accessibilityIdentifier("post.when.\(post.id)")
    }

    private var name: some View {
        Text(post.author.displayName)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .layoutPriority(2)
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
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .foregroundStyle(.secondary)
        .accessibilityLabel("More")
        .accessibilityIdentifier("menu.\(post.id)")
    }

    /// How old the post is, or nothing when the server sent no time.
    private var under: String {
        guard let at = post.createdAt else { return "" }
        return Self.age(of: at, now: world.now())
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

    /// The photos, 4:5 with round corners, one at a time; more than one
    /// can be swiped. The cat's name on a glass chip over them (the header
    /// says it to VoiceOver already).
    @ViewBuilder private var pictures: some View {
        if post.photos.isEmpty {
            EmptyView()
        } else {
            Color.clear
                .aspectRatio(4.0 / 5.0, contentMode: .fit)
                .overlay {
                    // The thumbnail first, then the photo over it.
                    if post.photos.count == 1 {
                        // Drawn to fill the frame and clipped: a clip cuts
                        // what is drawn, not what is touched, so a photo
                        // taller than 4:5 lay over the menu above it. The
                        // photo takes no touch; the menu, the author and
                        // the cat stay reachable.
                        PhotoView(url: post.photos[0].medium ?? post.photos[0].thumb, photos: world.photos, preview: post.photos[0].thumb)
                            .allowsHitTesting(false)
                    } else {
                        TabView {
                            ForEach(post.photos) { photo in
                                PhotoView(url: photo.medium ?? photo.thumb, photos: world.photos, preview: photo.thumb)
                            }
                        }
                        .tabViewStyle(.page)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 28))
                .overlay(alignment: .topLeading) {
                    if let cat = post.catName {
                        Text(cat)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .glassEffect(.regular, in: .capsule)
                            .padding(12)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal)
        }
    }
}

/// The cats' gallery on Feed's stack.
struct GalleryRoute: Hashable {}
