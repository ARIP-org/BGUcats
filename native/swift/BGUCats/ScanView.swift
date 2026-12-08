import ImageIO
import PhotosUI
import SwiftUI
import UIKit

/// Scan (docs/ui-v4-spec.md, §12 to §16), and since 2026-12-08 the app's
/// home: the first screen, open for anyone, with the tabs and the
/// collection a tap away (`home`, Home.swift). A scan that ends there
/// (Done, Post, a case sent, photos sent or left) leaves the camera fresh
/// for the next cat. Opened over the tabs (a new post from "+", "Report
/// emergency") it is still a task with an end, and its end is the tabs.
/// On the home, signed out, the sign-in is asked for before a cat is
/// collected, and "Ready" goes on after it.
///
/// The camera takes as many photos of one cat as the member likes,
/// "Ready" asks "Which cat is it?" over the last one, with the model's
/// three closest first, and "Meet" opens the cat met, where "Done" ends it
/// with the meeting counted and "Post" goes on to the post.
///
/// The photos are not sent until the member says which cat (or a new one,
/// or closes Scan and sends them): then they go as one encounter (the
/// upload queue, Outbox.swift), in the order they were taken, and nothing
/// that follows waits for them. From "Ready" until then they are kept on
/// the phone as a draft (`Outbox.keepDraft`), so an app closed by iOS while
/// "Which cat is it?" is up finds them at the next launch. "Retake" goes
/// back to the camera with every photo kept, in memory again: the draft
/// goes, and the next "Ready" keeps the photos there then. What is said is kept with the
/// flow (`ScanFlow`), so a launch after a crash finds the cat met again.
///
/// For whoever may open a case, "A cat needs help" on the camera (#221):
/// the same camera and queue, then straight to the case form (Cases.swift).
///
/// While the camera is on a cat, a card over the cat shows which one the
/// model thinks it is, its photo first, always as a question (Live.swift),
/// and the camera takes a photo by itself when it has a good new view of
/// the cat (Auto.swift; the "Auto" switch at the top turns that off).
/// Pointing sends nothing: the camera's own photos are photos like the
/// member's, not sent until the cat is said. A tap on the card opens
/// "Which cat is it?" on that guess; with no photo taken yet, only the
/// member's answer makes the live view's last frames the encounter's
/// photos.
///
/// The plain scan's back camera is ARKit's where the phone has world
/// tracking (ARCamera.swift; the owner, 2026-12-08): the cat gets a place
/// in the room, the card is drawn there in 3D (ARCard.swift), and each
/// photo keeps the angle around the cat it was taken from (Angle.swift),
/// on the phone. The front camera, a case, a new post and UI tests keep
/// AVFoundation's camera; `CameraModel` is asked the same things of both.
struct ScanView: View {
    let world: World
    let session: Session
    /// The app's home (Home.swift): the camera the app opens on. Nil when
    /// Scan opens over the tabs, a task with an end.
    let home: ScanHome?
    @ObservedObject private var outbox: Outbox
    @ObservedObject private var recognizer: Recognizer
    /// The home's is the app's, started with it; one over the tabs makes
    /// its own.
    @StateObject private var camera: CameraModel
    @StateObject private var live = LiveRecognition()
    @StateObject private var auto = AutoShots()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    enum Stage: Equatable {
        case camera
        case which
        case met
        case post
        /// A new post from Feed's "+": photos chosen first, then the cat,
        /// the words and "Post" (the owner, 2026-12-02).
        case compose
    }

    @State private var stage: Stage = .camera
    /// This session's photos, not sent yet.
    @State private var shots: [Chosen] = []
    @State private var picked: [PhotosPickerItem] = []
    @State private var working = false
    @State private var note: String?
    /// The stand-in camera's count, so each drawn photo differs.
    @State private var drawn = 0
    @State private var catFrame: CGRect?
    /// A case on its own: the camera's photos go to the case form.
    @State private var alone = false
    @State private var caseDraft: CaseDraft?
    @State private var leaving = false
    /// The photo the next screens show: the last one taken.
    @State private var hero: UIImage?
    // "Which cat is it?"
    @State private var cats: [Cat] = []
    @State private var catsFailed: String?
    @State private var guess: Guess?
    @State private var guessing = false
    @State private var selected: String?
    /// The cat met, as its page has it; nil until read, and for a new cat.
    @State private var detail: CatDetail?
    /// What saying the cat was for the member, told on the phone at "Meet"
    /// (Unlock.swift); a first meeting's unlock, until it is tapped away.
    @State private var meeting: Meeting = .unknown
    @State private var unlock: Unlock?
    // The post.
    @State private var text = ""
    @State private var shareRegion = true
    @State private var excluded: Set<String> = []
    @State private var posting = false
    // A hold on the shutter: frames become photos, a ring fills in 20 s.
    @State private var recording = false
    @State private var pressing = false
    @State private var ring: CGFloat = 0
    @State private var holdTask: Task<Void, Never>?
    @State private var limitTask: Task<Void, Never>?
    @State private var drawnTask: Task<Void, Never>?
    @State private var recorded = 0
    // A new post (`compose`): the cat said before "Post", nothing sent
    // until then.
    @State private var composing = false
    @State private var composeCat: Cat?
    @State private var composeProposal: ScanFlow.Proposal?
    @State private var choosingCat = false
    @State private var libraryOpen = false
    @State private var discardingPost = false
    /// The encounter this new post sent, once its photos are in the queue:
    /// a second "Post" goes on with it, never refused as another scan.
    @State private var composeSent: String?
    // Live recognition: "Which cat is it?" opened from the card, and the
    // live view's frames, in memory until the member says which cat.
    @State private var fromLive = false
    @State private var liveFrames: [UIImage] = []
    @State private var liveTask: Task<Void, Never>?
    /// The card's size as it is drawn, so it is kept clear of the controls
    /// at any text size.
    @State private var cardSize = LiveCard.about
    /// The camera takes photos by itself (`AutoSwitch`): on unless the
    /// member turned it off.
    @State private var autoOn: Bool
    /// From where around the cat each photo was taken, counted from the
    /// encounter's first (Angle.swift): only ARKit's camera knows.
    @State private var angles = Angles()
    /// The answer's moment is playing in ARKit's picture (`celebrate`).
    @State private var catching = false
    /// The home's camera brought back what the last launch left, once the
    /// queue was read and it was on the screen.
    @State private var resumed = false

    /// `asCase`: opened by "Report emergency" on Feed's Help needed, in
    /// the case's mode from the start, as "A cat needs help" opens it; for
    /// a member who may open a case alone. `camera` and `home`: the app's
    /// home, on the camera started with the app.
    init(world: World, session: Session, asCase: Bool = false, compose: Bool = false, camera: CameraModel? = nil, home: ScanHome? = nil) {
        self.world = world
        self.session = session
        self.home = home
        _camera = StateObject(wrappedValue: camera ?? CameraModel())
        _outbox = ObservedObject(wrappedValue: world.outbox)
        _recognizer = ObservedObject(wrappedValue: world.recognizer)
        _alone = State(initialValue: asCase && session.me?.mayOpenCase == true)
        let composes = compose && !asCase
        _composing = State(initialValue: composes)
        _stage = State(initialValue: composes ? .compose : .camera)
        _autoOn = State(initialValue: AutoSwitch.on(drawn: world.drawn))
    }

    var body: some View {
        ZStack {
            // The camera and the photo behind "Which cat is it?" are dark in
            // both looks; the cat met and the post are the app's own pages.
            (stage == .camera || stage == .which ? Color.black : Color(.systemBackground))
                .ignoresSafeArea()
            switch stage {
            case .camera:
                liveCapture
                    .environment(\.colorScheme, .dark)
            case .which:
                frozen
                    .environment(\.colorScheme, .dark)
            case .met:
                MetScreen(
                    world: world,
                    session: session,
                    outbox: outbox,
                    recognizer: recognizer,
                    hero: hero,
                    detail: detail,
                    admin: admin,
                    back: { backToWhich() },
                    done: { Task { await done() } },
                    post: { goPost() },
                    openCase: { openCase() },
                    meeting: meeting,
                    unlock: $unlock
                )
            case .post:
                NewPostScreen(
                    world: world,
                    outbox: outbox,
                    text: $text,
                    shareRegion: $shareRegion,
                    excluded: $excluded,
                    posting: posting,
                    cancel: { stage = .met },
                    send: { Task { await post() } }
                )
            case .compose:
                ComposeScreen(
                    world: world,
                    shots: $shots,
                    text: $text,
                    shareRegion: $shareRegion,
                    catLine: composeCatLine,
                    hasCat: composeCat != nil || composeProposal != nil,
                    working: working || posting,
                    cancel: { leaveCompose() },
                    library: { libraryOpen = true },
                    camera: {
                        world.trail.mark("compose: camera")
                        stage = .camera
                    },
                    chooseCat: { openCatChoice() },
                    send: { Task { await composePost() } }
                )
            }
        }
        .sheet(isPresented: whichShown) {
            WhichCatSheet(
                world: world,
                cats: cats,
                failed: catsFailed,
                guess: guess,
                guessing: guessing,
                admin: admin,
                selected: $selected,
                meet: { cat in Task { await meet(cat) } },
                newCat: { proposal in Task { await newCat(proposal) } },
                retry: { Task { await loadCats() } },
                waiting: recognizer.waitingDownload,
                download: { downloadModel() }
            )
            .presentationDetents([.medium, .large])
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            .interactiveDismissDisabled()
        }
        .sheet(isPresented: $choosingCat) {
            WhichCatSheet(
                world: world,
                cats: cats,
                failed: catsFailed,
                guess: guess,
                guessing: guessing,
                admin: admin,
                selected: $selected,
                meet: { cat in
                    composeCat = cat
                    composeProposal = nil
                    choosingCat = false
                    world.trail.mark("compose: cat chosen")
                },
                newCat: { proposal in
                    composeProposal = proposal
                    composeCat = nil
                    choosingCat = false
                    world.trail.mark("compose: new cat")
                },
                retry: { Task { await loadCats() } },
                waiting: recognizer.waitingDownload,
                download: { downloadModel() },
                verb: "Choose"
            )
            .presentationDetents([.medium, .large])
        }
        .photosPicker(isPresented: $libraryOpen, selection: $picked, maxSelectionCount: 20, matching: .images)
        .alert("Discard this post?", isPresented: $discardingPost) {
            Button("Discard", role: .destructive) {
                world.trail.mark("compose: discarded")
                close()
            }
            Button("Keep editing", role: .cancel) {}
        } message: {
            if composeSent == nil {
                Text("Its photos and words are not sent.")
            } else {
                Text("Its photos are on their way, with no post. Its words are not sent.")
            }
        }
        .sheet(item: $caseDraft, onDismiss: caseClosed) { draft in
            CaseSheet(world: world, session: session, draft: draft, outbox: outbox)
        }
        .alert("That did not work", isPresented: noteShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(note ?? "")
        }
        .alert("Send these photos without saying which cat?", isPresented: $leaving) {
            Button("Send them") {
                Task { await sendUnsure() }
            }
            Button("Discard them", role: .destructive) {
                world.trail.mark("scan: discarded \(shots.count) photos")
                close()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They help the people who look after the cats, even unnamed.")
        }
        .onChange(of: picked) { _, items in
            Task { await read(items) }
        }
        .onAppear {
            // The home's camera (Home.swift) has the place and the model
            // started behind it once it is live, and brings back what the
            // last launch left once the queue is read (below); a camera
            // opened over the tabs does all three as it opens.
            if home == nil {
                world.places.start()
                world.recognizer.prepare(admin: admin)
                resume()
            }
            if !world.drawn && stage == .camera {
                camera.start()
            }
            // A new post starts with the phone's photos.
            if composing && stage == .compose && shots.isEmpty {
                world.trail.mark("compose: opened")
                libraryOpen = true
            }
        }
        .onChange(of: stage) { _, now in
            // The camera runs only while it is on screen.
            guard !world.drawn else { return }
            if now == .camera {
                camera.start()
            } else {
                camera.stop()
            }
        }
        .onChange(of: outbox.isOpen && scenePhase == .active) { _, now in
            // The home's camera is up before the queue is read: a scan the
            // last launch left half done, or photos left at "Which cat is
            // it?", come back once it is, with the camera on the screen.
            if now, home != nil, !resumed {
                resumed = true
                resume()
            }
        }
        .onDisappear {
            world.places.stop()
            stopLive()
            camera.stop()
        }
        .task(id: home?.ready ?? true) {
            // On the home, the cats are read once the camera is live and
            // someone is signed in: never in its way, and never a call
            // that can only be refused.
            guard home?.ready ?? true else { return }
            await loadCats()
        }
        .task(id: home?.ready ?? true) {
            // The member's collection, read before they say which cat, so
            // the phone can tell a first meeting at once; on the home, as
            // the cats are, once someone is signed in (it was read ahead).
            guard home?.ready ?? true else { return }
            await CollectionMemory.shared.refresh(world.backend, member: session.me?.userId)
        }
    }

    /// An admin's phone also makes the vectors no phone has made yet, and
    /// sees how close each guess is.
    private var admin: Bool {
        session.me?.role == "admin"
    }

    private var caseMember: Bool {
        session.me?.mayOpenCase == true
    }

    private var whichShown: Binding<Bool> {
        Binding(get: { stage == .which && caseDraft == nil && !catching }, set: { _ in })
    }

    private var noteShown: Binding<Bool> {
        Binding(get: { note != nil }, set: { shown in
            if !shown {
                note = nil
            }
        })
    }

    // ------------------------------------------------------------ the camera

    private var capture: some View {
        ZStack {
            if world.drawn || camera.state != .running {
                still
            } else if camera.ar {
                // The plain scan's back camera, in ARKit: its picture,
                // and the card in the room when the cat has a place
                // there (ARCamera.swift).
                SpacePreview(camera: camera, catFrame: $catFrame, face: spaceFace, photos: world.photos, tap: { openLive() })
                    .ignoresSafeArea()
            } else {
                CameraPreview(session: camera.session, catBox: camera.catBox, catFrame: $catFrame)
                    .ignoresSafeArea()
            }
            GeometryReader { geometry in
                // White while looking, orange on a cat, green once the
                // guess has held; red is a case's, whatever is seen.
                CatBrackets(
                    frame: catFrame,
                    size: geometry.size,
                    alarm: alone,
                    settled: cardShown && guessed != nil,
                    agreement: cardShown ? live.agreement : 0,
                    pulse: auto.pulse
                )
                if cardShown && camera.anchored {
                    // The card is in the room, over the cat (ARCard.swift).
                    // Here is what VoiceOver reads and taps in its place.
                    liveStandIn
                        .position(
                            LiveCard.place(
                                over: catFrame,
                                in: geometry.size,
                                card: cardSize,
                                top: roomAbove(geometry.safeAreaInsets.top),
                                bottom: roomBelow(geometry.safeAreaInsets.bottom)
                            )
                        )
                } else if cardShown {
                    // No place for the cat in the room (no ARKit, tracking
                    // limited, no surface found, the first second): the
                    // card over its box, as ever.
                    liveCard
                        .onGeometryChange(for: CGSize.self) { proxy in
                            proxy.size
                        } action: { size in
                            cardSize = size
                        }
                        .position(
                            LiveCard.place(
                                over: catFrame,
                                in: geometry.size,
                                card: cardSize,
                                top: roomAbove(geometry.safeAreaInsets.top),
                                bottom: roomBelow(geometry.safeAreaInsets.bottom)
                            )
                        )
                        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: catFrame)
                }
            }
            .ignoresSafeArea()
            if camera.state == .denied && !world.drawn {
                ContentUnavailableView {
                    Label("The camera is off", systemImage: "camera.fill")
                } description: {
                    Text("Allow BGU Cats to use the camera in Settings, or choose photos from the library.")
                } actions: {
                    Button("Open Settings") {
                        if let settings = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(settings)
                        }
                    }
                    .buttonStyle(.glass)
                }
            }
        }
        .overlay(alignment: .top) {
            HStack(spacing: 12) {
                if composing {
                    // Photos for a new post: back to it, every photo kept.
                    circle("chevron.left", label: "Back to the post", id: "scan.close") {
                        stopRecording()
                        stage = .compose
                    }
                } else if home == nil || alone || !shots.isEmpty {
                    // On the home, Close is for photos taken or a case
                    // begun: with neither, there is nothing to close.
                    circle("xmark", label: "Close", id: "scan.close") {
                        stopRecording()
                        if shots.isEmpty {
                            world.trail.mark("scan: closed")
                            close()
                        } else {
                            leaving = true
                        }
                    }
                }
                // The camera is the app's home: the rest of the app and the
                // collection are one tap away, the photos taken kept here
                // meanwhile. Not in a case, a task Close ends.
                if let home, !alone {
                    circle(HomeWords.appSymbol, label: HomeWords.app, id: "home.tabs") {
                        stopRecording()
                        home.go(.tabs)
                    }
                    circle(HomeWords.collectionSymbol, label: HomeWords.collection, id: "home.collection") {
                        stopRecording()
                        home.go(.collection)
                    }
                }
                Spacer()
                if caseMember && !alone && !composing && noneByHand {
                    Button {
                        world.trail.mark("case: started on its own")
                        dropAuto()
                        alone = true
                    } label: {
                        Image(systemName: "cross.case.fill")
                            .font(.title3)
                            .foregroundStyle(.red)
                            .frame(width: 44, height: 44)
                    }
                    .glassEffect(.clear.interactive(), in: .circle)
                    .accessibilityLabel(CasesWords.start)
                    .accessibilityIdentifier("scan.case-start")
                }
                // "Auto": the camera takes photos of the cat by itself.
                // Not for a case or a new post, whose photos are chosen.
                if !alone && !composing && (world.drawn || camera.state == .running) {
                    circle(autoOn ? "livephoto" : "livephoto.slash", label: autoOn ? "Automatic photos on" : "Automatic photos off", id: "scan.auto") {
                        autoOn.toggle()
                        AutoSwitch.keep(autoOn, drawn: world.drawn)
                        world.trail.mark(autoOn ? "auto: turned on" : "auto: turned off")
                    }
                    .accessibilityHint("The camera takes a photo by itself when it has a good new view of the cat. Nothing is sent until you say which cat it is.")
                }
                if !world.drawn && camera.state == .running {
                    circle(camera.flashOn ? "bolt.fill" : "bolt.slash.fill", label: camera.flashOn ? "Flash on" : "Flash off", id: "scan.flash") {
                        camera.flashOn.toggle()
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 18) {
                if !shots.isEmpty {
                    strip
                }
                // Two automatic photos from nearly one place: once an
                // encounter, for a few seconds.
                if auto.hint && !alone && !composing {
                    Text("Walk around the cat")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .glassEffect(.clear, in: .capsule)
                        .transition(.opacity)
                        .accessibilityIdentifier("scan.auto-hint")
                }
                // A case's photos say so just above the shutter, where the
                // eye is: at the top, under the close button, it read out
                // of proportion with the camera (the owner, 2026-12-02).
                if alone {
                    Text(CasesWords.startHint)
                        .font(.subheadline.weight(.medium))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .glassEffect(.clear, in: .capsule)
                        .padding(.horizontal, 32)
                        .accessibilityIdentifier("scan.case-hint")
                }
                HStack {
                    library
                    Spacer()
                    shutter
                    Spacer()
                    if world.drawn || camera.state == .running {
                        circle("arrow.triangle.2.circlepath", label: "Switch camera", id: "scan.flip") {
                            camera.flip()
                        }
                    } else {
                        Color.clear.frame(width: 56, height: 56)
                    }
                }
                .padding(.horizontal, 32)
            }
            .padding(.bottom, 12)
            .animation(.easeInOut(duration: 0.25), value: auto.hint)
        }
    }

    // ------------------------------------------------------------ live recognition

    /// The camera with live recognition and automatic photos following
    /// it: each on while it is wanted, off the moment it is not or the
    /// camera leaves the screen. The frames come while either wants them.
    private var liveCapture: some View {
        capture
            .onChange(of: liveWanted, initial: true) { _, wanted in
                if wanted {
                    live.start(trail: world.trail)
                } else {
                    live.stop(trail: world.trail)
                }
            }
            .onChange(of: autoWanted, initial: true) { _, wanted in
                if wanted {
                    auto.start()
                } else {
                    auto.stop(trail: world.trail)
                }
            }
            .onChange(of: liveWanted || autoWanted, initial: true) { _, wanted in
                if wanted {
                    startLive()
                } else {
                    stopLive()
                }
            }
            .onChange(of: camera.catBox == nil) { _, gone in
                // The cat left the view: what was held of it is dropped.
                if gone {
                    live.lost()
                    auto.lost()
                }
            }
            .onChange(of: alone || composing, initial: true) { _, chosen in
                // ARKit's camera is the plain scan's. A case's photos and
                // a new post's are chosen ones: AVFoundation's, as ever.
                camera.use(plain: !chosen, trail: world.trail)
            }
            .onChange(of: camera.ar) {
                // Another camera: the box the last one saw is not its.
                catFrame = nil
            }
            .onDisappear {
                stopLive()
            }
    }

    /// Live recognition runs only on the plain camera: not for a case, not
    /// for a new post, not while a hold records, not with the app off the
    /// screen, and not without a model. It goes on once photos are taken:
    /// their vectors join the guess.
    private var liveWanted: Bool {
        stage == .camera && !alone && !composing && !recording
            && scenePhase == .active && recognizer.phase == .ready
            && (world.drawn || camera.state == .running)
    }

    /// The camera takes photos by itself only with "Auto" on, on the plain
    /// camera: never for a case, never for a new post, never while a hold
    /// records, never with the app off the screen. It needs no model.
    private var autoWanted: Bool {
        autoOn && stage == .camera && !alone && !composing && !recording
            && scenePhase == .active
            && (world.drawn || camera.state == .running)
    }

    /// The card is there while a cat is in view on the plain camera,
    /// photos taken or not. With no model it says "?" and a tap takes the
    /// photo itself. The drawn camera has no cat to find: its card is
    /// there once its model is.
    private var cardShown: Bool {
        guard !alone, !composing, !recording else { return false }
        return world.drawn ? liveWanted : catFrame != nil
    }

    /// The cat the card shows: the steady top guess, when it is a cat
    /// listed.
    private var guessed: Cat? {
        guard case .named(let catId) = live.card else { return nil }
        return cats.first { $0.id == catId }
    }

    private var liveCard: some View {
        let cat = guessed
        return LiveCard(
            cat: cat,
            met: cat.map { recognizer.encounters(of: $0.id) } ?? 0,
            photos: world.photos,
            tap: { openLive() }
        )
    }

    /// What the card in the room shows (ARCard.swift): the 2D card's own
    /// guess, or "unsure"; nil when there is no card. The same cat, the
    /// same count, and nothing else: no number goes to it.
    private var spaceFace: CardFace? {
        guard cardShown else { return nil }
        let cat = guessed
        return CardFace(
            catId: cat?.id,
            name: cat?.name,
            met: cat.map { recognizer.encounters(of: $0.id) } ?? 0,
            cover: cat.flatMap { $0.coverMedium ?? $0.cover }
        )
    }

    /// While the card is in the room, what VoiceOver finds where the 2D
    /// card would be: the same words and the same tap, and nothing drawn.
    /// A finger's tap goes through it to the card itself.
    private var liveStandIn: some View {
        let cat = guessed
        let met = cat.map { recognizer.encounters(of: $0.id) } ?? 0
        return Color.clear
            .frame(width: cardSize.width, height: cardSize.height)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(LiveCard.spoken(cat?.name, guessed: cat != nil, met: met))
            .accessibilityHint("Say which cat it is")
            .accessibilityAction { openLive() }
            .accessibilityIdentifier("scan.live")
    }

    /// What the card keeps clear of at the top: the round controls. An
    /// island or a notch is at least 47 points, whatever the reader says.
    private func roomAbove(_ inset: CGFloat) -> CGFloat {
        max(inset, 47) + 8 + 44 + 12
    }

    /// And at the bottom: the shutter's row, the photo strip when there is
    /// one, and the hint over it.
    private func roomBelow(_ inset: CGFloat) -> CGFloat {
        var room = max(inset, 34) + 12 + 84 + 16
        if !shots.isEmpty {
            room += 18 + 64
        }
        if auto.hint {
            room += 18 + 44
        }
        return room
    }

    /// Whether every photo here is one the camera took by itself (or
    /// there is none): nothing the member chose.
    private var noneByHand: Bool {
        shots.allSatisfy { auto.ids.contains($0.id) }
    }

    /// A case's photos are the ones taken for it: what the camera took by
    /// itself before goes, never sent.
    private func dropAuto() {
        let before = shots.count
        shots.removeAll { auto.ids.contains($0.id) }
        if before > shots.count {
            world.trail.mark("auto: \(before - shots.count) photos dropped for a case")
        }
        auto.fresh()
    }

    /// The frames start: from the camera while a cat is found in them, or
    /// drawn ones from the stand-in camera.
    private func startLive() {
        if world.drawn {
            // The stand-in camera: a drawn cat in the middle, looked at
            // until the stand-in model's guess is steady and, with
            // automatic photos on, one has been taken.
            liveTask?.cancel()
            liveTask = Task {
                for number in 0..<20 {
                    guard !Task.isCancelled, live.card == .unsure || auto.waiting, let picture = DrawnPhotos.draw("live").cgImage else { return }
                    let frame = LiveFrame(
                        crop: picture,
                        whole: picture,
                        sharp: 0,
                        box: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
                        at: Double(number) * CatWatcher.liveEvery
                    )
                    await weigh(frame)
                    try? await Task.sleep(for: .seconds(CatWatcher.liveEvery))
                }
            }
        } else {
            camera.startLive { frame in
                await weigh(frame)
            }
        }
    }

    private func stopLive() {
        liveTask?.cancel()
        liveTask = nil
        camera.stopLive()
        live.stop(trail: world.trail)
        auto.stop(trail: world.trail)
    }

    /// One live frame. The model looks at it for the card's guess, ranked
    /// with the photos already taken; then it is weighed as a photo the
    /// camera might take by itself. Each does nothing when it is off.
    private func weigh(_ frame: LiveFrame) async {
        let vector = await live.saw(frame, recognizer: world.recognizer, cats: Set(cats.map(\.id)), taken: shots.map(\.id))
        let room = shots.count < ScanFlow.photoLimit
        guard let shot = await auto.saw(frame, vector: vector, holding: pressing || working, room: room, vet: !world.drawn) else { return }
        keepAuto(shot)
    }

    /// The camera chose a frame: it becomes a photo as a recorded hold's
    /// frames do, an upright JPEG no larger than any photo sent, and joins
    /// the scan's photos. Nothing is sent: it waits, as they all do, for
    /// the member to say which cat. A soft tap of the phone, the photo in
    /// the strip and a flash of the brackets say it was taken; a video
    /// frame makes no sound.
    private func keepAuto(_ shot: AutoShots.Shot) {
        let image = shot.image
        let place = world.places.fix
        let at = world.now()
        Task {
            let made = await Task.detached(priority: .utility) {
                Pictures.chosen(image: image, gallery: false, capturedAt: at, place: place)
            }.value
            // Only onto the plain camera it was taken on.
            guard let made, stage == .camera, !alone, !composing, shots.count < ScanFlow.photoLimit else { return }
            // From where around the cat, when ARKit's camera had it
            // placed: said only now that the photo is kept, so the
            // encounter's zero is a photo it has.
            let angle = angles.of(shot.stance)
            let around = ShotAngle.words(angle)
            shots.append(made.at(angle))
            auto.joined(made.id)
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            lookAtShots()
            let seen = shot.looks.map { ", looks \($0)" } ?? ""
            world.trail.mark("auto: took a photo (\(shot.why.words)\(around)), the cat \(shot.share)% of the frame, sharpness \(shot.sharp)\(seen)")
        }
    }

    /// While the camera is on the cat, the photos taken are looked at as
    /// they come, so the card's guess is ranked with them. Not during a
    /// hold: its frames are looked at with "Ready", as ever.
    private func lookAtShots() {
        guard recognizer.phase == .ready, !recording, stage == .camera, !alone, !composing else { return }
        world.recognizer.look(shots.map { (id: $0.id, jpeg: $0.jpeg) })
    }

    /// A tap on the card: "Which cat is it?" over the live guess as it
    /// stood, made before the member says anything. With photos taken,
    /// by the camera or by hand, they are the encounter's photos and the
    /// tap is "Ready" on that guess (`readyLive`). With none, nothing is
    /// written or sent here: the frames stay in memory until the answer
    /// (`keepLive`). With no frames held either (no model, or it has not
    /// looked yet) the tap takes one photo and goes on as "Ready" does.
    private func openLive() {
        guard stage == .camera, !working else { return }
        // Signed out, on the home: the sign-in first, then the card's tap.
        if let home, !session.signedIn {
            home.signIn(.collect) {
                openLive()
            }
            return
        }
        let held = live.take()
        world.trail.mark("live: card tapped, \(held.frames.count) frames, a guess from \(held.vectors) vectors")
        guard shots.isEmpty else {
            readyLive(held.guess)
            return
        }
        guard !held.frames.isEmpty else {
            shootAndReady()
            return
        }
        liveFrames = held.frames
        fromLive = true
        hero = held.frames.last
        guess = held.guess
        guessing = false
        selected = held.guess?.shownIds.first
        camera.linger()
        stage = .which
    }

    /// The card tapped with photos taken: "Ready" for them, kept as the
    /// scan's draft as "Ready" keeps them, with the guess the card stood
    /// on, which was ranked from the live view and these photos together.
    /// With no guess it is "Ready" itself.
    private func readyLive(_ stood: Guess?) {
        guard let stood else {
            ready()
            return
        }
        world.trail.mark("scan: ready from the card, \(shots.count) photos")
        outbox.keepDraft(shots)
        hero = shots.last.flatMap { UIImage(data: $0.jpeg) } ?? shots.last?.thumb
        guess = stood
        guessing = false
        selected = stood.shownIds.first
        camera.linger()
        stage = .which
    }

    /// The card tapped with nothing held: a photo as the shutter takes it,
    /// then "Ready".
    private func shootAndReady() {
        let place = world.places.fix
        let at = world.now()
        working = true
        Task {
            var taken: UIImage?
            if world.drawn {
                drawn += 1
                taken = DrawnPhotos.draw("camera \(drawn)")
            } else {
                taken = await camera.shoot()
            }
            guard let image = taken else {
                working = false
                note = "The camera gave no photo. Try again."
                return
            }
            let stance = camera.stood
            let made = await Task.detached(priority: .userInitiated) {
                Pictures.chosen(image: image, gallery: false, capturedAt: at, place: place)
            }.value
            working = false
            guard let made else {
                note = "The photo could not be made into a JPEG. Take it again."
                return
            }
            guard stage == .camera else { return }
            // Its angle, now that it is kept.
            let angle = angles.of(stance)
            shots.append(made.at(angle))
            world.trail.mark("scan: took a photo\(place == nil ? ", no place yet" : "")\(ShotAngle.words(angle))")
            ready()
        }
    }

    /// The member said which cat: only now do the live view's frames
    /// become the encounter's photos, upright JPEGs as a recorded hold's
    /// are, for `commit` to send.
    private func keepLive() async {
        guard fromLive, !liveFrames.isEmpty else { return }
        let frames = liveFrames
        liveFrames = []
        let place = world.places.fix
        let at = world.now()
        working = true
        let made = await Task.detached(priority: .userInitiated) {
            frames.compactMap { Pictures.chosen(image: $0, gallery: false, capturedAt: at, place: place) }
        }.value
        working = false
        shots = made
        world.trail.mark("live: kept \(made.count) frames")
    }

    /// "Not sure" on a guess opened from the card: back to the camera, and
    /// nothing of the live view is kept.
    private func leaveLive() {
        world.trail.mark("live: not sure, nothing kept")
        liveFrames = []
        fromLive = false
        shots = []
        guess = nil
        selected = nil
        stage = .camera
    }

    /// What the camera shows when there is no live picture: the last photo,
    /// or a dark field (the simulator, a UI test, a camera refused).
    /// A photo filling the screen is an overlay on a colour that takes the
    /// screen's size: on its own, a photo scaled to fill is as wide as it
    /// is scaled, and the controls over it would leave the screen.
    @ViewBuilder private var still: some View {
        if let last = shots.last?.thumb {
            Color.black
                .overlay {
                    Image(uiImage: last)
                        .resizable()
                        .scaledToFill()
                        .opacity(0.35)
                }
                .clipped()
                .ignoresSafeArea()
        } else {
            LinearGradient(colors: [Color(white: 0.22), Color(white: 0.08)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }

    /// The photos taken so far, small, each with a way to take it out; and
    /// "Ready" once there is one.
    private var strip: some View {
        HStack(spacing: 10) {
            Text("\(shots.count)")
                .font(.footnote.weight(.bold))
                .monospacedDigit()
                .frame(minWidth: 28, minHeight: 28)
                .glassEffect(.clear, in: .circle)
                .accessibilityLabel(shots.count == 1 ? "1 photo" : "\(shots.count) photos")
                .accessibilityIdentifier("scan.count")
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    thumbnails
                        .padding(.vertical, 8)
                        .padding(.horizontal, 6)
                }
                .onChange(of: shots.count) {
                    // The newest in sight, with its way out.
                    if let last = shots.last {
                        withAnimation(.snappy) {
                            reader.scrollTo(last.id, anchor: .trailing)
                        }
                    }
                }
            }
            .frame(height: 64)
            readyButton
        }
        .padding(.horizontal, 16)
    }

    private var thumbnails: some View {
        HStack(spacing: 8) {
            ForEach(Array(shots.enumerated()), id: \.element.id) { number, photo in
                Image(uiImage: photo.thumb)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(alignment: .topTrailing) {
                        Button {
                            shots.removeAll { $0.id == photo.id }
                            world.trail.mark("scan: removed a photo")
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .frame(width: 22, height: 22)
                        }
                        .glassEffect(.regular.interactive(), in: .circle)
                        .offset(x: 6, y: -6)
                        .accessibilityLabel("Remove")
                        .accessibilityIdentifier("scan.remove.\(number + 1)")
                    }
                    .overlay(alignment: .bottomLeading) {
                        if photo.gallery {
                            Image(systemName: "photo.on.rectangle")
                                .font(.caption2)
                                .padding(3)
                                .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 4))
                                .padding(3)
                                .accessibilityLabel("from the gallery")
                                .accessibilityIdentifier("scan.mark.gallery")
                        }
                    }
                    .id(photo.id)
            }
        }
    }

    private var readyButton: some View {
        Button {
            ready()
        } label: {
            Label(alone ? CasesWords.next : composing ? "Add" : "Ready", systemImage: alone ? "arrow.forward" : "checkmark")
                .font(.headline)
                .padding(.horizontal, 6)
        }
        .buttonStyle(.glassProminent)
        .tint(alone ? .red : .orange)
        .controlSize(.large)
        .disabled(working)
        .accessibilityIdentifier("scan.send")
    }

    /// The library: the system's picker, which needs no permission. A case's
    /// photos come from the camera alone.
    @ViewBuilder private var library: some View {
        if alone {
            Color.clear.frame(width: 56, height: 56)
        } else if world.drawn {
            Button {
                // The stand-in gallery hands out two drawn photos.
                for word in ["gallery 1", "gallery 2"] {
                    if let made = Pictures.chosen(image: DrawnPhotos.draw(word), gallery: true, capturedAt: nil, place: nil) {
                        shots.append(made)
                    }
                }
                world.trail.mark("scan: chose 2 from the gallery")
            } label: {
                libraryFace
            }
            .accessibilityLabel("Choose from the gallery")
            .accessibilityIdentifier("scan.gallery")
        } else {
            PhotosPicker(selection: $picked, maxSelectionCount: 20, matching: .images) {
                libraryFace
            }
            .accessibilityLabel("Choose from the gallery")
            .accessibilityIdentifier("scan.gallery")
        }
    }

    private var libraryFace: some View {
        Image(systemName: "photo.on.rectangle.angled")
            .font(.title3)
            .foregroundStyle(.white)
            .frame(width: 56, height: 56)
            .glassEffect(.clear.interactive(), in: .rect(cornerRadius: 14))
    }

    /// A tap takes a photo; a hold records (`CameraModel.longest`, 20 s at
    /// most), a red ring filling around the button, and keeps a frame
    /// about every second as a photo. For a case it is red, with the
    /// case's mark (the owner, 2026-12-02).
    private var shutter: some View {
        ZStack {
            Circle()
                .strokeBorder(.white.opacity(recording ? 0.4 : 1), lineWidth: 4)
                .frame(width: 84, height: 84)
            Circle()
                .trim(from: 0, to: ring)
                .stroke(Color.red, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: 80, height: 80)
            Circle()
                .fill(alone ? Color.red : Color.white)
                .frame(width: recording ? 54 : 70, height: recording ? 54 : 70)
            Image(systemName: alone ? "cross.case.fill" : "pawprint.fill")
                .font(recording ? .title3 : .title)
                .foregroundStyle(alone ? Color.white : Color.orange)
        }
        .animation(.snappy, value: recording)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in pressBegan() }
                .onEnded { _ in pressEnded() }
        )
        // The member's own photos: the camera's are felt more softly
        // (`keepAuto`).
        .sensoryFeedback(.impact(weight: .medium), trigger: shots.filter { !auto.ids.contains($0.id) }.count)
        .sensoryFeedback(.start, trigger: recording)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(recording ? "Recording" : "Take a photo")
        .accessibilityHint("Hold to record up to 20 seconds")
        .accessibilityAction { take() }
        .accessibilityIdentifier("scan.take")
    }

    /// The finger is down: a hold of a third of a second starts recording.
    private func pressBegan() {
        guard !pressing else { return }
        pressing = true
        guard !working || recording else { return }
        holdTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, pressing, !recording else { return }
            startRecording()
        }
    }

    /// The finger is up: the recording ends, or a tap takes a photo.
    private func pressEnded() {
        pressing = false
        holdTask?.cancel()
        holdTask = nil
        if recording {
            stopRecording()
        } else if !working {
            take()
        }
    }

    private func startRecording() {
        guard !recording, shots.count < ScanFlow.photoLimit else { return }
        let place = world.places.fix
        recording = true
        recorded = 0
        world.trail.mark("scan: recording")
        if world.drawn || camera.state != .running {
            guard world.drawn else {
                recording = false
                return
            }
            // The stand-in camera: a drawn frame every second.
            drawnTask = Task {
                while !Task.isCancelled {
                    drawn += 1
                    recorded += 1
                    keep(DrawnPhotos.draw("camera \(drawn)"), place: place, at: world.now())
                    try? await Task.sleep(for: .seconds(CameraModel.every))
                }
            }
        } else {
            camera.startRecording { frame in
                guard recording, shots.count < ScanFlow.photoLimit else { return }
                recorded += 1
                keep(frame, place: world.places.fix ?? place, at: world.now())
            }
        }
        ring = 0
        withAnimation(.linear(duration: CameraModel.longest)) {
            ring = 1
        }
        limitTask = Task {
            try? await Task.sleep(for: .seconds(CameraModel.longest))
            guard !Task.isCancelled else { return }
            stopRecording()
        }
    }

    private func stopRecording() {
        guard recording else { return }
        recording = false
        camera.stopRecording()
        drawnTask?.cancel()
        drawnTask = nil
        limitTask?.cancel()
        limitTask = nil
        withAnimation(.easeOut(duration: 0.2)) {
            ring = 0
        }
        world.trail.mark("scan: recorded \(recorded) frames")
    }

    private func circle(_ symbol: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
        }
        .glassEffect(.clear.interactive(), in: .circle)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    /// A photo from the camera, with where the phone is now if it knows. The
    /// simulator and UI tests have no camera: a drawn photo.
    private func take() {
        let place = world.places.fix
        let at = world.now()
        if world.drawn || camera.state != .running {
            guard world.drawn else { return }
            drawn += 1
            keep(DrawnPhotos.draw("camera \(drawn)"), place: place, at: at)
            return
        }
        working = true
        Task {
            let image = await camera.shoot()
            working = false
            guard let image else {
                note = "The camera gave no photo. Try again."
                return
            }
            keep(image, place: place, at: at)
        }
    }

    private func keep(_ image: UIImage, place: Fix?, at: Date) {
        working = true
        // From where around the cat it was taken, when ARKit's camera
        // took it with the cat placed (`CameraModel.stood`): kept with
        // the photo, on the phone.
        let stance = camera.stood
        Task {
            let made = await Task.detached(priority: .userInitiated) {
                Pictures.chosen(image: image, gallery: false, capturedAt: at, place: place)
            }.value
            working = false
            if let made {
                // Its angle is said only now that the photo is kept: the
                // encounter's zero is never a photo that was dropped.
                let angle = angles.of(stance)
                shots.append(made.at(angle))
                // Its view is one the camera need not take again, and
                // the card's guess takes it in.
                auto.noted(stance)
                lookAtShots()
                world.trail.mark("scan: took a photo\(place == nil ? ", no place yet" : "")\(ShotAngle.words(angle))")
            } else {
                note = "The photo could not be made into a JPEG. Take it again."
            }
        }
    }

    /// The phone's photos, read side by side and each made no larger than
    /// the app sends while it is read (`Pictures.fromGallery`): one by one
    /// at full size, twenty took long enough to look stuck (the owner,
    /// 2026-12-02). They join in the order they were chosen.
    private func read(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        picked = []
        working = true
        defer { working = false }
        let made: [Chosen?] = await withTaskGroup(of: (Int, Chosen?).self) { group in
            for (index, item) in items.enumerated() {
                group.addTask {
                    guard let data = try? await item.loadTransferable(type: Data.self) else {
                        return (index, nil)
                    }
                    return (index, Pictures.fromGallery(data))
                }
            }
            var found = [Chosen?](repeating: nil, count: items.count)
            for await (index, chosen) in group {
                found[index] = chosen
            }
            return found
        }
        let room = max(0, ScanFlow.photoLimit - shots.count)
        let read = made.compactMap { $0 }
        shots.append(contentsOf: read.prefix(room))
        let refused = made.count - read.count
        world.trail.mark("scan: chose \(read.count) from the gallery")
        if refused > 0 {
            note = refused == 1
                ? "One photo could not be read. It may be a video, or not on this phone yet."
                : "\(refused) photos could not be read. They may be videos, or not on this phone yet."
        }
    }

    // ------------------------------------------------------------ which cat

    /// The last photo, still, behind "Which cat is it?". Before anything is
    /// said, the way back is "Retake" (top trailing, §13): the camera, every photo kept (the
    /// question about leaving is asked there, where no sheet is up). Once
    /// the photos are sent (back from the cat met), the way out sends
    /// them as "Not sure".
    private var frozen: some View {
        ZStack {
            if catching {
                // The answer's moment: ARKit's picture again, and in it
                // the card turning where the cat was (`celebrate`).
                SpacePreview(camera: camera, catFrame: $catFrame, photos: world.photos, still: true)
                    .ignoresSafeArea()
            } else {
                Color.black
                    .overlay {
                        if let hero {
                            Image(uiImage: hero)
                                .resizable()
                                .scaledToFill()
                        }
                    }
                    .clipped()
                    .ignoresSafeArea()
            }
        }
        .onDisappear {
            // The question is over, answered or not: ARKit's session,
            // kept behind it for the answer's moment, is let go.
            camera.letGo()
        }
        .overlay(alignment: .top) {
            HStack {
                Spacer()
                if outbox.flow == nil && fromLive {
                    // Opened from the card: the way back keeps nothing.
                    Button {
                        leaveLive()
                    } label: {
                        Label("Not sure", systemImage: "questionmark")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .frame(height: 44)
                    }
                    .glassEffect(.clear.interactive(), in: .capsule)
                    .accessibilityIdentifier("scan.live-unsure")
                } else if outbox.flow == nil {
                    Button {
                        world.trail.mark("scan: retake")
                        // Back in the camera's hands, where photos are taken
                        // out and added: the draft goes, and the next Ready
                        // keeps what is there then (the reviewer, #233).
                        outbox.dropDraft()
                        selected = nil
                        stage = .camera
                    } label: {
                        Label("Retake", systemImage: "arrow.counterclockwise")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .frame(height: 44)
                    }
                    .glassEffect(.clear.interactive(), in: .capsule)
                    .accessibilityIdentifier("scan.retake")
                } else {
                    circle("xmark", label: "Close", id: "which.close") {
                        Task { await sendUnsure() }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .opacity(catching ? 0 : 1)
            .allowsHitTesting(!catching)
        }
    }

    /// "Ready": the model looks at the photos while the cats are listed. A
    /// case's photos go to the case form instead.
    private func ready() {
        guard !shots.isEmpty else { return }
        if composing {
            // Photos for a new post: back to it.
            world.trail.mark("compose: \(shots.count) photos")
            stage = .compose
            return
        }
        // Signed out, on the home (it opens for anyone): a cat met is
        // counted to an account, so "Sign in to collect this cat" comes
        // first, and Ready goes on once someone is signed in.
        if let home, !session.signedIn {
            home.signIn(.collect) {
                ready()
            }
            return
        }
        if alone {
            Task { await sendForCase() }
            return
        }
        world.trail.mark("scan: ready, \(shots.count) photos")
        outbox.keepDraft(shots)
        hero = shots.last.flatMap { UIImage(data: $0.jpeg) } ?? shots.last?.thumb
        world.recognizer.look(shots.map { (id: $0.id, jpeg: $0.jpeg) })
        guess = nil
        selected = nil
        // ARKit's camera stays up a while behind the question, looking
        // at nothing, for the answer's moment (`celebrate`).
        camera.linger()
        stage = .which
        Task { await makeGuess(photoIds: shots.map(\.id)) }
    }

    private func loadCats() async {
        guard cats.isEmpty else { return }
        catsFailed = nil
        do {
            cats = try await world.backend.cats()
            world.trail.mark("scan: \(cats.count) cats listed")
        } catch {
            if (error as? ApiError)?.status == 401 { return }
            catsFailed = (error as? ApiError)?.message ?? "The cats could not be read. Try again."
        }
    }

    /// The model's guess, once per "Ready"; the best match is chosen first,
    /// as the design asks (§13). With no model there is no guess, and the
    /// member browses.
    private func makeGuess(photoIds: [String]) async {
        guard recognizer.phase == .loading || recognizer.phase == .ready else { return }
        guessing = true
        if cats.isEmpty {
            await loadCats()
        }
        let found = await recognizer.guess(photoIds: photoIds, cats: Set(cats.map(\.id)))
        guessing = false
        // A guess opened from the card stays as it stood when it was tapped.
        guard stage == .which || stage == .compose, !fromLive, let found else { return }
        guess = found
        if selected == nil {
            selected = found.shownIds.first
        }
        world.trail.mark("scan: guess shown, \(min(found.ranked.count, Guess.shown)) cats")
    }

    /// "Download now" on "Which cat is it?" in Low Data Mode: the model
    /// comes over it this once, in the background as ever, and then
    /// guesses these photos.
    private func downloadModel() {
        world.trail.mark("scan: model download asked for")
        world.recognizer.prepare(admin: admin, anyway: true)
        guard !shots.isEmpty else { return }
        world.recognizer.look(shots.map { (id: $0.id, jpeg: $0.jpeg) })
        Task { await makeGuess(photoIds: shots.map(\.id)) }
    }

    /// The photos sent, once, as one encounter; then what was said, kept with
    /// the flow.
    private func commit(_ change: (inout ScanFlow) -> Void) async -> Bool {
        // A new post never joins a scan already open: its photos would not
        // be sent (resume() opens such a scan instead of a new post).
        if composing, let open = outbox.flow, open.encounterId != composeSent {
            note = "Another scan is still open. Finish it first."
            return false
        }
        if outbox.flow == nil {
            let photos = shots
            guard !photos.isEmpty else { return false }
            working = true
            defer { working = false }
            do {
                try await world.outbox.send(photos, lateFix: world.places.fix)
                // In the queue now: the draft of them goes.
                world.outbox.dropDraft()
                world.trail.mark("scan: sent \(photos.count) photos")
            } catch {
                world.trail.mark("scan: not kept (\(Auth.kind(error)))")
                note = "The photos could not be kept on this phone, so nothing was sent. Is its storage full?"
                return false
            }
        }
        guard var flow = outbox.flow else { return false }
        if flow.guess == nil, let guess, guess.whole {
            flow.guess = guess
        }
        change(&flow)
        outbox.keepFlow(flow)
        return true
    }

    private func meet(_ cat: Cat) async {
        await keepLive()
        let ok = await commit { flow in
            flow.catId = cat.id
            flow.catName = cat.name
            flow.unsure = false
            flow.proposal = nil
            flow.proposalId = nil
            flow.step = .post
        }
        guard ok else { return }
        world.trail.mark("scan: cat chosen")
        detail = nil
        // First or again, from what the phone read before this answer:
        // nothing waits for the server, and nothing more is sent.
        meeting = CollectionMemory.shared.meeting(
            cat,
            encounterId: outbox.flow?.encounterId ?? "",
            cats: cats,
            member: session.me?.userId,
            now: world.now()
        )
        unlock = meeting.unlock
        // ARKit's "caught" moment first, then the cat met with its unlock.
        await celebrate(cat)
        stage = .met
        if let read = try? await world.backend.cat(id: cat.id) {
            detail = read
        }
    }

    /// The cat is said. Where ARKit's camera is still up behind the
    /// question, its picture comes back for a second with the card in
    /// it, that cat on it, turning with a burst of sparks where the cat
    /// was (ARCard.swift); then on to the cat met, as ever. The photos
    /// are in the queue by now. With any other camera there is no
    /// moment, and this returns at once.
    private func celebrate(_ cat: Cat) async {
        guard camera.lingers else { return }
        catching = true
        let face = CardFace(catId: cat.id, name: cat.name, met: 0, cover: cat.coverMedium ?? cat.cover, said: true)
        await camera.caught(face, photos: world.photos)
        catching = false
    }

    private func newCat(_ proposal: ScanFlow.Proposal) async {
        await keepLive()
        let ok = await commit { flow in
            flow.catId = nil
            flow.catName = nil
            flow.unsure = false
            flow.proposal = proposal
            flow.proposalId = nil
            flow.step = .post
        }
        guard ok else { return }
        world.trail.mark("scan: new cat")
        detail = nil
        stage = .met
    }

    /// "Not this cat": back to the candidates. What was said is taken back;
    /// the photos are sent already.
    private func backToWhich() {
        guard var flow = outbox.flow, !flow.ended else { return }
        flow.catId = nil
        flow.catName = nil
        flow.proposal = nil
        flow.proposalId = nil
        flow.step = .which
        outbox.keepFlow(flow)
        world.trail.mark("scan: not this cat")
        stage = .which
    }

    /// Closed with photos and no cat said: they go, as "Not sure". Signed
    /// out, on the home, once someone is signed in.
    private func sendUnsure() async {
        if let home, !session.signedIn {
            home.signIn(.send) {
                Task { await sendUnsure() }
            }
            return
        }
        let ok = await commit { flow in
            flow.catId = nil
            flow.catName = nil
            flow.proposal = nil
            flow.proposalId = nil
            flow.unsure = true
            flow.step = .post
        }
        guard ok, let flow = outbox.flow, let writes = flow.writes() else { return }
        if writes.pick != nil {
            outbox.finish(encounterId: flow.encounterId, pick: writes.pick, proposal: nil, post: nil)
        }
        world.trail.mark("scan: not sure")
        close()
    }

    /// "Done": the meeting counts, with no post. A new cat's proposal asks
    /// for the terms first, as every write for others does.
    private func done() async {
        guard var flow = outbox.flow, !flow.ended else {
            close()
            return
        }
        if flow.proposal != nil {
            do {
                guard try await session.termsFirst() else { return }
            } catch {
                if (error as? ApiError)?.status == 401 { return }
                note = (error as? ApiError)?.message ?? "Try again."
                return
            }
            guard let now = outbox.flow else { return }
            flow = now
            flow.proposalId = flow.proposalId ?? Ulid.make()
        }
        flow.postId = nil
        outbox.keepFlow(flow)
        guard let writes = flow.writes() else { return }
        if writes.pick != nil || writes.proposal != nil {
            outbox.finish(encounterId: flow.encounterId, pick: writes.pick, proposal: writes.proposal, post: nil)
        }
        world.trail.mark(writes.proposal != nil ? "scan: new cat added, no post" : "scan: met, no post")
        close()
    }

    private func goPost() {
        guard let flow = outbox.flow else { return }
        text = flow.text
        shareRegion = flow.shareRegion
        excluded = []
        stage = .post
    }

    /// "Post": the terms first; then the pick or the proposal and the post,
    /// behind the photos, each made once so a retry is the same.
    private func post() async {
        guard !posting, outbox.flow != nil else { return }
        posting = true
        defer { posting = false }
        do {
            guard try await session.termsFirst() else { return }
        } catch {
            if (error as? ApiError)?.status == 401 { return }
            note = (error as? ApiError)?.message ?? "Try again."
            return
        }
        guard var flow = outbox.flow, !flow.ended else { return }
        flow.text = ScanFlow.cut(text)
        flow.shareRegion = shareRegion
        flow.postId = flow.postId ?? Ulid.make()
        if flow.proposal != nil {
            flow.proposalId = flow.proposalId ?? Ulid.make()
        }
        outbox.keepFlow(flow)
        guard let writes = flow.writes(), var made = writes.post else { return }
        let chosen = made.photoIds.filter { !excluded.contains($0) }
        made.photoIds = chosen.isEmpty ? made.photoIds : chosen
        outbox.finish(encounterId: flow.encounterId, pick: writes.pick, proposal: writes.proposal, post: made)
        let claim = writes.proposal != nil ? ", a new cat" : flow.catId == nil ? ", no cat" : ", with its cat"
        world.trail.mark("scan: post queued\(claim)")
        close()
    }

    // ------------------------------------------------------------ a new post

    /// The cat line of a new post: the cat chosen, the new cat, or a prompt.
    private var composeCatLine: String {
        if let proposal = composeProposal {
            return proposal.name.map { "New cat: \($0)" } ?? "New cat"
        }
        return composeCat?.shownName ?? "Which cat is it?"
    }

    /// "Which cat is it?" for a new post: the model's guess over its
    /// photos, the cat already chosen chosen again.
    private func openCatChoice() {
        guard !shots.isEmpty else { return }
        world.recognizer.look(shots.map { (id: $0.id, jpeg: $0.jpeg) })
        selected = composeCat?.id
        guess = nil
        choosingCat = true
        Task { await makeGuess(photoIds: shots.map(\.id)) }
    }

    /// "Post": the photos go as one encounter, with the cat (or the new
    /// cat) said, then the post behind them, as from the cat met.
    private func composePost() async {
        guard !shots.isEmpty else {
            libraryOpen = true
            return
        }
        guard composeCat != nil || composeProposal != nil else {
            openCatChoice()
            return
        }
        // The terms before anything is queued: a "no" or a failed save
        // leaves the photos on this page, and Post can be tapped again
        // (the reviewer, #248).
        do {
            guard try await session.termsFirst() else { return }
        } catch {
            if (error as? ApiError)?.status == 401 { return }
            note = (error as? ApiError)?.message ?? "Try again."
            return
        }
        let cat = composeCat
        let proposal = composeProposal
        let ok = await commit { flow in
            flow.catId = cat?.id
            flow.catName = cat?.name
            flow.unsure = false
            flow.proposal = proposal
            flow.proposalId = nil
            flow.step = .post
        }
        guard ok else { return }
        composeSent = outbox.flow?.encounterId
        await post()
    }

    /// Leaving a new post: nothing to lose leaves at once; photos or words
    /// ask first.
    private func leaveCompose() {
        if shots.isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            world.trail.mark("compose: left")
            close()
        } else {
            discardingPost = true
        }
    }

    // ------------------------------------------------------------ cases

    private func openCase() {
        guard let flow = outbox.flow else { return }
        world.trail.mark("case: line tapped")
        caseDraft = CaseDraft(flow: flow)
    }

    /// A case on its own: the photos sent, then the form.
    private func sendForCase() async {
        let photos = shots
        working = true
        defer { working = false }
        do {
            try await world.outbox.send(photos, lateFix: world.places.fix, alone: true)
            world.trail.mark("scan: sent \(photos.count) photos")
        } catch {
            world.trail.mark("scan: not kept (\(Auth.kind(error)))")
            note = "The photos could not be kept on this phone, so nothing was sent. Is its storage full?"
            return
        }
        shots = []
        alone = false
        if let flow = outbox.flow {
            caseDraft = CaseDraft(flow: flow)
        }
    }

    /// The form closed: a case on its own ends Scan, sent or not (its photos
    /// are sent either way); one from a cat met goes back to it.
    private func caseClosed() {
        if outbox.flow?.isAlone == true {
            close()
        }
    }

    // ------------------------------------------------------------ the way out

    /// What the last launch left: a flow half done opens where it was.
    private func resume() {
        guard let flow = outbox.flow else {
            // A new post keeps nothing between launches.
            if composing {
                return
            }
            // Photos left at "Which cat is it?" by an app iOS closed: back
            // to it, as they were.
            Task {
                let back = await outbox.draft()
                guard !back.isEmpty else { return }
                world.trail.mark("scan: \(back.count) photos back from before")
                guard shots.isEmpty, stage == .camera, outbox.flow == nil else { return }
                shots = back
                ready()
            }
            return
        }
        if flow.ended {
            outbox.clear()
            return
        }
        // A scan left half done comes first: "+" opens it, not a new post
        // mixed into it, whose photos its Post would never send (the
        // reviewer, #248).
        if composing {
            composing = false
            stage = .camera
            world.trail.mark("compose: an open scan comes back first")
        }
        hero = flow.photos.last.flatMap { outbox.flowThumbs[$0.id] }
        if flow.isAlone {
            caseDraft = CaseDraft(flow: flow)
        } else if flow.catId != nil || flow.proposal != nil {
            stage = .met
            if let catId = flow.catId {
                Task { detail = try? await world.backend.cat(id: catId) }
            }
        } else {
            guess = flow.guess
            selected = flow.guess?.shownIds.first
            stage = .which
        }
    }

    /// Scan ends: the flow leaves the screen (what it queued goes on). On
    /// the home the camera stays, fresh, for the next cat; over the tabs,
    /// the tabs are back.
    private func close() {
        if outbox.flow != nil {
            outbox.clear()
        }
        // Sent, or left: nothing to bring back.
        outbox.dropDraft()
        shots = []
        liveFrames = []
        fromLive = false
        if home != nil {
            fresh()
        } else {
            dismiss()
        }
    }

    /// The home's camera after a scan: as it opens, for the next cat. What
    /// the scan held on screen goes; what it queued goes on.
    private func fresh() {
        stopRecording()
        alone = false
        caseDraft = nil
        hero = nil
        guess = nil
        guessing = false
        selected = nil
        detail = nil
        meeting = .unknown
        unlock = nil
        text = ""
        shareRegion = true
        excluded = []
        auto.fresh()
        // Another encounter: its first photo is its own zero.
        angles = Angles()
        catching = false
        stage = .camera
        world.trail.mark("scan: the camera again")
    }
}

/// One photo, square, with "from the gallery" on it when it is.
struct Tile: View {
    let image: UIImage?
    let gallery: Bool

    var body: some View {
        Color(.secondarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    ProgressView()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .bottomLeading) {
                if gallery {
                    Text("from the gallery")
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.regularMaterial, in: Capsule())
                        .padding(6)
                        .accessibilityIdentifier("scan.mark.gallery")
                }
            }
    }
}

/// Making what was taken or chosen into what the API takes: a JPEG of 20
/// MB at most, upright.
enum Pictures {
    static let limit = 20 * 1024 * 1024

    /// A photo from the gallery, in whatever format it is (HEIC, PNG, ...).
    /// It is drawn again as a JPEG, which also leaves the file's own place
    /// (its EXIF) behind: a gallery photo carries no place at all. When it
    /// was taken is read first and sent apart.
    static func fromGallery(_ data: Data) -> Chosen? {
        // Decoded straight to the size sent, the right way up: a photo of
        // twelve million pixels decoded whole and then made smaller took
        // seconds a photo (the owner, 2026-12-02).
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Pictures.longest,
        ] as [CFString: Any] as CFDictionary
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
        else { return nil }
        return chosen(image: UIImage(cgImage: small), gallery: true, capturedAt: takenAt(data), place: nil)
    }

    static func chosen(image: UIImage, gallery: Bool, capturedAt: Date?, place: Fix?) -> Chosen? {
        guard let jpeg = jpeg(image) else { return nil }
        return Chosen(
            id: Ulid.make(),
            jpeg: jpeg,
            thumb: Shrink.thumb(image),
            gallery: gallery,
            capturedAt: capturedAt,
            place: gallery ? nil : place
        )
    }

    /// The longest side a photo is sent at, in pixels: the server's largest
    /// picture is 1024 and the model reads 224, and a phone's full twelve
    /// million pixels made each photo seconds of work and megabytes to
    /// send.
    static let longest: CGFloat = 2048

    static func jpeg(_ image: UIImage) -> Data? {
        var picture = upright(image)
        let side = max(picture.size.width, picture.size.height)
        if side > longest {
            picture = scaled(picture, by: longest / side)
        }
        for _ in 0..<3 {
            for quality in [0.9, 0.75, 0.6] {
                if let data = picture.jpegData(compressionQuality: quality), data.count <= limit {
                    return data
                }
            }
            // Still too large: smaller, and again.
            picture = scaled(picture, by: 0.7)
        }
        return nil
    }

    /// What goes to storage: the queue's photo as it is, or smaller when
    /// it is larger than `longest` on a side. A photo queued before the
    /// app made them that size is five to twenty megabytes, which a
    /// phone's link took minutes to send and never finished (the owner's
    /// phone, 2026-12-02). Decoded straight to that size, as a gallery
    /// photo is; drawn upright already, it has no turn to keep.
    static func sendable(_ data: Data) -> Data {
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int,
            CGFloat(max(width, height)) > longest
        else { return data }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longest,
        ] as [CFString: Any] as CFDictionary
        guard
            let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
            let jpeg = UIImage(cgImage: small).jpegData(compressionQuality: 0.9),
            jpeg.count < data.count
        else { return data }
        return jpeg
    }

    /// The pixels the right way up, so nothing after depends on a flag.
    private static func upright(_ image: UIImage) -> UIImage {
        guard image.imageOrientation != .up else { return image }
        return scaled(image, by: 1)
    }

    private static func scaled(_ image: UIImage, by factor: CGFloat) -> UIImage {
        let size = CGSize(width: (image.size.width * factor).rounded(), height: (image.size.height * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// When the photo was taken, from its EXIF, in the phone's own zone.
    static func takenAt(_ data: Data) -> Date? {
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
            let original = exif[kCGImagePropertyExifDateTimeOriginal] as? String
        else { return nil }
        let reader = DateFormatter()
        reader.locale = Locale(identifier: "en_US_POSIX")
        reader.timeZone = .current
        reader.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return reader.date(from: original)
    }
}
