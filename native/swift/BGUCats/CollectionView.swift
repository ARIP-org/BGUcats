import SwiftUI

/// What the cats' gallery shows, chosen with the system's segmented control
/// above it: every cat, or the member's collection (the owner, 2026-12-02:
/// "like Pokémon Go, you collect the cats you met").
enum CatsShowing: String, CaseIterable, Identifiable {
    case all, collected

    var id: String { rawValue }

    var words: String {
        switch self {
        case .all: CollectionWords.all
        case .collected: CollectionWords.collected
        }
    }
}

/// Every word of the collection, in one place.
enum CollectionWords {
    static let all = "All cats"
    static let collected = "Collected"
    /// The segmented control's name, for VoiceOver.
    static let showing = "Show"
    /// A slot not filled yet, in place of the cat's name.
    static let unknown = "?"
    static let notMet = "A cat not met yet"
    static let hint = "Meet this cat to collect it."
    static let failed = "Your collection could not be loaded."
    static let retry = "Try again"

    /// "3 of 50 cats": the cats met, of every cat listed.
    static func count(_ met: Int, of all: Int) -> String {
        "\(met) of \(all) \(all == 1 ? "cat" : "cats")"
    }

    /// "met 3×", under a met cat's name.
    static func met(_ times: Int) -> String {
        "met \(times)×"
    }

    /// What VoiceOver hears for a met cat: "Hummus, met 3 times".
    static func spoken(_ name: String, times: Int) -> String {
        "\(name), met \(times) \(times == 1 ? "time" : "times")"
    }
}

/// The collection as it is drawn: one slot for every cat of `GET /cats`,
/// filled once the member met it (`GET /me/cats`). Nothing is counted on
/// the phone: a slot is filled when the server says the cat was met.
enum CatCollection {
    struct Slot: Identifiable, Equatable {
        let cat: Cat
        /// Nil: not met yet, a "?".
        let met: Met?

        var id: String { cat.id }
    }

    /// Every cat whose name holds the words, in the order the campus got
    /// them (the oldest first, then by id), whatever the gallery's sort: a
    /// slot keeps its place and fills where it stands, as in a Pokédex.
    static func slots(_ cats: [Cat], met: [String: Met], search: String) -> [Slot] {
        let found = search.isEmpty ? cats : cats.filter { ($0.name ?? "").localizedCaseInsensitiveContains(search) }
        return found
            .sorted { a, b in
                switch (a.firstSeenAt, b.firstSeenAt) {
                case let (x?, y?) where x != y: return x < y
                case (.some, nil): return true
                case (nil, .some): return false
                default: return a.id < b.id
                }
            }
            .map { Slot(cat: $0, met: met[$0.id]) }
    }

    /// How many of the cats listed the member met: the N of "N of M". A cat
    /// met that the list does not hold counts for nothing.
    static func collected(_ cats: [Cat], met: [String: Met]) -> Int {
        cats.filter { met[$0.id] != nil }.count
    }

    /// The answer names a cat the list does not hold: one added since the
    /// list was read, so the list is read again.
    static func newer(_ met: [String: Met], than cats: [Cat]) -> Bool {
        let listed = Set(cats.map(\.id))
        return met.keys.contains { !listed.contains($0) }
    }
}

/// The cats the member met (`GET /me/cats`), read each time the collection
/// shows and pulled to refresh. A cat met a moment ago fills its slot once
/// the server has counted it: a second or two after its pick is sent.
@MainActor
final class CollectionModel: ObservableObject {
    /// By cat id; nil until the first answer.
    @Published private(set) var met: [String: Met]?
    /// Why the read failed while nothing was read before it.
    @Published private(set) var failed: String?

    private let world: World
    /// Who is signed in when it is read: whose collection the phone's
    /// memory of it is (Unlock.swift). The home can make the gallery
    /// before anyone signs in.
    private let session: Session
    private var reading = false

    init(world: World, session: Session) {
        self.world = world
        self.session = session
    }

    func refresh() async {
        guard !reading else { return }
        reading = true
        defer { reading = false }
        if met == nil {
            failed = nil
        }
        do {
            let read = try await world.backend.meCats()
            met = read
            // What Scan tells a first meeting by, read here too.
            CollectionMemory.shared.learn(read, member: session.me?.userId)
            failed = nil
            world.trail.mark("collection: \(read.count) met")
        } catch {
            // A sign-in that ended is the session's to say.
            if FeedModel.signInEnded(error) { return }
            // What is on screen stays if there is something.
            if met == nil {
                failed = (error as? ApiError)?.message ?? "Try again."
            }
        }
    }
}

/// The collection, under the gallery's control: "N of M cats", then every
/// campus cat as a square card, in the order the campus got them. A cat
/// met is in colour with its name and "met N×", and opens its page on the
/// gallery's stack; one not met yet is its photo greyed with "?" for a
/// name, and a tap says how to collect it. Three columns, two at the
/// largest text sizes. Read again each time it shows, and when the upload
/// queue goes quiet (a cat just met: its pick has gone).
struct CollectionGrid: View {
    let world: World
    let cats: [Cat]
    /// The gallery's search: the cats whose name holds it.
    let search: String
    @ObservedObject var collection: CollectionModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
            count: typeSize.isAccessibilitySize ? 2 : 3
        )
    }

    /// The design's spring, or a short cross-fade with Reduce Motion.
    private var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.86)
    }

    var body: some View {
        content
            .background {
                QueueQuiet(outbox: world.outbox) {
                    // The server counts the pick a moment after it lands.
                    Task {
                        try? await Task.sleep(for: .seconds(4))
                        await collection.refresh()
                    }
                }
            }
    }

    @ViewBuilder private var content: some View {
        if let met = collection.met {
            VStack(alignment: .leading, spacing: 12) {
                if !cats.isEmpty {
                    Text(CollectionWords.count(CatCollection.collected(cats, met: met), of: cats.count))
                        .font(.headline)
                        .accessibilityIdentifier("collection.count")
                    // How far along, as a bar: the same numbers, so
                    // VoiceOver hears them once, in the words above.
                    ProgressView(value: Double(CatCollection.collected(cats, met: met)), total: Double(cats.count))
                        .tint(.orange)
                        .animation(motion, value: met)
                        .accessibilityHidden(true)
                }
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(CatCollection.slots(cats, met: met, search: search)) { slot in
                        if let times = slot.met {
                            NavigationLink(value: CatRoute(id: slot.cat.id)) {
                                MetSlot(cat: slot.cat, met: times, photos: world.photos, fresh: CollectionMemory.shared.isFresh(slot.cat.id))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(CollectionWords.spoken(slot.cat.shownName, times: times.encounters))
                            .accessibilityIdentifier("collection.\(slot.cat.id)")
                            // Seen: a cat unlocked on this phone shines here
                            // once, the first time its slot is filled.
                            .onAppear {
                                CollectionMemory.shared.seen(slot.cat.id)
                            }
                        } else {
                            UnmetSlot(cat: slot.cat, photos: world.photos)
                        }
                    }
                }
                .animation(motion, value: met)
            }
        } else if let why = collection.failed {
            ContentUnavailableView {
                Label(CollectionWords.failed, systemImage: "wifi.exclamationmark")
            } description: {
                Text(why)
            } actions: {
                Button(CollectionWords.retry) {
                    Task { await collection.refresh() }
                }
                .buttonStyle(.glassProminent)
                .accessibilityIdentifier("collection.retry")
            }
        } else {
            ProgressView("Loading…")
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
        }
    }
}

/// A cat met: its photo in colour, corner radius 20, its name and "met N×".
/// The gallery's own covers, so the photos are often in memory already.
/// A cat unlocked on this phone shines once, the first time it is seen
/// here.
private struct MetSlot: View {
    let cat: Cat
    let met: Met
    let photos: Photos
    /// Unlocked on this phone and not seen in the collection since.
    var fresh = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PhotoView(url: cat.coverMedium ?? cat.cover, photos: photos, preview: cat.cover)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .modifier(Shine(playing: fresh))
            VStack(alignment: .leading, spacing: 0) {
                Text(cat.shownName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(CollectionWords.met(met.encounters))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
        }
        .contentShape(Rectangle())
    }
}

/// A light that crosses a slot's photo once, with a ring of the tint and a
/// small lift: a cat unlocked on this phone, seen in the collection for the
/// first time since. With Reduce Motion, the ring alone comes and goes.
private struct Shine: ViewModifier {
    let playing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The light is in place, before the photo.
    @State private var armed = false
    /// Where the light is: from before the photo (-1) to past it (1).
    @State private var across: CGFloat = -1
    @State private var lit = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if armed && !reduceMotion {
                    GeometryReader { space in
                        LinearGradient(colors: [.clear, Color.white.opacity(0.7), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: space.size.width * 0.45, height: space.size.height * 1.6)
                            .rotationEffect(.degrees(18))
                            .offset(x: across * space.size.width)
                            .frame(width: space.size.width, height: space.size.height)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(Color.orange, lineWidth: 3)
                    .opacity(lit ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .scaleEffect(lit && !reduceMotion ? 1.04 : 1)
            .task {
                guard playing else { return }
                armed = true
                // Once the grid has settled, and the light is in place.
                try? await Task.sleep(for: .milliseconds(350))
                withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.35, dampingFraction: 0.6)) {
                    lit = true
                }
                if !reduceMotion {
                    withAnimation(.easeInOut(duration: 0.9)) {
                        across = 1
                    }
                }
                try? await Task.sleep(for: .seconds(1.2))
                withAnimation(.easeOut(duration: 0.4)) {
                    lit = false
                }
                try? await Task.sleep(for: .milliseconds(400))
                armed = false
            }
    }
}

/// A slot not filled yet, as in a Pokédex: the cat's photo greyed and
/// faint, and "?" where its name would be. A tap says, in a small
/// popover, how to fill it.
private struct UnmetSlot: View {
    let cat: Cat
    let photos: Photos
    @State private var hinted = false

    var body: some View {
        Button {
            hinted = true
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                PhotoView(url: cat.coverMedium ?? cat.cover, photos: photos, preview: cat.cover)
                    .grayscale(1)
                    .opacity(0.35)
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                Text(CollectionWords.unknown)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(CollectionWords.notMet)
        .accessibilityHint(CollectionWords.hint)
        .accessibilityIdentifier("collection.\(cat.id)")
        .popover(isPresented: $hinted) {
            Text(CollectionWords.hint)
                .font(.subheadline)
                .padding()
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// Hears the upload queue go quiet: the photos of an encounter are in, and
/// its pick goes with them. Draws nothing, so the grid is not drawn again
/// at every step of an upload.
private struct QueueQuiet: View {
    @ObservedObject var outbox: Outbox
    let quiet: () -> Void

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onChange(of: outbox.busy) { was, now in
                if was && !now {
                    quiet()
                }
            }
    }
}
