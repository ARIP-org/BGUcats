import SwiftUI

/// Social, the third tab (docs/ui-v4-spec.md, §4, §10, §11): the member's
/// profile pill and the add-friends circle on top, in regular glass and no
/// search; the achievements card, whose pop-up grows out of it; the
/// friends of this month on a podium, "Friends ›" opening the ranked list;
/// and the member's posts as a grid. The pill opens Profile, the circle
/// Add friends, a place on the podium that person's page and a post My
/// posts. Scrolling down folds the pill to the member's photo, and up opens
/// it again, as the tab bar does. Read again each time the page shows. The
/// system's own `NavigationStack`, `ScrollView` and links; glass is
/// `.glassEffect`.
struct SocialView: View {
    let world: World
    @ObservedObject var session: Session
    /// The account as the tabs had it: the pill follows the session's.
    let me: Me
    @StateObject private var friends: FriendsModel
    @StateObject private var posts: FeedModel
    /// The card's numbers, read when Social shows; nil until they come, or
    /// when they could not be read (the card opens the pop-up all the same).
    @State private var achieved: Achievements?
    /// The pop-up is up.
    @State private var achievementsOpen = false
    /// The person whose page is open, from the podium.
    @State private var opened: Person?
    /// The pill folded to the photo by scrolling down (`BarFold`, as
    /// Feed's row).
    @State private var pillFolded = false
    @State private var fold = BarFold()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(world: World, session: Session, me: Me) {
        self.world = world
        self.session = session
        self.me = me
        _friends = StateObject(wrappedValue: FriendsModel(world: world))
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
                    friendsCard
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
            .safeAreaInset(edge: .top) {
                topRow
            }
            .overlay {
                achievementsPopup
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationTitle(SocialWords.title)
            .navigationDestination(item: $opened) { person in
                PersonView(world: world, session: session, person: person)
            }
            // Each time the page shows, back from a page pushed over it
            // too: a friend removed or a post deleted there is gone here.
            .task {
                await reload()
            }
        }
    }

    /// Who is signed in, the friends of this month, the posts, and the
    /// card's numbers while the flag is on.
    private func reload() async {
        await friends.load(.month)
        await posts.refresh()
        if account.achievements, let answer = try? await world.backend.achievements() {
            achieved = answer
        }
    }

    /// The design's spring, or a short cross-fade with Reduce Motion.
    private var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.86)
    }

    /// Follows the page's scrolling: the pill folds and opens with the
    /// design's spring, and nothing is drawn while it stays as it is.
    private func scrolled(to offset: CGFloat) {
        let next = fold.follow(offset, folded: pillFolded)
        guard next != pillFolded else { return }
        withAnimation(motion) {
            pillFolded = next
        }
    }

    // MARK: - The top row

    /// The profile pill (52 pt: the photo, the name and the cats met, a
    /// chevron) and the add-friends circle: both regular glass (§4).
    /// Folded, the pill is the photo alone in a circle of the same glass.
    private var topRow: some View {
        HStack(spacing: 12) {
            NavigationLink {
                ProfileView(world: world, session: session, me: account)
            } label: {
                HStack(spacing: 10) {
                    AvatarView(
                        person: Person(userId: account.userId, username: account.username, displayName: account.displayName, avatar: account.avatar),
                        photos: world.photos,
                        size: 40
                    )
                    if !pillFolded {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(account.displayName)
                                    .font(.headline)
                                    .foregroundStyle(Color.primary)
                                    .lineLimit(1)
                                Text(SocialWords.catsMet(account.catsMet))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .transition(.opacity)
                    }
                }
                .padding(.leading, 6)
                .padding(.trailing, pillFolded ? 6 : 16)
                .frame(minHeight: 52)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
            .accessibilityLabel("\(account.displayName), \(SocialWords.catsMet(account.catsMet))")
            .accessibilityIdentifier("social.profile")

            Spacer(minLength: 0)

            NavigationLink {
                InviteView(world: world, session: session) { _ in
                    Task { await friends.load(.month) }
                }
            } label: {
                Image(systemName: "person.crop.circle.badge.plus")
                    .font(.title3)
                    .foregroundStyle(Color.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(InviteWords.pageTitle)
            .accessibilityIdentifier("social.add-friends")
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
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

    // MARK: - Friends

    /// "Friends ›" (the ranked list), "This month", and the podium of the
    /// first three, the member "You" among them.
    private var friendsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink {
                FriendsView(world: world, session: session)
            } label: {
                SocialHeader(title: FriendsWords.title)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(FriendsWords.title)
            .accessibilityIdentifier("social.friends")
            Text(FriendsWords.month)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if friends.loaded {
                FriendsPodium(people: Array(friends.people.prefix(3)), photos: world.photos) { person in
                    opened = person
                }
                if friends.people.allSatisfy(\.me) {
                    Text(InviteWords.note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("social.invite-note")
                }
            } else if case .failed(let why) = friends.phase {
                Text(FriendsWords.failure(why))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 24))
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

/// Social's own words, which the web app does not have: the design's
/// (docs/ui-v4-spec.md, §4, §10).
enum SocialWords {
    static let title = "Social"
    static let catsMetOne = "{count} cat met"
    static let catsMetOther = "{count} cats met"

    /// "18 cats met", under the name in the pill.
    static func catsMet(_ count: Int) -> String {
        FriendsWords.plural(catsMetOne, catsMetOther, count)
    }
}
