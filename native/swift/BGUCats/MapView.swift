import MapKit
import SwiftUI

/// The map (E5; the owner, 2026-11-30: Apple's map, not the web app's
/// drawn campus). A thin layer over `MapModel` and `CampusMap`, which hold
/// what it shows: each place is a circle at its middle and radius, with
/// its name and up to three of its cats as round photos, and a tap on one
/// opens its habitat's sheet below the map, as `web/social/map.js` has
/// it. The sheet opens a cat's page. The map's own gestures and controls;
/// light and dark follow the app's look by themselves.
///
/// It never shows where the phone is: no location of the phone, no button
/// for it, nothing asked. A Linux test holds this file to that.
struct MapView: View {
    let world: World
    let session: Session
    @StateObject private var model: MapModel
    @State private var camera: MapCameraPosition
    /// A cat opened from the sheet.
    @State private var cat: CatRoute?

    /// `regionId`: a cat's own place to open on, its sheet up; nil for the
    /// whole campus.
    init(world: World, session: Session, regionId: String?) {
        self.world = world
        self.session = session
        _model = StateObject(wrappedValue: MapModel(world: world, regionId: regionId))
        _camera = State(initialValue: MapView.camera(on: Campus.regions.first { $0.id == regionId }))
    }

    var body: some View {
        Map(position: $camera) {
            ForEach(model.map.habitats) { habitat in
                MapCircle(center: MapView.point(habitat.region), radius: habitat.region.radiusM)
                    .stroke(Color.accentColor, lineWidth: habitat.id == model.chosen ? 3 : 1.5)
                    .foregroundStyle(Color.accentColor.opacity(habitat.id == model.chosen ? 0.32 : 0.16))
                Annotation("", coordinate: MapView.point(habitat.region)) {
                    HabitatPin(habitat: habitat, chosen: habitat.id == model.chosen, photos: world.photos) {
                        choose(habitat.id)
                    }
                }
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .mapControls {
            MapCompass()
            MapScaleView()
        }
        .safeAreaInset(edge: .bottom) {
            sheet
        }
        .navigationTitle(MapWords.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $cat) { route in
            // The map is in the stack already: no "Show on map" again.
            CatView(world: world, session: session, catId: route.id, showsMap: false)
        }
        .task {
            await model.open()
        }
    }

    // MARK: The sheet below the map

    private var sheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let habitat = model.habitat {
                habitatSheet(habitat)
            } else {
                campusSheet
            }
            if Campus.placeholder {
                Text(MapWords.placeholder)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("map.placeholder")
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    /// Nothing chosen: the places, each a button, as well as on the map.
    private var campusSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(MapWords.hint)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("map.hint")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(model.map.habitats) { habitat in
                    Button {
                        choose(habitat.id)
                    } label: {
                        Text(habitat.region.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .accessibilityIdentifier("map.habitat.\(habitat.id)")
                }
            }
        }
    }

    /// A habitat: its name, how many cats live there, and each of them.
    private func habitatSheet(_ habitat: CampusMap.Habitat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(MapWords.habitat)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    Text(habitat.region.name)
                        .font(.title3.weight(.bold))
                        .accessibilityIdentifier("map.habitat.name")
                }
                Spacer()
                Button(MapWords.close, systemImage: "xmark") {
                    choose(nil)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .accessibilityIdentifier("map.close")
            }
            switch model.phase {
            case .loading:
                ProgressView("Loading…")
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
            case .loaded:
                if habitat.cats.isEmpty {
                    Text(MapWords.nobody)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("map.nobody")
                } else {
                    Text(MapWords.livesHere(habitat.cats.count))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("map.count")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(habitat.cats) { one in
                                Button {
                                    world.trail.mark("map: opened a cat")
                                    cat = CatRoute(id: one.id)
                                } label: {
                                    HabitatCat(cat: one, photos: world.photos)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("map.cat.\(one.id)")
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Drawing

    private func choose(_ id: String?) {
        model.choose(id)
        withAnimation {
            camera = MapView.camera(on: model.habitat?.region)
        }
    }

    private static func point(_ region: Campus.Region) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: region.lat, longitude: region.lon)
    }

    /// The whole campus with room around it, or one place with its
    /// neighbourhood, a little below the middle so the sheet leaves it in
    /// view.
    private static func camera(on region: Campus.Region?) -> MapCameraPosition {
        guard let box = CampusMap.box(around: region.map { [$0] } ?? Campus.regions) else {
            return .automatic
        }
        let room = region == nil ? 1.6 : 4.0
        let latSpan = box.latSpan * room
        let south = region == nil ? 0.0 : latSpan * 0.2
        return .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: box.midLat - south, longitude: box.midLon),
            span: MKCoordinateSpan(latitudeDelta: latSpan, longitudeDelta: box.lonSpan * room)
        ))
    }
}

/// A place on the map: up to three of its cats as round photos over its
/// name. A tap chooses it.
private struct HabitatPin: View {
    let habitat: CampusMap.Habitat
    let chosen: Bool
    let photos: Photos
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 4) {
                if !habitat.pinned.isEmpty {
                    HStack(spacing: -10) {
                        ForEach(habitat.pinned) { cat in
                            PhotoView(url: cat.cover, photos: photos)
                                .frame(width: 38, height: 38)
                                .clipShape(Circle())
                                .overlay {
                                    Circle().stroke(chosen ? Color.accentColor : Color(.systemBackground), lineWidth: 2)
                                }
                        }
                    }
                }
                Text(habitat.region.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.regularMaterial, in: Capsule())
                    .overlay {
                        if chosen {
                            Capsule().stroke(Color.accentColor, lineWidth: 2)
                        }
                    }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(habitat.region.name)
        .accessibilityIdentifier("map.region.\(habitat.id)")
    }
}

/// A cat in a habitat's sheet: its photo, its name, its grade when the
/// server sent one.
private struct HabitatCat: View {
    let cat: Cat
    let photos: Photos

    var body: some View {
        VStack(spacing: 6) {
            PhotoView(url: cat.cover, photos: photos)
                .frame(width: 64, height: 64)
                .clipShape(Circle())
            Text(cat.shownName)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            if let gpa = cat.gpa {
                Text(MapWords.grade(gpa))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 84)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The small map on a responder's page of a case (CasesResponders.swift,
/// #221): a pin at the place, and the phone's accuracy as a circle when
/// it was sent. Here with the rest of what MapKit draws. Like the map, it
/// never shows or asks where this phone is: the place is the case's.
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
            interactionModes: [.zoom, .pan]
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
