import Foundation

/// What the map shows, apart from how it is drawn: the campus's places
/// (`Campus.regions`, the copy of web/regions.json), which cats live in
/// each, and the box that holds them all. No MapKit here: the owner wants
/// a map of the app's own design later, on real places (E5 in
/// docs/app-plan/08-milestones.md), and that replaces `MapView.swift`
/// alone. Which cats live where is each cat's `regionId` from `GET /cats`,
/// as in the web app's `web/social/map.js`.
struct CampusMap: Equatable {
    /// At most this many cats of one habitat stand on the map itself; its
    /// sheet lists every one (`PINS` in web/social/map.js).
    static let pins = 3

    struct Habitat: Identifiable, Equatable {
        let region: Campus.Region
        /// Every cat that lives here, the highest grade first, then by
        /// name (`living` in web/social/map.js).
        let cats: [Cat]

        var id: String { region.id }

        /// The cats on the map: the first three with a cover. A cat with
        /// no cover is not a pin; the sheet still lists it.
        var pinned: [Cat] {
            Array(cats.filter { $0.cover != nil }.prefix(CampusMap.pins))
        }
    }

    /// One a place, in the file's order. A cat whose `regionId` is none of
    /// them (none, or an id this app does not know) is in no habitat.
    let habitats: [Habitat]

    init(cats: [Cat], regions: [Campus.Region] = Campus.regions) {
        habitats = regions.map { region in
            Habitat(region: region, cats: CampusMap.living(cats.filter { $0.regionId == region.id }))
        }
    }

    func habitat(_ id: String?) -> Habitat? {
        habitats.first { $0.id == id }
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

/// The map page's words: the web app's where it has them (`map.*` and
/// `cat.showOnMap` in web/i18n/en.json), the planner's draft for the rest
/// (#188), each in one place. A Linux test holds the web app's ones to
/// en.json.
enum MapWords {
    static let title = "BGU campus"
    static let habitat = "Habitat"
    static let showOnMap = "Show on map"
    /// The Cats tab's button.
    static let campusMap = "Campus map"
    static let nobody = "No named cats here yet. Spotted one? Scan it."
    static let placeholder = "These places are stand-ins until the real ones are set."
    static let hint = "Tap a place to see who lives there"
    static let close = "Back to the whole campus"
    static let failed = "The cats could not be loaded."

    /// `map.livesHere`.
    static func livesHere(_ count: Int) -> String {
        count == 1 ? "\(count) cat lives here" : "\(count) cats live here"
    }

    /// A grade, as the cat's page writes it.
    static func grade(_ gpa: Double) -> String {
        "GPA " + String(format: "%.1f", gpa)
    }
}

/// The map's state: the cats, read once when it opens (`GET /cats`, the
/// call the Cats tab makes; no new one), and which habitat is chosen. The
/// trail says that the map opened and that a habitat was chosen, never
/// which, nor a cat's name.
@MainActor
final class MapModel: ObservableObject {
    enum Phase {
        case loading
        case loaded
        case failed(String)
    }

    @Published private(set) var map = CampusMap(cats: [])
    @Published private(set) var phase: Phase = .loading
    @Published private(set) var chosen: String?

    private let world: World
    private var opened = false
    private var reading = false

    /// `regionId`: the habitat to open on (a cat's own place), or nil for
    /// the whole campus. An id that is not a place opens the campus.
    init(world: World, regionId: String?) {
        self.world = world
        chosen = Campus.regions.contains { $0.id == regionId } ? regionId : nil
    }

    var habitat: CampusMap.Habitat? {
        map.habitat(chosen)
    }

    func open() async {
        guard !opened else { return }
        opened = true
        world.trail.mark("map: opened")
        if chosen != nil {
            world.trail.mark("map: a habitat")
        }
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

    /// A habitat chosen, or nil for the whole campus again.
    func choose(_ id: String?) {
        guard id != chosen else { return }
        chosen = id
        if id != nil {
            world.trail.mark("map: a habitat")
        }
    }
}
