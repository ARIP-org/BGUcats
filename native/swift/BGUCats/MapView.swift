import CoreLocation
import MapKit
import SwiftUI

/// The map (`docs/ui-v4-spec.md`, §9a; Figma `58:1289`): Apple's map,
/// muted, with no points of interest and none of its controls (its
/// attribution and Legal link stay), and the cats over it. A thin layer
/// over `MapModel` and `CampusMap`, which hold what it shows. Each
/// habitat is a soft orange glow, three circles of falling strength at a
/// place's middle (never a point, never a name), strong for the chosen
/// cat's, faint for the rest. Each cat is a marker, its photo in a
/// circle: the chosen one 58 pt with an orange ring, the others smaller
/// and fainter. The system's bar: back, the filter pill with the chosen
/// cat's name and ✕ (every cat), and the locate-me circle, which shows
/// the system's blue dot only once it is tapped. At the bottom the
/// chosen cat's card, which opens its page; another marker swaps it, the
/// empty map hides it.
///
/// Where the phone is stays on the phone: nothing of it is kept or sent,
/// and the system asks for it (with the sentence Scan asks with) only
/// when the member taps locate-me. A Linux test holds this file to that.
struct MapView: View {
    let world: World
    let session: Session
    @StateObject private var model: MapModel
    @State private var camera: MapCameraPosition
    /// A cat opened from the card.
    @State private var cat: CatRoute?
    /// The member tapped locate-me: the blue dot is on.
    @State private var locating = false
    /// Asks for the phone's place, made only when locate-me is tapped.
    @State private var locator: CLLocationManager?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `catId`: the cat to open on, chosen; nil for every cat.
    init(world: World, session: Session, catId: String?) {
        self.world = world
        self.session = session
        _model = StateObject(wrappedValue: MapModel(world: world, catId: catId))
        _camera = State(initialValue: MapView.camera(on: nil))
    }

    var body: some View {
        Map(position: $camera, selection: chosen) {
            ForEach(model.map.lived) { habitat in
                let strong = habitat.id == model.cat?.regionId
                ForEach(Array(CampusMap.glows.enumerated()), id: \.offset) { step, radius in
                    MapCircle(center: MapView.point(habitat.region.lat, habitat.region.lon), radius: radius)
                        .foregroundStyle(Color.orange.opacity(MapView.glow(step, strong: strong)))
                }
            }
            ForEach(model.map.pins) { pin in
                Annotation(pin.cat.shownName, coordinate: MapView.point(pin.lat, pin.lon), anchor: .center) {
                    CatMarker(cat: pin.cat, chosen: pin.cat.id == model.chosen, faint: model.chosen != nil && pin.cat.id != model.chosen, photos: world.photos)
                }
                .annotationTitles(.hidden)
                .tag(pin.cat.id)
            }
            if locating {
                UserAnnotation()
            }
        }
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        // None of the map's own controls; its attribution and Legal
        // link are not controls, and stay.
        .mapControlVisibility(.hidden)
        .safeAreaInset(edge: .bottom) {
            bottom
        }
        .navigationTitle(MapWords.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let chosenCat = model.cat {
                ToolbarItem(placement: .principal) {
                    filterPill(chosenCat)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(MapWords.locate, systemImage: "location.fill") {
                    locate()
                }
                .accessibilityIdentifier("map.locate")
            }
        }
        .navigationDestination(item: $cat) { route in
            // The map is in the stack already: no map button again.
            CatView(world: world, session: session, catId: route.id, showsMap: false)
        }
        .task {
            await model.open()
            withAnimation(motion) {
                camera = MapView.camera(on: model.cat.flatMap { model.map.habitat($0.regionId)?.region })
            }
        }
    }

    /// The design's spring, or a short cross-fade with Reduce Motion.
    private var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.86)
    }

    /// The map's selection is the chosen cat: a marker tapped chooses it,
    /// the empty map tapped chooses none.
    private var chosen: Binding<String?> {
        Binding(get: { model.chosen }, set: { id in
            withAnimation(motion) {
                model.choose(id)
            }
        })
    }

    // MARK: The bar

    /// "🐱 Mitzi ✕": the chosen cat; ✕ shows every cat alike.
    private func filterPill(_ chosenCat: Cat) -> some View {
        HStack(spacing: 8) {
            Text(MapWords.cat)
                .accessibilityHidden(true)
            Text(chosenCat.shownName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .accessibilityIdentifier("map.filter")
            Button {
                withAnimation(motion) {
                    model.choose(nil)
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.bold))
                    .frame(width: 28, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(MapWords.everyCat)
            .accessibilityIdentifier("map.filter.clear")
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: 44)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    /// The system's blue dot, and the map on it: asked of the system the
    /// first time, never before the tap. Nothing of it is kept or sent.
    private func locate() {
        world.trail.mark("map: located")
        if locator == nil {
            let manager = CLLocationManager()
            manager.requestWhenInUseAuthorization()
            locator = manager
        }
        locating = true
        withAnimation(motion) {
            camera = .userLocation(fallback: camera)
        }
    }

    // MARK: The bottom

    /// The chosen cat's card; while the cats load, a spinner; a failure,
    /// what happened and Try again. Under it, while the places are
    /// stand-ins, one quiet line.
    private var bottom: some View {
        VStack(spacing: 8) {
            switch model.phase {
            case .loading:
                ProgressView()
                    .padding(14)
                    .glassEffect(.regular, in: .capsule)
            case .failed(let why):
                VStack(alignment: .leading, spacing: 8) {
                    Text(MapWords.failed)
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("map.failed")
                    Text(why)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Try again") {
                        Task { await model.refresh() }
                    }
                    .buttonStyle(.glassProminent)
                    .accessibilityIdentifier("map.retry")
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassEffect(.regular, in: .rect(cornerRadius: 28))
            case .loaded:
                if let chosenCat = model.cat {
                    card(chosenCat)
                        .id(chosenCat.id)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            if Campus.placeholder {
                Text(MapWords.placeholder)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .glassEffect(.regular, in: .capsule)
                    .accessibilityIdentifier("map.placeholder")
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    /// The chosen cat: its photo, its name, when it was last seen, and a
    /// chevron; the whole card opens its page.
    private func card(_ chosenCat: Cat) -> some View {
        Button {
            world.trail.mark("map: opened a cat")
            cat = CatRoute(id: chosenCat.id)
        } label: {
            HStack(spacing: 12) {
                PhotoView(url: chosenCat.cover, photos: world.photos)
                    .frame(width: 52, height: 52)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(chosenCat.shownName)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let seen = chosenCat.lastSeenAt {
                        Text(MapWords.seen(PostCard.age(of: seen, now: world.now())))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 28))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(cardLabel(chosenCat))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("map.card")
    }

    private func cardLabel(_ chosenCat: Cat) -> String {
        guard let seen = chosenCat.lastSeenAt else { return chosenCat.shownName }
        return "\(chosenCat.shownName), \(MapWords.seen(PostCard.age(of: seen, now: world.now())))"
    }

    // MARK: Drawing

    private static func point(_ lat: Double, _ lon: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    /// A glow's strength, outermost first: three steps up to the middle.
    private static func glow(_ step: Int, strong: Bool) -> Double {
        let steps = strong ? [0.14, 0.2, 0.3] : [0.05, 0.07, 0.1]
        return steps[min(max(step, 0), steps.count - 1)]
    }

    /// The whole campus with room around it, or one place with its
    /// neighbourhood, a little below the middle so the card leaves it in
    /// view.
    private static func camera(on region: Campus.Region?) -> MapCameraPosition {
        guard let box = CampusMap.box(around: region.map { [$0] } ?? Campus.regions) else {
            return .automatic
        }
        let room = region == nil ? 1.6 : 4.0
        let latSpan = box.latSpan * room
        let south = region == nil ? 0.0 : latSpan * 0.15
        return .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: box.midLat - south, longitude: box.midLon),
            span: MKCoordinateSpan(latitudeDelta: latSpan, longitudeDelta: box.lonSpan * room)
        ))
    }
}

/// A cat on the map: its photo in a circle. The chosen one 58 pt with a
/// 3 pt orange ring; the others 34 pt with a white ring, at 70 % while
/// another is chosen.
private struct CatMarker: View {
    let cat: Cat
    let chosen: Bool
    let faint: Bool
    let photos: Photos

    var body: some View {
        PhotoView(url: cat.cover, photos: photos)
            .frame(width: chosen ? 58 : 34, height: chosen ? 58 : 34)
            .clipShape(Circle())
            .overlay {
                Circle()
                    .stroke(chosen ? Color.orange : Color.white, lineWidth: chosen ? 3 : 2)
            }
            .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
            .opacity(faint ? 0.7 : 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(cat.shownName)
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(chosen ? .isSelected : [])
            .accessibilityIdentifier("map.cat.\(cat.id)")
    }
}

/// The small map on the Emergency case page (CaseView.swift, H7;
/// docs/ui-v4-spec.md, §9): a red pin at the place, and the phone's
/// accuracy as a circle when it was sent. Not interactive: "Open in Maps"
/// is the way to move around it. Here with the rest of what MapKit
/// draws. Like the map, it never shows or asks where this phone is: the
/// place is the case's.
struct CaseMap: View {
    let lat: Double
    let lon: Double
    /// Nil once the place was rounded: no circle.
    let accuracyM: Double?
    let pin: String

    var body: some View {
        let point = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        // Wide enough for the circle and the paths around it.
        let span = max((accuracyM ?? 100) * 6, 300)
        Map(
            initialPosition: .region(MKCoordinateRegion(center: point, latitudinalMeters: span, longitudinalMeters: span)),
            interactionModes: []
        ) {
            if let accuracyM {
                MapCircle(center: point, radius: accuracyM)
                    .stroke(Color.accentColor, lineWidth: 1.5)
                    .foregroundStyle(Color.accentColor.opacity(0.18))
            }
            Marker(pin, systemImage: "cat", coordinate: point)
                .tint(.red)
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
    }
}
