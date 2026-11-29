import SwiftUI

/// Achievements (`GET /achievements`; the web app's `AchievementsSheet` in
/// web/social/achievements.js, and its words), opened from Profile's row:
/// the points and the level they make, the bar to the next level, three
/// tiles, every badge earned or locked (a tap says how it is earned), and
/// how points are earned. All of it is the server's; nothing is counted
/// here. Read each time the page opens. A badge or a rule whose id this
/// app does not know is left out, never shown as a raw id. The system's
/// own `List`, `ProgressView` and `ContentUnavailableView`.
struct AchievementsView: View {
    let world: World
    @StateObject private var model: AchievementsModel

    init(world: World) {
        self.world = world
        _model = StateObject(wrappedValue: AchievementsModel(world: world))
    }

    var body: some View {
        List {
            if let shown = model.shown {
                top(shown)
                tiles(shown)
                badges(shown)
                rules(shown)
            }
        }
        .overlay {
            switch model.phase {
            case .loading:
                ProgressView("Loading…")
                    .accessibilityIdentifier("achievements.loading")
            case .failed(let why):
                ContentUnavailableView {
                    Label(AchievementsWords.failed, systemImage: "wifi.exclamationmark")
                } description: {
                    Text(why)
                } actions: {
                    Button("Try again") {
                        Task { await model.load() }
                    }
                    .buttonStyle(.glassProminent)
                    .accessibilityIdentifier("achievements.retry")
                }
            case .loaded:
                EmptyView()
            }
        }
        .navigationTitle(AchievementsWords.title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await model.load()
        }
        .task {
            await model.open()
        }
    }

    /// The points, the level by its name, and the bar to the next one.
    private func top(_ shown: Achievements) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(AchievementsWords.fill(AchievementsWords.number, ["count": "\(shown.points)"]))
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(AchievementsWords.plural(AchievementsWords.socialPointsOne, AchievementsWords.socialPointsOther, shown.points))
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(AchievementsWords.pointsSaid(shown.points))
                .accessibilityIdentifier("achievements.points")
                if let level = shown.level {
                    HStack(alignment: .firstTextBaseline) {
                        Text(AchievementsWords.levelLine(level.level))
                            .font(.headline)
                            .accessibilityIdentifier("achievements.level")
                        Spacer()
                        Text(AchievementsWords.nextLine(level, points: shown.points))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                            .accessibilityIdentifier("achievements.next")
                    }
                    ProgressView(value: AchievementsWords.done(level, points: shown.points))
                        .accessibilityLabel(AchievementsWords.progress)
                        .accessibilityIdentifier("achievements.progress")
                }
            }
            .padding(.vertical, 4)
        }
    }

    /// Cats met; cats fed when the server sends them, encounters when it
    /// does not; posts.
    private func tiles(_ shown: Achievements) -> some View {
        Section {
            HStack(spacing: 0) {
                tile("catsMet", shown.catsMet, AchievementsWords.catsMetOne, AchievementsWords.catsMetOther)
                if let fed = shown.catsFed {
                    tile("catsFed", fed, AchievementsWords.catsFedOne, AchievementsWords.catsFedOther)
                } else {
                    tile("encounters", shown.encounters, AchievementsWords.encountersOne, AchievementsWords.encountersOther)
                }
                tile("posts", shown.posts, AchievementsWords.postsOne, AchievementsWords.postsOther)
            }
            .padding(.vertical, 4)
        }
    }

    private func tile(_ key: String, _ value: Int, _ one: String, _ other: String) -> some View {
        let label = AchievementsWords.plural(one, other, value)
        return VStack(spacing: 2) {
            Text("\(value)")
                .font(.title2.bold())
                .monospacedDigit()
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) \(label)")
        .accessibilityIdentifier("achievements.tile.\(key)")
    }

    /// Every badge this app knows, in the server's order, and "{earned} of
    /// {count}" above them; under them, the sentence for the one tapped.
    @ViewBuilder private func badges(_ shown: Achievements) -> some View {
        let known = AchievementsWords.knownBadges(shown)
        if !known.isEmpty {
            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 16) {
                    ForEach(known) { badge in
                        badgeButton(badge)
                    }
                }
                .padding(.vertical, 8)
            } header: {
                HStack {
                    Text(AchievementsWords.badges)
                    Spacer()
                    Text(AchievementsWords.badgesOf(shown))
                        .accessibilityIdentifier("achievements.badges-of")
                }
                // The web app's words as they are, not in capitals.
                .textCase(nil)
            } footer: {
                if let told = model.told {
                    Text(told)
                        .accessibilityIdentifier("achievements.how")
                }
            }
        }
    }

    private func badgeButton(_ badge: Achievements.Badge) -> some View {
        let words = AchievementsWords.badge(badge.id)
        return Button {
            model.tell(badge)
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    if badge.earned {
                        Circle()
                            .fill(.tint)
                    } else {
                        Circle()
                            .strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    }
                    Image(systemName: badge.earned ? (words?.symbol ?? "star.fill") : "lock.fill")
                        .font(badge.earned ? .title2 : .title3)
                        .foregroundStyle(badge.earned ? AnyShapeStyle(Color.white) : AnyShapeStyle(HierarchicalShapeStyle.secondary))
                }
                .frame(width: 54, height: 54)
                Text(words?.name ?? "")
                    .font(.caption)
                    .foregroundStyle(badge.earned ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        // In a list row, a button of its own: a tap on one is that one's.
        .buttonStyle(.plain)
        .accessibilityLabel(words?.name ?? "")
        .accessibilityValue(badge.earned ? "earned" : "locked")
        .accessibilityAddTraits(model.toldId == badge.id ? .isSelected : [])
        .accessibilityIdentifier("badge.\(badge.id)")
    }

    /// How points are earned, each rule this app knows by its id.
    @ViewBuilder private func rules(_ shown: Achievements) -> some View {
        let known = shown.rules.filter { AchievementsWords.rule($0.id) != nil }
        if !known.isEmpty {
            Section(AchievementsWords.howPoints) {
                ForEach(known) { rule in
                    if let words = AchievementsWords.rule(rule.id) {
                        HStack(spacing: 12) {
                            Image(systemName: words.symbol)
                                .font(.title3)
                                .foregroundStyle(.tint)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(words.name)
                                Text(words.how)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(AchievementsWords.fill(AchievementsWords.plus, ["points": "\(rule.points)"]))
                                .font(.headline)
                                .foregroundStyle(.tint)
                                .monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("rule.\(rule.id)")
                    }
                }
            }
        }
    }
}

/// The web app's words for achievements (web/i18n/en.json: `ach.*`,
/// `level.*`, `badge.*`, `rule.*`), with a symbol of the system's for each
/// badge and rule. A Linux test holds them to en.json, and the badges and
/// the levels to web/achievements.json, so one added on the server's side
/// is not forgotten here.
enum AchievementsWords {
    struct Known {
        let id: String
        let name: String
        let how: String
        let symbol: String
    }

    static let title = "Achievements"
    static let failed = "Your achievements could not be loaded."
    static let pointsOne = "{count} point"
    static let pointsOther = "{count} points"
    static let badgeCountOne = "{count} badge"
    static let badgeCountOther = "{count} badges"
    static let number = "{count}"
    static let socialPointsOne = "social point"
    static let socialPointsOther = "social points"
    static let level = "Level {level} · {name}"
    static let toNext = "{count} to Level {level}"
    static let topLevel = "The top level"
    static let progress = "On the way to the next level"
    static let catsMetOne = "Cat met"
    static let catsMetOther = "Cats met"
    static let catsFedOne = "Cat fed"
    static let catsFedOther = "Cats fed"
    static let encountersOne = "Encounter"
    static let encountersOther = "Encounters"
    static let postsOne = "Post"
    static let postsOther = "Posts"
    static let badges = "Badges"
    static let badgesOfTemplate = "{earned} of {count}"
    static let badgeEarned = "Earned. {how}"
    static let badgeLocked = "Not yet. {how}"
    static let howPoints = "How you earn points"
    static let plus = "+{points}"

    /// `level.1` … `level.6`, level 1 first.
    static let levels = [
        "New Arrival",
        "Cat Spotter",
        "Trail Walker",
        "Campus Scout",
        "Cat Guardian",
        "Campus Legend",
    ]

    /// Every badge of web/achievements.json, in its order.
    static let knownBadgeWords = [
        Known(id: "first-meow", name: "First Meow", how: "Save your first encounter with a cat.", symbol: "star.fill"),
        Known(id: "snack-giver", name: "Snack Giver", how: "Log your first feeding.", symbol: "fork.knife"),
        Known(id: "night-owl", name: "Night Owl", how: "Meet a cat between 10 at night and 5 in the morning.", symbol: "moon.fill"),
        Known(id: "explorer", name: "Explorer", how: "Meet cats in every part of campus.", symbol: "map.fill"),
        Known(id: "name-giver", name: "Name Giver", how: "Suggest a name that leads a cat's poll.", symbol: "character.textbox"),
        Known(id: "deans-list", name: "Dean’s List", how: "Meet every cat with a GPA of 3.5 or more.", symbol: "graduationcap.fill"),
        Known(id: "cat-whisperer", name: "Cat Whisperer", how: "Meet the same cat on 10 different days.", symbol: "cat.fill"),
    ]

    /// Every rule the server sends (`points` in web/achievements.json).
    static let knownRuleWords = [
        Known(id: "feed", name: "Feed a cat", how: "Log food or water you left out. Counts twice a day.", symbol: "fork.knife"),
        Known(id: "post", name: "Meet & post a cat", how: "Scan it and make a post. Once per cat a day.", symbol: "camera"),
    ]

    static func badge(_ id: String) -> Known? {
        knownBadgeWords.first { $0.id == id }
    }

    static func rule(_ id: String) -> Known? {
        knownRuleWords.first { $0.id == id }
    }

    /// The badges the server sent that this app knows, in its order.
    static func knownBadges(_ shown: Achievements) -> [Achievements.Badge] {
        shown.badges.filter { badge($0.id) != nil }
    }

    /// A template with its blanks filled.
    static func fill(_ template: String, _ values: [String: String]) -> String {
        values.reduce(template) { said, value in
            said.replacingOccurrences(of: "{\(value.key)}", with: value.value)
        }
    }

    /// The one or the other of a pair, with the count in it.
    static func plural(_ one: String, _ other: String, _ count: Int) -> String {
        fill(count == 1 ? one : other, ["count": "\(count)"])
    }

    /// "Level 2 · Cat Spotter"; a level past the six this app knows by
    /// its number alone.
    static func levelLine(_ number: Int) -> String {
        guard levels.indices.contains(number - 1) else {
            return fill("Level {level}", ["level": "\(number)"])
        }
        return fill(level, ["level": "\(number)", "name": levels[number - 1]])
    }

    /// "80 to Level 3", or "The top level" when there is no next one.
    static func nextLine(_ level: Achievements.Level, points: Int) -> String {
        guard let next = level.next else { return topLevel }
        return fill(toNext, ["count": "\(max(next - points, 0))", "level": "\(level.level + 1)"])
    }

    /// How far along the level the points are, from 0 to 1; full at the
    /// top level (the web app's bar).
    static func done(_ level: Achievements.Level, points: Int) -> Double {
        guard let next = level.next, next > level.from else { return 1 }
        return min(max(Double(points - level.from) / Double(next - level.from), 0), 1)
    }

    /// "120 social points", for VoiceOver and the walk.
    static func pointsSaid(_ points: Int) -> String {
        "\(points) " + plural(socialPointsOne, socialPointsOther, points)
    }

    /// "2 of 6": the badges shown, earned and in all.
    static func badgesOf(_ shown: Achievements) -> String {
        let known = knownBadges(shown)
        return fill(badgesOfTemplate, ["earned": "\(known.filter(\.earned).count)", "count": "\(known.count)"])
    }

    /// Profile's row: "120 points · 2 badges" (the web card's).
    static func summary(_ shown: Achievements) -> String {
        let earned = knownBadges(shown).filter(\.earned).count
        return plural(pointsOne, pointsOther, shown.points) + " · " + plural(badgeCountOne, badgeCountOther, earned)
    }

    /// "Earned. …" or "Not yet. …", with the badge's `how`.
    static func told(_ badge: Achievements.Badge) -> String? {
        guard let words = self.badge(badge.id) else { return nil }
        return fill(badge.earned ? badgeEarned : badgeLocked, ["how": words.how])
    }
}

/// What the page reads, and the badge last tapped.
@MainActor
final class AchievementsModel: ObservableObject {
    enum Phase: Equatable {
        case loading
        case loaded
        case failed(String)
    }

    @Published private(set) var phase: Phase = .loading
    @Published private(set) var shown: Achievements?
    /// The sentence for the badge last tapped, and which one it was.
    @Published private(set) var told: String?
    @Published private(set) var toldId: String?

    private let world: World

    init(world: World) {
        self.world = world
    }

    /// The page is open: it reads the server again.
    func open() async {
        world.trail.mark("achievements: opened")
        await load()
    }

    func load() async {
        if shown == nil {
            phase = .loading
        }
        do {
            let answer = try await world.backend.achievements()
            shown = answer
            phase = .loaded
            world.trail.mark("achievements: shown")
        } catch {
            let status = (error as? ApiError)?.status ?? 0
            world.trail.mark("achievements: not loaded (\(status))")
            if FeedModel.signInEnded(error) { return }
            // What is on screen stays; with nothing yet, the failure says
            // so, with Try again.
            if shown == nil {
                phase = .failed((error as? ApiError)?.message ?? "Try again.")
            }
        }
    }

    /// A tap on a badge: how it is earned, under the badges.
    func tell(_ badge: Achievements.Badge) {
        told = AchievementsWords.told(badge)
        toldId = badge.id
    }
}
