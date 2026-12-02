import Foundation

/// What the map shows, apart from how it is drawn (`docs/ui-v4-spec.md`,
/// §9a): the campus's places (`Campus.regions`, the copy of
/// web/regions.json), which cats live in each, where each cat's marker
/// stands, how each habitat glows, and the box that holds them all. No
/// MapKit here: the owner wants a map of the app's own design later, on
/// real places (E5 in docs/app-plan/08-milestones.md), and that replaces
/// `MapView.swift` alone. Which cats live where is each cat's `regionId`
/// from `GET /cats`, as in the web app's `web/social/map.js`. A cat's
/// place is never a point: its habitat glows around the place's middle,
/// and its marker stands beside it, where the drawing has room.
struct CampusMap: Equatable {
    /// The glows of one habitat, outermost first, in metres: three
    /// circles that fall off, so the edge looks soft.
    static let glows: [Double] = [45, 30, 16]

    /// How far from a place's middle its cats' markers stand when there
    /// are more than one, in metres: they stack, touching.
    static let ring = 22.0

    struct Habitat: Identifiable, Equatable {
        let region: Campus.Region
        /// Every cat that lives here, the highest grade first, then by
        /// name (`living` in web/social/map.js).
        let cats: [Cat]

        var id: String { region.id }

        /// The cats with a marker: those with a photo. A cat with no
        /// cover has none (a marker is its photo).
        var pinned: [Cat] {
            cats.filter { $0.cover != nil }
        }
    }

    /// A cat's marker: the cat, and where it stands, beside its habitat's
    /// middle.
    struct Pin: Identifiable, Equatable {
        let cat: Cat
        let habitat: String
        let lat: Double
        let lon: Double

        var id: String { cat.id }
    }

    /// Every place of the copy, in the file's order, with its cats. A cat
    /// whose `regionId` is none of them (none, or an id this app does not
    /// know) is in no habitat.
    let habitats: [Habitat]
    /// Every cat read, for the card of one in no habitat.
    let cats: [Cat]

    init(cats: [Cat], regions: [Campus.Region] = Campus.regions) {
        habitats = regions.map { region in
            Habitat(region: region, cats: CampusMap.living(cats.filter { $0.regionId == region.id }))
        }
        self.cats = cats
    }

    func habitat(_ id: String?) -> Habitat? {
        habitats.first { $0.id == id }
    }

    func cat(_ id: String?) -> Cat? {
        cats.first { $0.id == id }
    }

    /// The habitats with someone living there: only those glow.
    var lived: [Habitat] {
        habitats.filter { !$0.cats.isEmpty }
    }

    /// Every marker: one cat alone stands at its habitat's middle; more
    /// stand around it, on a ring, in the habitat's order.
    var pins: [Pin] {
        lived.flatMap { habitat -> [Pin] in
            let pinned = habitat.pinned
            return pinned.indices.map { index -> Pin in
                let spot = CampusMap.spot(index, of: pinned.count, around: habitat.region)
                return Pin(cat: pinned[index], habitat: habitat.id, lat: spot.lat, lon: spot.lon)
            }
        }
    }

    /// The `index`th of `count` places on the ring around a region's
    /// middle, the first to the north, clockwise; the middle itself for
    /// one alone.
    static func spot(_ index: Int, of count: Int, around region: Campus.Region) -> (lat: Double, lon: Double) {
        guard count > 1 else { return (region.lat, region.lon) }
        let metresPerDegree = 111_320.0
        let angle = 2 * Double.pi * Double(index) / Double(count)
        let north = ring * cos(angle)
        let east = ring * sin(angle)
        return (
            region.lat + north / metresPerDegree,
            region.lon + east / (metresPerDegree * cos(region.lat * .pi / 180))
        )
    }

    /// The web app's order: grade, then name; a cat with no name first.
    static func living(_ cats: [Cat]) -> [Cat] {
        cats.sorted { a, b in
            let (x, y) = (a.gpa ?? 0, b.gpa ?? 0)
            if x != y {
                return x > y
            }
            return (a.name ?? "").localizedCompare(b.name ?? "") == .orderedAscending
        }
    }

    /// A box on the globe, in degrees.
    struct Box: Equatable {
        let south: Double
        let west: Double
        let north: Double
        let east: Double

        var midLat: Double { (south + north) / 2 }
        var midLon: Double { (west + east) / 2 }
        var latSpan: Double { north - south }
        var lonSpan: Double { east - west }
    }

    /// The smallest box that holds each place's whole circle; nil for no
    /// places. A metre is a smaller part of a degree of longitude away
    /// from the equator.
    static func box(around regions: [Campus.Region]) -> Box? {
        guard !regions.isEmpty else { return nil }
        let metresPerDegree = 111_320.0
        var box = (south: 90.0, west: 180.0, north: -90.0, east: -180.0)
        for region in regions {
            let dLat = region.radiusM / metresPerDegree
            let dLon = region.radiusM / (metresPerDegree * cos(region.lat * .pi / 180))
            box.south = min(box.south, region.lat - dLat)
            box.north = max(box.north, region.lat + dLat)
            box.west = min(box.west, region.lon - dLon)
            box.east = max(box.east, region.lon + dLon)
        }
        return Box(south: box.south, west: box.west, north: box.north, east: box.east)
    }
}

/// The map page's words: the web app's where it has them (`map.title`
/// and `cat.showOnMap` in web/i18n/en.json), the design's for the rest
/// (§9a), each in one place. A Linux test holds the web app's ones to
/// en.json.
enum MapWords {
    static let title = "BGU campus"
    static let showOnMap = "Show on map"
    static let placeholder = "These places are stand-ins until the real ones are set."
    static let failed = "The cats could not be loaded."
    /// Before the chosen cat's name on the filter pill.
    static let cat = "🐱"
    /// The filter pill's ✕.
    static let everyCat = "Show every cat"
    /// The locate-me circle.
    static let locate = "Show where I am"

    /// The card's line: "Seen 2 hr. ago".
    static func seen(_ age: String) -> String {
        "Seen \(age)"
    }
}

/// The map's state: the cats, read once when it opens (`GET /cats`, the
/// gallery's call; no new one), and the cat chosen, whose habitat glows
/// and whose card is up. The trail says that the map opened, that a cat
/// was chosen or every cat shown, never which, nor a cat's name.
@MainActor
final class MapModel: ObservableObject {
    enum Phase {
        case loading
        case loaded
        case failed(String)
    }

    @Published private(set) var map = CampusMap(cats: [])
    @Published private(set) var phase: Phase = .loading
    /// The chosen cat's id; nil: every cat alike, no card.
    @Published private(set) var chosen: String?

    private let world: World
    private var opened = false
    private var reading = false

    /// `catId`: the cat to open on (the page it was opened from), or nil
    /// for every cat.
    init(world: World, catId: String?) {
        self.world = world
        chosen = catId
    }

    /// The chosen cat, once the cats are read and if it is among them.
    var cat: Cat? {
        map.cat(chosen)
    }

    func open() async {
        guard !opened else { return }
        opened = true
        world.trail.mark("map: opened")
        await refresh()
    }

    func refresh() async {
        guard !reading else { return }
        reading = true
        defer { reading = false }
        if case .failed = phase {
            phase = .loading
        }
        do {
            let list = try await world.backend.catList()
            map = CampusMap(cats: list.cats)
            phase = .loaded
        } catch {
            // A sign-in that ended is the session's to say.
            if FeedModel.signInEnded(error) { return }
            if case .loaded = phase { return }
            phase = .failed((error as? ApiError)?.message ?? "Try again.")
        }
    }

    /// A cat chosen (a marker tapped), or nil (the ✕, or the empty map).
    func choose(_ id: String?) {
        guard id != chosen else { return }
        chosen = id
        world.trail.mark(id == nil ? "map: every cat" : "map: a cat")
    }
}
