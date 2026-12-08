import SwiftUI
import UIKit

/// The iPhone app, in Swift (docs/ROADMAP.md, 2g): what TestFlight gets.
/// It opens on the camera (Home.swift); the feed, Social, Profile and
/// "App info" are a tap away.
@main
struct BGUCatsApp: App {
    private let world: World
    /// The camera the app opens on, made and started here, before anything
    /// is drawn: its session starts on its own queue (`CameraRig`) while
    /// the first frame is made, so the picture comes as soon as it can.
    /// Nothing else is read or started here: the account, the upload
    /// queue, the model and the cats wait until the camera is live.
    private let camera: CameraModel
    @StateObject private var session: Session
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var phase
    /// The app went to the background: iOS brings it back through
    /// `.inactive`, never straight to `.active`, so it is remembered.
    @State private var away = false

    init() {
        let world = World.current()
        self.world = world
        let camera = CameraModel()
        // UI tests draw their camera: the simulator has none.
        if !world.drawn {
            camera.start()
        }
        self.camera = camera
        _session = StateObject(wrappedValue: Session(world: world))
        world.trail.mark("start: launched")
    }

    var body: some Scene {
        WindowGroup {
            RootView(world: world, session: session, camera: camera)
                .onChange(of: phase) { _, now in
                    // When the app left the screen and came back: an
                    // upload's fate reads against it in App info.
                    if now == .background && !away {
                        away = true
                        world.trail.mark("app: left the screen")
                    } else if now == .active && away {
                        away = false
                        world.trail.mark("app: back")
                        // What waits to be tried again goes now, not at
                        // the end of a wait that began before.
                        world.outbox.kick()
                    }
                }
        }
    }
}

/// What iOS tells the app outside its screens: the photos' uploads it
/// carried on while the app was away (`BackgroundUploads`).
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard identifier == BackgroundUploads.identifier else {
            completionHandler()
            return
        }
        BackgroundUploads.shared.wake(completionHandler)
    }
}

/// Everything a screen reads from outside itself, so that a UI test can
/// hand the app a made-up one: a fixed clock, a trail kept in memory, a
/// made-up member with made-up posts, and pictures that are drawn.
struct World {
    let trail: Trail
    let now: () -> Date
    let version: String
    /// Light or dark, when a UI test asks for one; nil follows the phone.
    var look: ColorScheme?
    let gate: Gate
    let backend: Backend
    let photos: Photos
    /// The upload queue, and where the phone is when a photo is taken.
    let outbox: Outbox
    let places: Places
    /// The Scan screen and the profile photo hand out drawn photos instead
    /// of opening the camera or the gallery (a UI test: the simulator has
    /// neither).
    let drawn: Bool
    /// The model: it looks at an encounter's photos and ranks the cats for
    /// "Which cat?".
    let recognizer: Recognizer
    /// The account as it was last read, kept on the phone for the next
    /// launch (Session.swift).
    let account: AccountStore
    /// When the app started, by `now`: what the trail's "start:" lines
    /// count from.
    let launched: Date

    /// Milliseconds since the app started, for the trail's "start:" lines
    /// ("start: camera live in 412 ms"). By the world's clock, so a UI
    /// test's, which stands still, says 0.
    var sinceLaunch: Int {
        max(0, Int((now().timeIntervalSince(launched) * 1000).rounded()))
    }

    /// The real one, or the stand-in when a UI test started the app.
    @MainActor
    static func current(arguments: [String] = ProcessInfo.processInfo.arguments) -> World {
        if arguments.contains("-uiTesting") {
            // "-signedOut": the test wants the sign-in screen.
            // "-signInEnds": the server refuses the token at the first like.
            // "-termsRequired": the member has not accepted the terms.
            // "-termsChanged": the terms changed after the account was read.
            // "-uploadFailsOnce": the second photo's upload times out once.
            // "-offline": no upload reaches the server.
            // "-postNotReadyOnce": the first post is answered `not_ready`.
            // "-flowBroken": Scan a cat's kept flow is not whole.
            // "-achievementsFail": achievements answer 503, every time.
            // "-topBelow": the global top holds the first two alone, and
            // the member's own row comes under it.
            // "-feedingOff": the account's `feeding` flag is off.
            // "-noProposals": the member has proposed no new cat yet.
            // "-casesOff": the account's `cases` flag is off (`cases.open`).
            // "-casesNotReady": no number to call is set: no case opens.
            // "-noCases": the member has opened no case yet.
            // "-admin": the member is an admin (`role`), who closes cases.
            // "-noOpenCases": no case is open.
            // "-noPlace": the phone never knows where it is.
            // "-keepQueue": the upload queue left by the last run is kept,
            // as a phone keeps it between launches; otherwise it is emptied.
            // "-model": a stand-in model ranks the cats; otherwise there is
            // none, as on a phone that has none yet.
            // "-noDrawn": no drawn photos: the screens offer only what the
            // simulator has (no camera), as on a phone without one.
            var world = World.standIn(
                signedIn: !arguments.contains("-signedOut"),
                ends: arguments.contains("-signInEnds"),
                termsRequired: arguments.contains("-termsRequired"),
                termsChanged: arguments.contains("-termsChanged"),
                failsOnce: arguments.contains("-uploadFailsOnce"),
                offline: arguments.contains("-offline"),
                keepQueue: arguments.contains("-keepQueue"),
                notReadyOnce: arguments.contains("-postNotReadyOnce"),
                flowBroken: arguments.contains("-flowBroken"),
                achievementsFail: arguments.contains("-achievementsFail"),
                topBelow: arguments.contains("-topBelow"),
                feedingOff: arguments.contains("-feedingOff"),
                noProposals: arguments.contains("-noProposals"),
                casesOff: arguments.contains("-casesOff"),
                casesNotReady: arguments.contains("-casesNotReady"),
                noCases: arguments.contains("-noCases"),
                admin: arguments.contains("-admin"),
                noOpenCases: arguments.contains("-noOpenCases"),
                noPlace: arguments.contains("-noPlace"),
                model: arguments.contains("-model"),
                drawn: !arguments.contains("-noDrawn")
            )
            // "-look dark": the test names the look it is about to
            // picture. Asking the simulator to change its appearance did
            // nothing on the first run: every "dark" picture was light.
            if let flag = arguments.firstIndex(of: "-look"), arguments.indices.contains(flag + 1) {
                world.look = arguments[flag + 1] == "dark" ? .dark : .light
            }
            return world
        }
        let launched = Date()
        let info = Bundle.main.infoDictionary ?? [:]
        let version = "\(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?"))"
        let trail = Trail()
        let auth = Auth(vault: KeychainVault(), trail: trail)
        let backend = LiveBackend(auth: auth, trail: trail)
        let photos = NetPhotos()
        return World(
            trail: trail,
            now: Date.init,
            version: version,
            look: nil,
            gate: auth,
            backend: backend,
            photos: photos,
            outbox: Outbox(folder: Outbox.home, backend: backend, trail: trail),
            places: DevicePlaces(),
            drawn: false,
            recognizer: Recognizer(source: SiteModel(trail: trail), backend: backend, photos: photos, trail: trail),
            account: KeptAccount(),
            launched: launched
        )
    }

    /// What every UI test sees: the same lines at the same time, so two
    /// pictures of one screen are the same picture. No network at all.
    @MainActor
    static func standIn(
        signedIn: Bool = true,
        ends: Bool = false,
        termsRequired: Bool = false,
        termsChanged: Bool = false,
        failsOnce: Bool = false,
        offline: Bool = false,
        keepQueue: Bool = false,
        notReadyOnce: Bool = false,
        flowBroken: Bool = false,
        achievementsFail: Bool = false,
        topBelow: Bool = false,
        feedingOff: Bool = false,
        noProposals: Bool = false,
        casesOff: Bool = false,
        casesNotReady: Bool = false,
        noCases: Bool = false,
        admin: Bool = false,
        noOpenCases: Bool = false,
        noPlace: Bool = false,
        model: Bool = false,
        drawn: Bool = true
    ) -> World {
        let start = Date(timeIntervalSince1970: 1_795_000_000)
        var tick = 0.0
        let clock: () -> Date = {
            tick += 1.5
            return start.addingTimeInterval(tick)
        }
        let gate = StandInGate(signedIn: signedIn)
        let trail = Trail(store: MemoryStore(), now: clock)
        let backend = StandInBackend(
            start: start,
            gate: gate,
            ends: ends,
            termsRequired: termsRequired,
            termsChanged: termsChanged,
            failsOnce: failsOnce,
            offline: offline,
            notReadyOnce: notReadyOnce,
            achievementsFail: achievementsFail,
            topBelow: topBelow,
            feedingOff: feedingOff,
            noProposals: noProposals,
            casesOff: casesOff,
            casesNotReady: casesNotReady,
            noCases: noCases,
            admin: admin,
            noOpenCases: noOpenCases
        )
        // The queue's files go to the app's temporary folder, emptied at
        // every launch unless the test is checking what a second launch
        // does with what the first one left.
        let queue = FileManager.default.temporaryDirectory.appendingPathComponent("ui-testing-outbox", isDirectory: true)
        if !keepQueue {
            try? FileManager.default.removeItem(at: queue)
        }
        // A flow that reads as one and is not whole: every part is there,
        // and the new-cat form's coat is not one the server takes. (One
        // cut short, as a write the phone never finished leaves, does not
        // even read.)
        if flowBroken {
            try? FileManager.default.createDirectory(at: queue, withIntermediateDirectories: true)
            let kept = #"{"encounterId":"01JC0000000000000000000ENC","photos":[{"id":"01JC0000000000000000000PH1","gallery":false}],"#
                + #""step":"new","unsure":false,"text":"","shareRegion":true,"#
                + #""proposal":{"nameIdea":"","coat":"purple","traits":[]}}"#
            try? Data(kept.utf8).write(to: queue.appendingPathComponent("flow.json"))
        }
        let photos = DrawnPhotos()
        let source: ModelSource = model ? StandInModel(trail: trail) : NoModel()
        return World(
            trail: trail,
            now: { start },
            version: "0.2.0 (test)",
            look: nil,
            gate: gate,
            backend: backend,
            photos: photos,
            // A retry waits long enough for its picture to be taken and its
            // words read: twelve seconds were not, on a slow Mac
            // (2026-11-29, the scan walk read the words after the retry).
            outbox: Outbox(folder: queue, backend: backend, trail: trail, waits: [20]),
            places: StandInPlaces(never: noPlace),
            drawn: drawn,
            recognizer: Recognizer(source: source, backend: backend, photos: photos, trail: trail),
            account: MemoryAccount(),
            launched: start
        )
    }
}
