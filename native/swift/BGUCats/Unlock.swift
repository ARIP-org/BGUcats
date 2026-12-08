import SwiftUI

/// The unlock (the owner, 2026-12-08: "like Pokémon Go, but for cats. When
/// people interact with a cat for the first time, the cat is unlocked for
/// them. They gather as many cats as they can, and they get achievements
/// for that."). When the member says which cat it is and they have not met
/// it before, the cat met opens with the moment: the cat's card spinning in
/// in 3D, a burst of stars and a tap of the phone, "New cat!", its name and
/// how many of the campus's cats they have now, and any badge it earns. A
/// cat met again says so, smaller, on the cat met (ScanScreens.swift).
///
/// It is display only: what pointing and saying the cat send is unchanged,
/// and the server counts the meeting from the pick as before. The phone
/// tells first from again from what it read before the answer
/// (`CollectionMemory`), never by waiting for the server.

// MARK: - What the moment shows

/// A cat unlocked: everything `UnlockView` shows, so the moment plays from
/// anywhere (Scan's cat met today; another camera's own moment later).
struct Unlock: Equatable, Identifiable {
    let catId: String
    /// The name shown: the cat's, or "A cat with no name yet".
    let name: String
    /// Its cover, and a smaller one shown until the cover comes.
    let cover: URL?
    let preview: URL?
    /// How many cats the member has collected with this one, of every cat
    /// the campus lists: "8 of 24 collected".
    let collected: Int
    let total: Int
    /// The badges this meeting earns (web/achievements.json's ids), in the
    /// file's order.
    let earned: [String]

    var id: String { catId }

    init(catId: String, name: String, cover: URL?, preview: URL? = nil, collected: Int, total: Int, earned: [String] = []) {
        self.catId = catId
        self.name = name
        self.cover = cover
        self.preview = preview
        self.collected = collected
        self.total = total
        self.earned = earned
    }

    /// A cat as `GET /cats` lists it: the gallery's covers, often in memory
    /// already.
    init(cat: Cat, collected: Int, total: Int, earned: [String] = []) {
        self.init(
            catId: cat.id,
            name: cat.shownName,
            cover: cat.coverMedium ?? cat.cover,
            preview: cat.cover,
            collected: collected,
            total: total,
            earned: earned
        )
    }
}

/// What saying which cat it is was for the member, as the phone tells it at
/// that moment.
enum Meeting: Equatable {
    /// The phone has read no collection in this launch (offline since Scan
    /// opened, or the read failed): it cannot tell, and the cat met is as
    /// it always was. No party it cannot stand behind.
    case unknown
    /// Not in the member's collection before this answer: the unlock.
    case first(Unlock)
    /// Met before: how many times with this one, and the badges it earns.
    case again(catId: String, times: Int, earned: [String])

    /// The moment to play, for a first meeting.
    var unlock: Unlock? {
        if case .first(let unlock) = self {
            return unlock
        }
        return nil
    }
}

/// Every word of the unlock and of a meeting again, in one place.
enum UnlockWords {
    static let title = "New cat!"
    static let next = "Tap to continue"
    /// What VoiceOver calls the way on.
    static let onward = "Continue"
    /// The toast of a meeting the phone cannot tell, or a first one.
    static let met = "Met"

    /// "8 of 24 collected".
    static func collected(_ count: Int, of total: Int) -> String {
        "\(count) of \(total) collected"
    }

    /// "Achievement: High Five", with a badge's name (`AchievementsWords`).
    static func achievement(_ name: String) -> String {
        "Achievement: \(name)"
    }

    /// "Met again · 3×", on the cat met.
    static func again(_ times: Int) -> String {
        "Met again · \(times)×"
    }

    /// What VoiceOver hears for it: "Met again, 3 times".
    static func againSpoken(_ times: Int) -> String {
        "Met again, \(times) \(times == 1 ? "time" : "times")"
    }
}

/// The badges a meeting earns that the phone can tell the moment the cat is
/// said, from the collection it read: the collection's milestones, every
/// cat the campus lists, and one cat on ten different days. A copy of
/// web/achievements.json's numbers, held to it by a Linux test. The server
/// counts them again once the pick lands, and `GET /achievements` stays its
/// word on them: this only says so at once.
enum MeetingBadges {
    /// Each milestone and the cats collected it needs, in the file's order.
    static let milestones: [(id: String, cats: Int)] = [
        ("meet-cute", 1),
        ("high-five", 5),
        ("purrfect-ten", 10),
        ("clowder-keeper", 25),
    ]
    /// Every cat the campus lists, met.
    static let everyCat = "every-whisker"
    /// One cat met on this many different days.
    static let whisperer = "cat-whisperer"
    static let whispererDays = 10

    /// What one more cat collected earns: from `before` cats to `after`, of
    /// `total` the campus lists.
    static func collecting(before: Int, after: Int, of total: Int) -> [String] {
        var earned = milestones.filter { before < $0.cats && $0.cats <= after }.map { $0.id }
        if total > 0, before < total, after >= total {
            earned.append(everyCat)
        }
        return earned
    }

    /// What meeting a cat again earns: Cat Whisperer, when this meeting
    /// brings its days to ten and no cat had ten before.
    static func again(days: Int, after: Int, others: [Met]) -> [String] {
        let held = others.contains { $0.days >= whispererDays }
        return !held && days < whispererDays && after >= whispererDays ? [whisperer] : []
    }
}

// MARK: - What the phone knows of the collection

/// The member's collection as this phone knows it, for one question: at the
/// moment the member says which cat it is, have they met it before? The
/// server counts a meeting a second or two after its pick goes, and the
/// pick goes only with "Done" or "Post", so the phone answers from what it
/// read before the answer: the last `GET /me/cats` of this launch (Scan
/// reads it when it opens, the collection each time it shows) and the cats
/// said on this phone since, which the server may not have counted yet.
/// Kept in memory, for the member signed in: nothing of it is written on
/// the phone or sent.
@MainActor
final class CollectionMemory {
    static let shared = CollectionMemory()

    /// One encounter's cat as said on this phone, with the member's numbers
    /// for it once the meeting counts.
    private struct Said {
        let catId: String
        let met: Met
    }

    /// Whose collection it is: another member signed in starts afresh.
    private var member: String?
    /// The last `GET /me/cats` read, by cat id; nil until one is.
    private var read: [String: Met]?
    /// Each encounter's cat as said here: its latest answer, as on the
    /// server, where the latest pick wins.
    private var said: [String: Said] = [:]
    /// Cats unlocked here and not seen in the collection since: each shines
    /// there once.
    private var fresh: Set<String> = []
    /// The read on its way: a second asker waits for it.
    private var reading: Task<Bool, Never>?

    /// Another member signed in starts it afresh. A read made while the
    /// account was not known yet (no id) was the signed-in member's own, so
    /// it is kept for them.
    private func own(_ who: String?) {
        guard let who, who != member else { return }
        if member != nil {
            read = nil
            said = [:]
            fresh = []
        }
        member = who
    }

    /// What a read of `GET /me/cats` answered, Scan's or the collection's.
    func learn(_ met: [String: Met], member who: String?) {
        own(who)
        read = met
    }

    /// Reads `GET /me/cats` now, or waits for the read already on its way.
    /// True when the phone knows the collection.
    @discardableResult
    func refresh(_ backend: Backend, member who: String?) async -> Bool {
        own(who)
        if let reading {
            return await reading.value
        }
        let task = Task { () async -> Bool in
            guard let met = try? await backend.meCats() else { return false }
            self.learn(met, member: who)
            return true
        }
        reading = task
        let known = await task.value
        reading = nil
        return known || read != nil
    }

    /// What saying `cat` in this encounter is for the member, from what the
    /// phone knew before the answer; `.unknown` while it has read no
    /// collection, or no campus to count it against. The answer is kept as
    /// the encounter's (a later answer of the same encounter takes its
    /// place), and a cat unlocked shines once in the collection.
    func meeting(_ cat: Cat, encounterId: String, cats: [Cat], member who: String?, now: Date) -> Meeting {
        own(who)
        guard let read, !cats.isEmpty else { return .unknown }
        // What was read, and what other encounters said here since: the
        // larger count of the two, as either may be the newer.
        var known = read
        for (encounter, one) in said where encounter != encounterId {
            if one.met.encounters > (known[one.catId]?.encounters ?? 0) {
                known[one.catId] = one.met
            }
        }
        let today = Read.day(CollectionMemory.israelDate(now))
        if let before = known[cat.id] {
            let days = before.days + (before.lastDay == today ? 0 : 1)
            let after = Met(encounters: before.encounters + 1, days: days, firstDay: before.firstDay, lastDay: today)
            said[encounterId] = Said(catId: cat.id, met: after)
            let others = known.filter { $0.key != cat.id }.map { $0.value }
            return .again(
                catId: cat.id,
                times: after.encounters,
                earned: MeetingBadges.again(days: before.days, after: days, others: others)
            )
        }
        // The collection counts the cats the campus lists (`CatCollection`).
        let listed = Set(cats.map(\.id)).union([cat.id])
        let before = known.keys.filter { listed.contains($0) }.count
        let after = before + 1
        said[encounterId] = Said(catId: cat.id, met: Met(encounters: 1, days: 1, firstDay: today, lastDay: today))
        fresh.insert(cat.id)
        return .first(
            Unlock(
                cat: cat,
                collected: after,
                total: max(listed.count, after),
                earned: MeetingBadges.collecting(before: before, after: after, of: listed.count)
            )
        )
    }

    /// Unlocked here and not seen in the collection since.
    func isFresh(_ catId: String) -> Bool {
        fresh.contains(catId)
    }

    /// Seen in the collection: it shines no more.
    func seen(_ catId: String) {
        fresh.remove(catId)
    }

    /// The day in Israel, as the server writes an encounter's (`day`).
    private static func israelDate(_ now: Date) -> String {
        let writer = DateFormatter()
        writer.locale = Locale(identifier: "en_US_POSIX")
        writer.timeZone = TimeZone(identifier: "Asia/Jerusalem")
        writer.dateFormat = "yyyy-MM-dd"
        return writer.string(from: now)
    }
}

// MARK: - The moment

/// The unlock, full screen over whatever is behind it: the cat's card
/// spinning in in 3D, on a spring, as the "?" of its slot in the collection
/// turning into the cat; a burst of stars as it lands, and a tap of the
/// phone; "New cat!", its name, "8 of 24 collected" and the badges it
/// earns, after it. A tap or a swipe anywhere goes on. With Reduce Motion,
/// a plain fade with the same words. Dark in both looks, as the camera is.
struct UnlockView: View {
    let unlock: Unlock
    let photos: Photos
    /// The member goes on: the moment is over.
    let done: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The card's turn about its upright axis: a turn and a half, to none.
    @State private var turn: Double = 540
    /// The card and the words in place.
    @State private var shown = false
    /// When the stars burst: as the card lands.
    @State private var burst: Date?
    /// The card has landed: the phone taps once.
    @State private var landed = false
    @State private var leaving = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.85)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            RadialGradient(colors: [Color.orange.opacity(0.45), .clear], center: .center, startRadius: 0, endRadius: 360)
                .ignoresSafeArea()
                .opacity(shown ? 1 : 0)
                .accessibilityHidden(true)
            // As tall as what it holds; scrolled only at text sizes where
            // that does not fit.
            ViewThatFits(in: .vertical) {
                moment
                ScrollView {
                    moment
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .environment(\.colorScheme, .dark)
        .contentShape(Rectangle())
        .onTapGesture(perform: finish)
        .simultaneousGesture(
            DragGesture(minimumDistance: 30)
                .onEnded { _ in finish() }
        )
        .sensoryFeedback(.success, trigger: landed)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, finish)
        .accessibilityIdentifier("unlock")
        .task {
            await play()
        }
    }

    /// The design's spring, after the card; a short cross-fade with Reduce
    /// Motion, all at once.
    private func motion(after delay: Double) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.8).delay(delay)
    }

    /// The words, the card, the count and what the meeting earned.
    private var moment: some View {
        VStack(spacing: 22) {
            Text(UnlockWords.title)
                .font(.largeTitle.bold())
                .fontDesign(.rounded)
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
                .scaleEffect(shown || reduceMotion ? 1 : 0.6)
                .opacity(shown ? 1 : 0)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("unlock.title")
            card
            VStack(spacing: 8) {
                Text(UnlockWords.collected(unlock.collected, of: unlock.total))
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("unlock.count")
                ProgressView(value: Double(min(unlock.collected, unlock.total)), total: Double(max(unlock.total, 1)))
                    .tint(.orange)
                    .frame(maxWidth: 200)
                    .accessibilityHidden(true)
            }
            .opacity(shown ? 1 : 0)
            .animation(motion(after: 0.45), value: shown)
            earned
                .opacity(shown ? 1 : 0)
                .offset(y: shown || reduceMotion ? 0 : 24)
                .animation(motion(after: 0.8), value: shown)
            Button(action: finish) {
                Text(UnlockWords.next)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(shown ? 1 : 0)
            .animation(motion(after: 1.1), value: shown)
            .accessibilityLabel(UnlockWords.onward)
            .accessibilityIdentifier("unlock.continue")
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The cat's card, its cover and its name, as its slot in the
    /// collection will show it; its back is the "?" of a slot not filled.
    private var card: some View {
        VStack(spacing: 10) {
            PhotoView(url: unlock.cover, photos: photos, preview: unlock.preview)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .accessibilityHidden(true)
            Text(unlock.name)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .accessibilityIdentifier("unlock.name")
        }
        .padding(12)
        .frame(maxWidth: 260)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 28))
        .overlay {
            RoundedRectangle(cornerRadius: 28)
                .strokeBorder(Color.orange, lineWidth: 3)
        }
        .modifier(CardTurn(degrees: reduceMotion ? 0 : turn, back: cardBack))
        .scaleEffect(shown || reduceMotion ? 1 : 0.3)
        .offset(y: shown || reduceMotion ? 0 : 140)
        .opacity(shown ? 1 : 0)
        .background {
            if !reduceMotion {
                StarBurst(start: burst)
                    .frame(width: 700, height: 700)
            }
        }
    }

    /// The card's back: a slot not filled yet.
    private var cardBack: some View {
        RoundedRectangle(cornerRadius: 28)
            .fill(Color(.tertiarySystemBackground))
            .overlay {
                Image(systemName: "questionmark")
                    .resizable()
                    .scaledToFit()
                    .fontWeight(.heavy)
                    .foregroundStyle(.secondary)
                    .padding(72)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 28)
                    .strokeBorder(Color.orange, lineWidth: 3)
            }
            .accessibilityHidden(true)
    }

    /// "Achievement: High Five", for each badge the meeting earns that this
    /// app knows by its id, in the file's order.
    @ViewBuilder private var earned: some View {
        let known = unlock.earned.compactMap { AchievementsWords.badge($0) }
        if !known.isEmpty {
            VStack(spacing: 10) {
                ForEach(known, id: \.id) { badge in
                    HStack(spacing: 12) {
                        Image(systemName: badge.symbol)
                            .font(.title3)
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Color.orange, in: Circle())
                            .accessibilityHidden(true)
                        Text(UnlockWords.achievement(badge.name))
                            .font(.headline)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(.leading, 8)
                    .padding(.trailing, 18)
                    .padding(.vertical, 6)
                    .glassEffect(.regular, in: .capsule)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("unlock.achievement.\(badge.id)")
                }
            }
        }
    }

    /// The card spins in on a spring and lands face up; then the stars
    /// burst and the phone taps. With Reduce Motion the same words fade in.
    private func play() async {
        guard !shown else { return }
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.2)) {
                shown = true
            }
            landed = true
            return
        }
        withAnimation(.spring(response: 0.95, dampingFraction: 0.72)) {
            shown = true
            turn = 0
        }
        try? await Task.sleep(for: .milliseconds(700))
        burst = Date()
        landed = true
    }

    private func finish() {
        guard !leaving else { return }
        leaving = true
        done()
    }
}

/// A card's turn about its upright axis, in perspective, drawn frame by
/// frame as it animates: past a quarter turn its back shows.
private struct CardTurn<Back: View>: ViewModifier, Animatable {
    var degrees: Double
    let back: Back

    var animatableData: Double {
        get { degrees }
        set { degrees = newValue }
    }

    func body(content: Content) -> some View {
        let facing = (degrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        let front = facing < 90 || facing > 270
        return content
            .opacity(front ? 1 : 0)
            .overlay {
                back
                    .scaleEffect(x: -1, y: 1)
                    .opacity(front ? 0 : 1)
            }
            .rotation3DEffect(.degrees(degrees), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
    }
}

/// A burst of small stars and dots from the middle, falling a little as
/// they fly and fading out over a second and a half: drawn by `Canvas` on
/// the display's own clock (`TimelineView`), with nothing kept. Draws
/// nothing until it starts, and stops its clock once it is over.
struct StarBurst: View {
    /// When it began; nil draws nothing.
    let start: Date?
    @State private var sparks = Spark.many(40)
    @State private var over = false

    var body: some View {
        TimelineView(.animation(paused: start == nil || over)) { timeline in
            Canvas { context, size in
                guard let start else { return }
                let age = timeline.date.timeIntervalSince(start)
                guard age >= 0, age < Spark.life else { return }
                let star = context.resolve(Image(systemName: "star.fill"))
                let middle = CGPoint(x: size.width / 2, y: size.height / 2)
                for spark in sparks {
                    var one = context
                    one.opacity = max(0, 1 - age / Spark.life)
                    let x = Double(middle.x) + cos(spark.angle) * spark.speed * age
                    let y = Double(middle.y) + sin(spark.angle) * spark.speed * age + Spark.fall * age * age / 2
                    one.translateBy(x: CGFloat(x), y: CGFloat(y))
                    one.rotate(by: .radians(spark.spin * age))
                    one.scaleBy(x: CGFloat(spark.size), y: CGFloat(spark.size))
                    if spark.round {
                        one.fill(Path(ellipseIn: CGRect(x: -4, y: -4, width: 8, height: 8)), with: .color(spark.color))
                    } else {
                        var shaded = star
                        shaded.shading = .color(spark.color)
                        one.draw(shaded, at: .zero)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: start) {
            guard start != nil else { return }
            over = false
            try? await Task.sleep(for: .seconds(Spark.life))
            over = true
        }
    }
}

/// One star of a burst: where it flies, how fast, how it spins.
private struct Spark {
    let angle: Double
    /// Points a second.
    let speed: Double
    /// Radians a second.
    let spin: Double
    let size: Double
    let round: Bool
    let color: Color

    /// How long a burst lasts, in seconds.
    static let life: TimeInterval = 1.6
    /// How fast they fall, in points a second, each second.
    static let fall: Double = 260

    static func many(_ count: Int) -> [Spark] {
        (0..<count).map { _ in
            Spark(
                angle: Double.random(in: 0..<(2 * Double.pi)),
                speed: Double.random(in: 160...420),
                spin: Double.random(in: -6...6),
                size: Double.random(in: 0.5...1.2),
                round: Bool.random(),
                color: [Color.orange, Color.yellow, Color.white].randomElement() ?? Color.orange
            )
        }
    }
}
