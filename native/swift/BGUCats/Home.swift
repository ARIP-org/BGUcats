import Combine
import SwiftUI

/// The camera is the app's home (the owner, 2026-12-08): "the first thing
/// people see is the camera, and it has to be very fast: no loading
/// screen, the camera opens instantly. While people interact with the cat
/// on the camera, everything else loads in the background." The basic
/// loop is Pokémon Go's, for cats: meet the cats not met yet, and collect
/// them. The feed, the likes and the gallery stay, a tap away.
///
/// So the first frame is the camera (`ScanView`, with `ScanHome`), and it
/// waits for nothing: not the account, not the network. Its session was
/// started with the app (`BGUCatsApp`), on its own queue. Behind it, once
/// it is live and with the tokens kept on the phone (`start`, `behind`):
/// the account kept from the last launch at once, read again; the upload
/// queue; the model and its shared vectors; the cats and the collection
/// (`Backend.readAhead`); and the tabs, with the first page of the feed.
/// The trail says when each was ready, in milliseconds since the launch.
///
/// The rest is one tap away, on the camera's two circles: the tabs (Feed,
/// Help needed, Social, Profile), and the collection. From the tabs, Scan
/// brings the camera back. The three are layers of one screen, never
/// rebuilt: the tabs are as they were left, and so is the camera, its
/// photos taken included. Hidden, the camera stops, and so does the
/// place: they start again when it is back.
///
/// Nobody signed in, the camera opens all the same. Sign-in is asked for,
/// in a sheet over the camera, when something needs the account (a cat to
/// collect, the tabs, the collection), and what was asked goes on after
/// it. A sign-in that ends, is refused, or an account that goes, brings
/// the camera back with the sheet saying why.
enum HomeScreen: String {
    case camera, tabs, collection
}

/// What the camera on the home is handed (`ScanView.home`): whether what
/// it reads may be read yet, where its circles go, and the sign-in it
/// asks for. Nil on a camera opened over the tabs, a task with an end.
struct ScanHome {
    /// The camera is live and someone is signed in: the cats the live card
    /// and "Which cat is it?" name may be read.
    let ready: Bool
    /// The tabs or the collection (or the camera, from them).
    let go: (HomeScreen) -> Void
    /// Nobody is signed in: the sign-in sheet, and `then` once someone is.
    let signIn: (SignInAsk, @escaping () -> Void) -> Void
}

/// Every word and symbol of the home's circles, in one place.
enum HomeWords {
    /// The tabs: the feed's cards.
    static let app = "Feed and more"
    static let appSymbol = "rectangle.grid.1x2.fill"
    /// The collection: the cats' grid, the symbol of Feed's circle to the
    /// same gallery.
    static let collection = "Collection"
    static let collectionSymbol = "square.grid.2x2.fill"
    /// The way back from the collection.
    static let camera = "Camera"
}

/// The camera's way back, a circle in the bar of the collection and of
/// the tabs' fallbacks (iOS 26 draws a bar's button as glass).
struct HomeCameraButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "camera.fill")
        }
        .accessibilityLabel(HomeWords.camera)
        .accessibilityIdentifier("home.camera")
    }
}

struct HomeView: View {
    let world: World
    @ObservedObject var session: Session
    /// Made and started with the app (`BGUCatsApp`).
    let camera: CameraModel
    @State private var screen: HomeScreen = .camera
    /// The camera is live, or there is none to wait for: what loads
    /// behind it has started, and the tabs may be made.
    @State private var live = false
    /// The sign-in sheet, and what goes on once someone is signed in.
    @State private var asking: SignInAsk?
    @State private var afterSignIn: (() -> Void)?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            tabs
                .opacity(screen == .tabs ? 1 : 0)
                .allowsHitTesting(screen == .tabs)
                .accessibilityHidden(screen != .tabs)
            if screen == .collection {
                collection
                    .transition(.opacity)
            }
            ScanView(world: world, session: session, camera: camera, home: home)
                // Hidden, the camera is off the screen: what runs only
                // while it is on the screen (live recognition, automatic
                // photos) stops as it does when the app leaves the screen,
                // and starts again when it is back.
                .environment(\.scenePhase, screen == .camera ? scenePhase : .background)
                .opacity(screen == .camera ? 1 : 0)
                .allowsHitTesting(screen == .camera)
                .accessibilityHidden(screen != .camera)
        }
        // Over the camera, the tabs and the collection alike: the terms
        // before the first write (a cover over the tabs asks its own).
        .termsDialog(session)
        .sheet(item: $asking, onDismiss: { signInClosed() }) { ask in
            SignInView(world: world, session: session, ask: ask)
                .presentationDetents([.medium, .large])
                .tint(.orange)
        }
        .task {
            await start()
        }
        .onChange(of: session.signedIn) { _, now in
            signedInChanged(now)
        }
        .onChange(of: session.note) { _, note in
            ended(note)
        }
        .onChange(of: session.me?.isAdmin == true) { _, admin in
            // The model started behind the camera before the account was
            // read: an admin's phone teaches as soon as it is known to be
            // one (the reviewer, #262).
            if admin && live {
                world.recognizer.prepare(admin: true)
            }
        }
    }

    private var home: ScanHome {
        ScanHome(
            ready: live && session.signedIn,
            go: { next in go(next) },
            signIn: { ask, then in signIn(ask, then: then) }
        )
    }

    /// The tabs, made once the camera is live and the account is known
    /// (kept from the last launch, or read), and kept from then on; at
    /// once if they are asked for before. While the account is still read
    /// with none kept, or could not be read, what stands in their place
    /// if they are asked for.
    @ViewBuilder private var tabs: some View {
        switch session.phase {
        case .signedIn(let me) where live || screen == .tabs:
            TabsView(world: world, session: session, me: me) {
                go(.camera)
            }
        case .starting where screen == .tabs:
            StartingView {
                go(.camera)
            }
        case .failed(let why):
            FailedView(world: world, session: session, why: why) {
                go(.camera)
            }
        default:
            Color.clear
        }
    }

    /// The collection (`CatsView` on "Collected"): every cat a slot,
    /// filled once met. Made each time it opens, so it is read each time;
    /// the camera is its way back.
    private var collection: some View {
        NavigationStack {
            CatsView(world: world, session: session, embedded: true, showing: .collected)
                .navigationDestination(for: CatRoute.self) { route in
                    CatView(world: world, session: session, catId: route.id)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        HomeCameraButton {
                            go(.camera)
                        }
                    }
                }
        }
        .tint(.orange)
    }

    // ------------------------------------------------------------ the start

    /// The launch, behind the first frame. The account first, at once: the
    /// one kept on the phone is shown, and read again behind the camera.
    /// Then, once the camera is live, what loads behind it. The trail says
    /// when each was ready ("start: camera live in 412 ms"), in kinds and
    /// milliseconds only.
    private func start() async {
        let signedIn = session.begin()
        async let account: Void = readAccount(signedIn)
        await cameraLive()
        live = true
        // The place, for the photos the camera takes: asked for once the
        // camera is up, never in its way (and only while it is shown).
        if screen == .camera {
            world.places.start()
        }
        if session.signedIn {
            behind()
        }
        world.trail.mark("start: ready")
        await account
        await modelReady()
    }

    /// `GET /me` again, behind the camera, which never waits for it.
    private func readAccount(_ signedIn: Bool) async {
        guard signedIn else { return }
        if await session.load() {
            world.trail.mark("start: account read in \(world.sinceLaunch) ms")
        }
    }

    /// Until the camera is live: its session running, its first frames on
    /// their way. With no camera to wait for (UI tests draw theirs) at
    /// once; refused, or on a phone with none, as soon as that is known.
    private func cameraLive() async {
        guard !world.drawn else {
            world.trail.mark("start: camera drawn in \(world.sinceLaunch) ms")
            return
        }
        for await state in camera.$state.values where state != .starting {
            if state == .running {
                world.trail.mark("start: camera live in \(world.sinceLaunch) ms")
            } else {
                world.trail.mark("start: no camera (\(state)) in \(world.sinceLaunch) ms")
            }
            return
        }
    }

    /// What loads behind the camera once it is live, with the tokens kept
    /// on the phone and without waiting for the account: the upload queue
    /// (what the last launch left goes on, with no tap, and the camera
    /// brings back a scan left half done), the model and its shared
    /// vectors, and the cats and the collection. Each in the background,
    /// at utility priority. The tabs, and the feed's first page with them,
    /// are made by `tabs` once `live`. Again after a sign-in.
    private func behind() {
        world.outbox.open()
        world.recognizer.prepare(admin: session.me?.isAdmin == true)
        world.backend.readAhead()
    }

    /// The model's start said once it is ready, however long its download.
    private func modelReady() async {
        for await phase in world.recognizer.$phase.values where phase == .ready {
            world.trail.mark("start: model ready in \(world.sinceLaunch) ms")
            return
        }
    }

    // ------------------------------------------------------------ the screens

    /// To another screen of the home: the tabs and the collection need the
    /// account, so with nobody signed in the sheet asks first. The camera
    /// runs only while it is shown.
    private func go(_ next: HomeScreen) {
        guard next != screen else { return }
        if next != .camera && !session.signedIn {
            signIn(next == .collection ? .collection : .app) {
                go(next)
            }
            return
        }
        world.trail.mark("home: \(next.rawValue)")
        if next == .camera {
            cameraOn()
        } else if screen == .camera {
            cameraOff()
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            screen = next
        }
    }

    /// The camera back on the screen: its session, the place, and the
    /// model (tried again a minute after it could not start, its shared
    /// vectors read again after five), as Scan's opening always did.
    private func cameraOn() {
        if !world.drawn {
            camera.start()
        }
        world.places.start()
        if session.signedIn {
            world.recognizer.prepare(admin: session.me?.isAdmin == true)
        }
    }

    /// The camera hidden under the tabs or the collection: its session and
    /// the place stop until it is back.
    private func cameraOff() {
        if !world.drawn {
            camera.stop()
        }
        world.places.stop()
    }

    // ------------------------------------------------------------ signing in

    private func signIn(_ ask: SignInAsk, then: @escaping () -> Void) {
        world.trail.mark("home: sign-in asked (\(ask.rawValue))")
        afterSignIn = then
        asking = ask
    }

    /// Signed in (the sheet's Google button): what loads behind the camera
    /// starts with the new tokens, without waiting for the account, and
    /// the sheet goes; what the member was about to do goes on once it is
    /// gone (`signInClosed`). Signed out: the camera, which needs nobody.
    private func signedInChanged(_ now: Bool) {
        if now {
            if live {
                behind()
            }
            asking = nil
        } else if screen != .camera {
            go(.camera)
        }
    }

    /// The sheet is gone: signed in, what was asked goes on; closed by
    /// the member, nothing.
    private func signInClosed() {
        let then = afterSignIn
        afterSignIn = nil
        if session.signedIn {
            then?()
        }
    }

    /// A sign-in that ended or was refused, the member signed out, or the
    /// account is being deleted: the camera, with the sheet saying why
    /// (one already up says it in place).
    private func ended(_ note: String?) {
        guard note != nil else { return }
        go(.camera)
        if asking == nil {
            asking = .again
        }
    }
}
