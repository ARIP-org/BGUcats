import SwiftUI

/// The cats' gallery (`docs/ui-v4-spec.md`, §6; Figma `50:318`, `57:1230`):
/// every campus cat (`GET /cats`) in two columns of photos of different
/// heights, the name alone under each, the shortest column filled first
/// (`Masonry`). Pushed from Feed's leading circle, so the tab bar stays.
/// The row at the top is the system's bar: its back circle, the "Search"
/// pill, and a circle that is the sort, the system's menu with the
/// chosen sort checked. Fifty cats is one answer, so they are sorted and
/// searched on the phone, as the API's own note says. Above the masonry,
/// today's cat of the day (the owner, 2026-12-02: it is back), while
/// nothing is searched. A photo opens the cat's page on the same stack,
/// and coming back finds the gallery as it was left. No map here: it opens
/// from a cat's page. At the top, the system's segmented control switches
/// to the member's collection (`CollectionGrid`): every cat as a slot,
/// filled once met, in a fixed order, so the sort is hidden there.
struct CatsView: View {
    let world: World
    let session: Session
    @StateObject private var model: CatsModel
    @StateObject private var collection: CollectionModel
    @State private var search = ""
    /// All cats, or the member's collection: all cats from Feed's circle,
    /// the collection from the camera's (Home.swift).
    @State private var showing: CatsShowing
    /// Nil until chosen: the first of `offered`, "Most met".
    @State private var sort: CatSort?
    @FocusState private var searching: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Pushed on Feed's stack (the design's gallery circle), it is a page
    /// of that stack, with no stack of its own.
    let embedded: Bool

    init(world: World, session: Session, embedded: Bool = false, showing: CatsShowing = .all) {
        self.world = world
        self.session = session
        self.embedded = embedded
        _showing = State(initialValue: showing)
        _model = StateObject(wrappedValue: CatsModel(world: world))
        _collection = StateObject(wrappedValue: CollectionModel(world: world, session: session))
    }

    var body: some View {
        if embedded {
            gallery
        } else {
            NavigationStack {
                gallery
                    .navigationDestination(for: CatRoute.self) { route in
                        CatView(world: world, session: session, catId: route.id)
                    }
            }
        }
    }

    private var gallery: some View {
        content
            // The bar's name, for the back button of the page above and
            // for VoiceOver; the pill stands where it would be drawn.
            .navigationTitle("Cats")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    searchPill
                }
                // The collection keeps its slots in place: nothing to sort.
                if showing == .all {
                    ToolbarItem(placement: .topBarTrailing) {
                        sortMenu
                    }
                }
            }
            .task {
                await model.open()
            }
    }

    /// The design's spring, or a short cross-fade with Reduce Motion.
    private var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.86)
    }

    private var words: String {
        search.trimmingCharacters(in: .whitespaces)
    }

    private var chosenSort: CatSort {
        let offered = CatSort.offered(for: model.cats)
        if let sort, offered.contains(sort) {
            return sort
        }
        return offered[0]
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView("Loading…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let why):
            ContentUnavailableView {
                Label("The cats could not be loaded.", systemImage: "wifi.exclamationmark")
            } description: {
                Text(why)
            } actions: {
                Button("Try again") {
                    Task { await model.refresh() }
                }
                .buttonStyle(.glassProminent)
                .accessibilityIdentifier("cats.retry")
            }
        case .loaded:
            let shown = CatSort.sorted(model.cats, by: chosenSort, search: words)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    showingPicker
                    if showing == .collected {
                        // Read each time it shows: back from a cat's page,
                        // from Scan's camera, or from another tab.
                        CollectionGrid(world: world, cats: model.cats, search: words, collection: collection)
                            .task {
                                await readCollection()
                            }
                    } else {
                        // The cat of the day while nothing is searched: a
                        // search is for one cat, and this is not it.
                        if words.isEmpty, let today = model.catOfTheDay {
                            CatOfTheDay(cat: today, photos: world.photos)
                        }
                        Masonry(columns: 2, spacing: 12) {
                            ForEach(shown) { cat in
                                NavigationLink(value: CatRoute(id: cat.id)) {
                                    CatTile(cat: cat, photos: world.photos)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("gallery.\(cat.id)")
                            }
                        }
                        .animation(motion, value: shown.map(\.id))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollMovesTabBar()
            .overlay {
                if shown.isEmpty {
                    if words.isEmpty {
                        ContentUnavailableView("No cats yet.", systemImage: "cat")
                    } else {
                        ContentUnavailableView(
                            "No cat called “\(words)”.",
                            systemImage: "magnifyingglass"
                        )
                        .accessibilityIdentifier("cats.none")
                    }
                }
            }
            .refreshable {
                // A pull reads anew, never what the start read ahead.
                world.backend.forgetReadAhead()
                await model.refresh()
                if showing == .collected {
                    await collection.refresh()
                }
            }
        }
    }

    /// All cats or the collection: the system's segmented control.
    private var showingPicker: some View {
        Picker(CollectionWords.showing, selection: $showing) {
            ForEach(CatsShowing.allCases) { option in
                Text(option.words).tag(option)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("cats.showing")
    }

    /// The member's cats met; and the list again when they met one it does
    /// not hold yet (a new cat approved since it was read).
    private func readCollection() async {
        await collection.refresh()
        if let met = collection.met, CatCollection.newer(met, than: model.cats) {
            await model.refresh()
        }
    }

    /// "Search": the cats whose name holds the words, on the phone. The
    /// bar's middle is not a button, so it is given the design's glass.
    private var searchPill: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search", text: $search)
                .focused($searching)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityLabel("Search cats")
                .accessibilityIdentifier("cats.search")
            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
                .accessibilityIdentifier("cats.search.clear")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, search.isEmpty ? 14 : 6)
        .frame(width: 236, height: 44)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    /// The system's menu on a circle: the design's four sorts, the chosen
    /// one checked. On iOS 26 the menu is glass by itself.
    private var sortMenu: some View {
        Menu {
            Picker("Sort cats by", selection: Binding(get: { chosenSort }, set: { sort = $0 })) {
                ForEach(CatSort.offered(for: model.cats)) { option in
                    Text(option.words).tag(option)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label("Sort cats", systemImage: "arrow.up.arrow.down")
        }
        .accessibilityIdentifier("cats.sort")
    }
}

/// Where a stack goes: a cat's page.
struct CatRoute: Hashable {
    let id: String
}

/// The design's ways to sort the gallery (§6, `57:1230`), in its order and
/// with its words.
enum CatSort: String, CaseIterable, Identifiable {
    case met, seen, gpa, name

    var id: String { rawValue }

    var words: String {
        switch self {
        case .met: "Most met"
        case .seen: "Recently seen"
        case .gpa: "Highest GPA"
        case .name: "Name"
        }
    }

    /// "Highest GPA" only when there are grades: the server sends none
    /// with the `gpa` flag off, and a sort by nothing would look broken.
    static func offered(for cats: [Cat]) -> [CatSort] {
        cats.contains { $0.gpa != nil } ? allCases : allCases.filter { $0 != .gpa }
    }

    /// The cats whose name holds the words, in this order. A tie goes to
    /// the cat seen last, as in the web app. "Most met" counts the
    /// meetings people shared, its posts: the API sends no other count of
    /// a cat's meetings.
    static func sorted(_ cats: [Cat], by sort: CatSort, search: String) -> [Cat] {
        let found = search.isEmpty ? cats : cats.filter { ($0.name ?? "").localizedCaseInsensitiveContains(search) }
        func seen(_ a: Cat, _ b: Cat) -> Bool {
            (a.lastSeenAt ?? .distantPast) > (b.lastSeenAt ?? .distantPast)
        }
        return found.sorted { a, b in
            switch sort {
            case .met:
                let (x, y) = (a.posts ?? 0, b.posts ?? 0)
                return x != y ? x > y : seen(a, b)
            case .seen:
                return seen(a, b)
            case .gpa:
                let (x, y) = (a.gpa ?? 0, b.gpa ?? 0)
                return x != y ? x > y : seen(a, b)
            case .name:
                // A cat with no name comes after every named one.
                switch (a.name, b.name) {
                case let (x?, y?): return x.localizedCaseInsensitiveCompare(y) == .orderedAscending
                case (.some, nil): return true
                default: return false
                }
            }
        }
    }
}

/// Columns of equal width, each view put in the shortest so far, top to
/// bottom: the gallery's masonry. A view is as tall as it says it is at
/// the column's width.
struct Masonry: Layout {
    var columns = 2
    var spacing: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 360
        let frames = place(subviews, width: width)
        let bottom = frames.map(\.maxY).max() ?? 0
        return CGSize(width: width, height: bottom)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = place(subviews, width: bounds.width)
        for (index, subview) in subviews.enumerated() {
            let frame = frames[index]
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: frame.width, height: frame.height)
            )
        }
    }

    /// Where each view goes, in order: the shortest column, the leading
    /// one on a tie.
    private func place(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        let count = max(columns, 1)
        let column = max((width - spacing * CGFloat(count - 1)) / CGFloat(count), 0)
        var heights = [CGFloat](repeating: 0, count: count)
        var frames: [CGRect] = []
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: column, height: nil))
            var shortest = 0
            for index in heights.indices where heights[index] < heights[shortest] {
                shortest = index
            }
            frames.append(CGRect(x: CGFloat(shortest) * (column + spacing), y: heights[shortest], width: column, height: size.height))
            heights[shortest] += size.height + spacing
        }
        return frames
    }
}

@MainActor
final class CatsModel: ObservableObject {
    enum Phase {
        case loading
        case loaded
        case failed(String)
    }

    @Published private(set) var cats: [Cat] = []
    /// Today's cat (`GET /cats`' `catOfTheDay`), one of `cats`; nil when
    /// the server named none.
    @Published private(set) var catOfTheDay: Cat?
    @Published private(set) var phase: Phase = .loading

    private let world: World
    private var opened = false
    private var reading = false

    init(world: World) {
        self.world = world
    }

    /// The first read. Coming back to the page reads nothing again:
    /// pulling down does.
    func open() async {
        guard !opened else { return }
        opened = true
        await refresh()
    }

    func refresh() async {
        guard !reading else { return }
        reading = true
        defer { reading = false }
        if cats.isEmpty {
            phase = .loading
        }
        do {
            let list = try await world.backend.catList()
            cats = list.cats
            catOfTheDay = list.cats.first { $0.id == list.catOfTheDay }
            phase = .loaded
            world.trail.mark("cats: \(list.cats.count) listed")
        } catch {
            // A sign-in that ended is the session's to say.
            if FeedModel.signInEnded(error) { return }
            // What is on screen stays if there is something.
            if cats.isEmpty {
                phase = .failed((error as? ApiError)?.message ?? "Try again.")
            }
        }
    }
}

/// Today's cat, above the masonry: its heading, its larger picture and
/// its name, the picture and the name one link to its page. No place
/// under it (§1).
private struct CatOfTheDay: View {
    let cat: Cat
    let photos: Photos

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Cat of the day")
                .font(.headline)
            NavigationLink(value: CatRoute(id: cat.id)) {
                VStack(alignment: .leading, spacing: 8) {
                    Color.clear
                        .aspectRatio(16.0 / 10.0, contentMode: .fit)
                        .overlay {
                            PhotoView(url: cat.coverMedium ?? cat.cover, photos: photos, preview: cat.cover)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                    Text(cat.shownName)
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("cats.today")
        }
    }
}

/// One cat in the masonry: its photo, corner radius 20, and its name
/// alone. The photo's shape is the cat's own (`CatTile.aspect`), so the
/// columns differ in height and keep it when the sort moves the tile. The
/// small cover is drawn first, often read already, and the larger one
/// over it when it comes.
private struct CatTile: View {
    let cat: Cat
    let photos: Photos

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(CatTile.aspect(cat.id), contentMode: .fit)
                .overlay {
                    PhotoView(url: cat.coverMedium ?? cat.cover, photos: photos, preview: cat.cover)
                }
                .clipShape(RoundedRectangle(cornerRadius: 20))
            Text(cat.shownName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 4)
        }
        .contentShape(Rectangle())
    }

    /// Width over height, one of four, the same for a cat on every
    /// launch: the API sends no photo's size, and a grid of squares is
    /// not the design's masonry.
    static func aspect(_ id: String) -> CGFloat {
        let shapes: [CGFloat] = [4.0 / 5.0, 1.0, 3.0 / 4.0, 5.0 / 6.0]
        let seed = id.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return shapes[seed % shapes.count]
    }
}
