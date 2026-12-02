import SwiftUI

/// Social, the third tab (docs/ui-v4-spec.md, §4, §10, §11): the member's
/// bar on top, the tab bar's glass capsule across the screen, no search;
/// the achievements card, whose pop-up grows out of it; the global top,
/// every member by points (`GET /top`); and the member's posts as a grid.
/// The bar opens Profile, a row of the top that person's page and a post
/// My posts. Scrolling down folds the bar to one line, and up opens it
/// again, as the tab bar does. Read again each time the page shows. The
/// system's own `NavigationStack`, `ScrollView` and links; glass is
/// `.glassEffect`.
struct SocialView: View {
    let world: World
    @ObservedObject var session: Session
    /// The account as the tabs had it: the bar follows the session's.
    let me: Me
    @StateObject private var top: TopModel
    @StateObject private var posts: FeedModel
    /// The card's numbers, read when Social shows; nil until they come, or
    /// when they could not be read (the card opens the pop-up all the same).
    @State private var achieved: Achievements?
    /// The pop-up is up.
    @State private var achievementsOpen = false
    /// The person whose page is open, from the top.
    @State private var opened: Person?
    /// The bar folded to one line by scrolling down (`BarFold`, as Feed's
    /// row).
    @State private var barFolded = false
    @State private var fold = BarFold()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(world: World, session: Session, me: Me) {
        self.world = world
        self.session = session
        self.me = me
        _top = StateObject(wrappedValue: TopModel(world: world))
        _posts = StateObject(wrappedValue: FeedModel(world: world, session: session, source: .mine))
    }

    /// The account as the server last answered.
    private var account: Me {
        session.me ?? me
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if account.achievements {
                        achievementsCard
                    }
                    topSection
                    postsSection
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .refreshable {
                await reload()
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, offset in
                scrolled(to: offset)
            }
            .scrollMovesTabBar()
            .safeAreaInset(edge: .top, spacing: 0) {
                memberBar
            }
            .overlay {
                achievementsPopup
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationTitle(SocialWords.title)
            .navigationDestination(item: $opened) { person in
                PersonView(world: world, session: session, person: person)
            }
            // Someone blocked from their page leaves the top at once; the
            // top is read again after an unblock, and the server says.
            .onReceive(NotificationCenter.default.publisher(for: People.changed)) { note in
                if let change = People.read(note) {
                    if change.kind == .blocked {
                        top.drop(change.userId)
                    } else {
                        Task { await top.load() }
                    }
                }
            }
            // Each time the page shows, back from a page pushed over it
            // too: someone blocked or a post deleted there is gone here.
            .task {
                await reload()
            }
        }
    }

    /// The top, the posts, and the card's numbers while the flag is on.
    private func reload() async {
        await top.load()
        await posts.refresh()
        if account.achievements, let answer = try? await world.backend.achievements() {
            achieved = answer
        }
    }

    /// The design's spring, or a short cross-fade with Reduce Motion.
    private var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.86)
    }

    /// Follows the page's scrolling: the bar folds and opens with the
    /// design's spring, and nothing is drawn while it stays as it is.
    private func scrolled(to offset: CGFloat) {
        let next = fold.follow(offset, folded: barFolded)
        guard next != barFolded else { return }
        withAnimation(motion) {
            barFolded = next
        }
    }

    // MARK: - The member's bar

    /// The member's bar (§4, the owner's word of 2026-12-02): the tab
    /// bar's own regular glass capsule, across the screen less the tab
    /// bar's side margins and a little taller than it, set under the
    /// status bar and the Dynamic Island with room to spare, so it is
    /// never crammed at the top nor past an edge: the photo, the name and
    /// the cats met, and a chevron at the far end. The whole of it opens
    /// Profile. Folded, it is one line, the photo smaller and the cats met
    /// gone: it shrinks in height and never in width, and the room it
    /// takes on the page stays, so nothing under it moves.
    private var memberBar: some View {
        let height = barFolded ? SocialBar.foldedHeight : SocialBar.height
        let photo = barFolded ? SocialBar.foldedPhoto : SocialBar.photo
        return NavigationLink {
            ProfileView(world: world, session: session, me: account)
        } label: {
            HStack(spacing: 12) {
                AvatarView(
                    person: Person(userId: account.userId, username: account.username, displayName: account.displayName, avatar: account.avatar),
                    photos: world.photos,
                    size: photo
                )
                VStack(alignment: .leading, spacing: 0) {
                    Text(account.displayName)
                        .font(.headline)
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                    if !barFolded {
                        Text(SocialWords.catsMet(account.catsMet))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .transition(.opacity)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            // The photo sits as far from the capsule's edge as from its
            // top and bottom: round in round.
            .padding(.leading, (height - photo) / 2)
            .padding(.trailing, 20)
            .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityLabel("\(account.displayName), \(SocialWords.catsMet(account.catsMet))")
        .accessibilityIdentifier("social.profile")
        .padding(.horizontal, SocialBar.margin)
        .padding(.top, SocialBar.below)
        .padding(.bottom, 8)
        .frame(minHeight: SocialBar.height + SocialBar.below + 8, alignment: .top)
    }

    // MARK: - Achievements

    /// The card: the trophy and the points, the level and its bar, the
    /// badges earned. Glass, with nothing behind it: the orange glow of §10
    /// went (the owner, 2026-12-02). A tap opens the pop-up.
    private var achievementsCard: some View {
        Button {
            world.trail.mark("social: achievements")
            achievementsOpen = true
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "trophy.fill")
                        .foregroundStyle(.orange)
                    Text(achieved.map { AchievementsWords.points($0.points) } ?? AchievementsWords.title)
                        .font(.headline)
                        .foregroundStyle(Color.primary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                if let shown = achieved, let level = shown.level {
                    HStack(spacing: 12) {
                        Text(AchievementsWords.levelNumber(level.level))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.primary)
                        ProgressView(value: AchievementsWords.done(level, points: shown.points))
                            .tint(.orange)
                    }
                }
                if let shown = achieved {
                    let earned = AchievementsWords.knownBadges(shown).filter(\.earned)
                    if !earned.isEmpty {
                        HStack(spacing: 8) {
                            ForEach(earned) { badge in
                                Image(systemName: AchievementsWords.badge(badge.id)?.symbol ?? "star.fill")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 32, height: 32)
                                    .background(Color.orange, in: Circle())
                            }
                        }
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 28))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 28))
        .accessibilityLabel(AchievementsWords.title)
        .accessibilityValue(achieved.map(AchievementsWords.summary) ?? "")
        .accessibilityIdentifier("social.achievements")
    }

    /// The pop-up (§11): the screen dimmed by 45 %, and the clear-glass
    /// island over it, growing out of the card. Closed by a tap outside, a
    /// swipe down or its `xmark`. With Reduce Motion, a cross-fade.
    private var achievementsPopup: some View {
        ZStack(alignment: .top) {
            if achievementsOpen {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture {
                        closeAchievements()
                    }
                    .accessibilityHidden(true)
                    .transition(AnyTransition.opacity)
                AchievementsView(world: world) {
                    closeAchievements()
                }
                .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.scale(scale: 0.6, anchor: .top).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.86), value: achievementsOpen)
    }

    private func closeAchievements() {
        achievementsOpen = false
        // What the pop-up holds may have moved the numbers: read again.
        Task {
            if let answer = try? await world.backend.achievements() {
                achieved = answer
            }
        }
    }

    // MARK: - The global top

    /// "Top", then everyone with points, most first, in one card; the
    /// member's own row under them, after a gap, when they are not among
    /// them. While it is read, the system's spinner; a read that failed
    /// says so, and pulling down reads again.
    private var topSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(SocialWords.top)
                .font(.title3.bold())
                .foregroundStyle(Color.primary)
                .accessibilityAddTraits(.isHeader)
            switch top.phase {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            case .failed(let why):
                Text(PeopleWords.failure(why))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("social.top.failed")
            case .loaded:
                topList
            }
        }
    }

    /// The rows, one card of content, a hairline between them.
    private var topList: some View {
        VStack(spacing: 0) {
            ForEach(Array(top.people.enumerated()), id: \.element.id) { index, entry in
                if index > 0 {
                    Divider()
                        .padding(.leading, 106)
                }
                topRow(entry)
            }
            if let mine = top.below {
                if !top.people.isEmpty {
                    Image(systemName: "ellipsis")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 2)
                        .accessibilityHidden(true)
                }
                topRow(mine)
            }
        }
        .padding(.vertical, 6)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("social.top")
    }

    /// A place on the top: the rank (the first orange; "–" while the
    /// member has no points), the face, the name, and the points with a
    /// small orange trophy, the card's own. The member's row is tinted
    /// orange 12 % and their name is orange. A tap opens the person's page.
    private func topRow(_ entry: TopEntry) -> some View {
        let place = entry.rank.map { "\($0). " } ?? ""
        let who = entry.me ? PeopleWords.you : entry.person.shownName
        return Button {
            world.trail.mark(entry.me ? "social: opened own page" : "social: opened a person")
            opened = entry.person
        } label: {
            HStack(spacing: 12) {
                Text(entry.rank.map { "\($0)" } ?? "–")
                    .font(.headline)
                    .monospacedDigit()
                    .foregroundStyle(entry.rank == 1 ? Color.orange : Color.secondary)
                    .frame(minWidth: 28)
                AvatarView(person: entry.person, photos: world.photos, size: 40)
                Text(entry.person.shownName)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(entry.me ? Color.orange : Color.primary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Text(entry.points.formatted())
                        .font(.headline)
                        .monospacedDigit()
                        .foregroundStyle(Color.primary)
                    Image(systemName: "trophy.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(entry.me ? Color.orange.opacity(0.12) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(place)\(who), \(AchievementsWords.points(entry.points))")
        .accessibilityIdentifier("top.\(entry.id)")
    }

    // MARK: - My posts

    /// The member's posts have been read.
    private var postsRead: Bool {
        if case .loaded = posts.phase { return true }
        return false
    }

    /// "My posts" and how many, then the posts in three columns, each its
    /// first photo; a tap opens My posts, each on the feed's own card.
    private var postsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink {
                MyPostsView(world: world, session: session)
            } label: {
                SocialHeader(title: ProfileWords.myPosts, count: postsRead ? posts.posts.count : nil)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(ProfileWords.myPosts)
            .accessibilityValue(postsRead ? "\(posts.posts.count)" : "")
            .accessibilityIdentifier("social.my-posts")
            if postsRead && posts.posts.isEmpty {
                Text(MyPostsWords.none)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("social.no-posts")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                ForEach(posts.posts) { post in
                    NavigationLink {
                        MyPostsView(world: world, session: session)
                    } label: {
                        Color.clear
                            .aspectRatio(1, contentMode: .fit)
                            .overlay {
                                PhotoView(url: post.photos.first?.thumb, photos: world.photos)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(post.catName ?? Cat.noName)
                    .accessibilityIdentifier("social.post.\(post.id)")
                }
            }
        }
    }
}

/// A section's header on Social: its title, a count when there is one,
/// and a chevron, the whole of it a link.
private struct SocialHeader: View {
    let title: String
    var count: Int?

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.title3.bold())
                .foregroundStyle(Color.primary)
            if let count {
                Text("\(count)")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Image(systemName: "chevron.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

/// The member's bar's measures (§4): drawn to match the system's tab bar
/// on the reference iPhone 17 Pro. Points, not text: the type inside the
/// bar follows Dynamic Type, and the bar grows with it (`minHeight`).
enum SocialBar {
    /// From each side of the screen: the tab bar's own margin, so the bar
    /// sits inside the screen's rounded corners as the tab bar does.
    static let margin: CGFloat = 20
    /// Under the status bar and the Dynamic Island, before the bar.
    static let below: CGFloat = 12
    /// Open: a little taller than the tab bar, the photo 44 pt.
    static let height: CGFloat = 64
    static let photo: CGFloat = 44
    /// Folded: one line, the photo 32 pt.
    static let foldedHeight: CGFloat = 48
    static let foldedPhoto: CGFloat = 32
}

/// What Social's top reads (`GET /top`), again each time the page shows.
/// Someone blocked leaves it at once; a read that fails keeps what is on
/// screen, and says why only when there is nothing.
@MainActor
final class TopModel: ObservableObject {
    enum Phase {
        case loading
        case loaded
        case failed(String)
    }

    @Published private(set) var phase: Phase = .loading
    @Published private(set) var top = Top(people: [], me: nil)

    private let world: World

    init(world: World) {
        self.world = world
    }

    /// Everyone on the top, most points first.
    var people: [TopEntry] {
        top.people
    }

    /// The member's own row when it is not among them: shown under them.
    var below: TopEntry? {
        top.meBelow
    }

    func load() async {
        do {
            let answer = try await world.backend.top()
            top = answer
            phase = .loaded
            world.trail.mark("top: \(answer.people.count) people")
        } catch {
            world.trail.mark("top: not loaded (\((error as? ApiError)?.status ?? 0))")
            if FeedModel.signInEnded(error) { return }
            if case .loaded = phase { return }
            phase = .failed((error as? ApiError)?.message ?? "Try again.")
        }
    }

    /// Someone blocked: off the top at once. The server leaves them out of
    /// every read after, and counts the places again.
    func drop(_ userId: String) {
        top = Top(people: top.people.filter { $0.person.userId != userId }, me: top.me)
    }
}

/// Social's own words, which the web app does not have: the design's
/// (docs/ui-v4-spec.md, §4, §10).
enum SocialWords {
    static let title = "Social"
    static let top = "Top"
    static let catsMetOne = "{count} cat met"
    static let catsMetOther = "{count} cats met"

    /// "18 cats met", under the name in the bar.
    static func catsMet(_ count: Int) -> String {
        PeopleWords.plural(catsMetOne, catsMetOther, count)
    }
}
