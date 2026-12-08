import ARKit
import AVFoundation
import Combine
import CoreImage
import RealityKit
import SwiftUI
import UIKit

// The live camera in ARKit (the owner, 2026-12-08: "I want it to look like
// Pokémon Go: AR, real 3D"). On the plain scan, the back camera is an
// ARKit world-tracking session drawn by RealityKit, so the phone knows
// where it is in the room, the cat gets a place there, and the guess card
// is a thing in that place (ARCard.swift) instead of a picture over the
// video. `CameraModel` (Camera.swift) decides when this camera is the one
// up; the front camera, a case, a new post, UI tests and a phone with no
// world tracking keep AVFoundation's.
//
// What it does not change:
//
// - The frames are looked at by the same `CatWatcher` at the same rates:
//   Vision about six times a second, live recognition's frames at most
//   twice a second and one at a time, a hold's frames about every second.
//   ARKit's `capturedImage` comes on its side exactly as AVFoundation's
//   frames do, so the watcher uprights it the same way and the model reads
//   the same pixels.
// - Recognition reads pixels and nothing else. This is plain world
//   tracking: no scene reconstruction, no depth semantics, nothing of the
//   LiDAR or of any depth map asked for or read (CLAUDE.md, "No depth
//   sensor"). The cat's place comes from a raycast against the planes
//   ARKit estimates from the picture, or from its feature points, and is
//   used to draw the card and to say from where a photo was taken. Neither
//   reaches the model.
// - Pointing sends nothing and writes nothing. A place in the room, a
//   camera pose and a tracking state stay in memory; the trail gets kinds
//   and numbers.
// - No new permission: the camera's, already given.
//
// Never run where it was written: Swift is not compiled on Linux and the
// simulator has no ARKit camera, so the pieces that touch `ARView` are
// left out of a simulator build (it has no such session to draw) and the
// rest compiles there unused.

/// What one look at ARKit's frame found: the cat's box, where that is on
/// the screen, and where the cat is in the room when that is known.
struct Sight: Sendable {
    /// In the frame's own coordinates, as `CameraModel.catBox`.
    let box: CGRect
    /// In the preview's points; nil until the preview has a size.
    let rect: CGRect?
    /// In the tracking world's metres; nil with no surface found or
    /// tracking limited.
    let spot: SIMD3<Float>?
    /// About how tall the cat is, in metres, from its box and how far it
    /// is: how high over it the card floats.
    let tall: Float
    let world: String
}

/// A photo from ARKit's camera, upright, with where the camera stood.
struct Still: @unchecked Sendable {
    let image: CGImage
    let stance: Stance?
}

/// The ARKit session's work, off the main thread. Frames arrive on one
/// queue, which only decides whether a frame is due; the looking is done on
/// another, one frame at a time, so the session is never kept waiting and
/// never more than one of its frames is held.
final class SpaceRig: NSObject, ARSessionDelegate, @unchecked Sendable {
    /// A place from feature points needs at least this many in the box.
    static let fewest = 3
    /// The torch is on this long before a photo with the flash, in
    /// seconds: the exposure follows it.
    static let lit: Double = 0.3
    /// A still that has not come after this long, in seconds, is not
    /// waited for: the shutter must never be left waiting.
    static let patience: Double = 2.5

    /// Whether a photo asked for has been answered. Read and written on
    /// the work queue only.
    private final class Answered: @unchecked Sendable {
        var yet = false
    }

    let session: ARSession
    let watcher = CatWatcher()
    private let frames = DispatchQueue(label: "bgucats.ar.frames")
    private let work = DispatchQueue(label: "bgucats.ar.work")
    private let context = CIContext()
    private let lock = NSLock()
    // Under the lock.
    private var watching = false
    private var busy = false
    private var handed: Double = -1
    private var viewport = CGSize.zero
    private var world = ""
    // On the work queue only.
    private var current: ARFrame?
    private var seenIn = CGSize.zero
    private var spot: SIMD3<Float>?
    private var lastBox: CGRect?

    /// Each called off the main thread. Set before the session first runs.
    var sighted: (@Sendable (Sight?) -> Void)?
    var tracked: (@Sendable (String) -> Void)?
    var failed: (@Sendable () -> Void)?
    var interrupted: (@Sendable (Bool) -> Void)?

    init(session: ARSession) {
        self.session = session
        super.init()
        session.delegate = self
        session.delegateQueue = frames
        watcher.seen = { [weak self] box in
            self?.saw(box)
        }
    }

    /// Plain world tracking, and that is all of it: where the phone is,
    /// and the planes it can make out, for placing the card. Nothing of
    /// the depth sensor is asked for.
    static func plan() -> ARWorldTrackingConfiguration {
        let plan = ARWorldTrackingConfiguration()
        plan.worldAlignment = .gravity
        plan.planeDetection = [.horizontal, .vertical]
        plan.environmentTexturing = .none
        plan.isLightEstimationEnabled = false
        // The format whose stills are the camera's full size.
        if let sharp = ARWorldTrackingConfiguration.recommendedVideoFormatForHighResolutionFrameCapturing {
            plan.videoFormat = sharp
        }
        return plan
    }

    /// Starts the session in a new world: tracking from nothing, no
    /// anchors kept. Answers with the world's id, made here and never
    /// made twice: a count would start again with each launch, and a
    /// photo back from a draft would pass for one of a new world.
    @discardableResult
    func run() -> String {
        lock.lock()
        world = UUID().uuidString
        handed = -1
        let now = world
        lock.unlock()
        work.async {
            self.spot = nil
            self.lastBox = nil
        }
        session.run(SpaceRig.plan(), options: [.resetTracking, .removeExistingAnchors])
        return now
    }

    func pause() {
        watch(false)
        session.pause()
    }

    /// Whether frames are looked at. Off, the session tracks and nothing
    /// else happens.
    func watch(_ on: Bool) {
        lock.lock()
        watching = on
        lock.unlock()
    }

    /// The preview's size, in points.
    func fit(_ size: CGSize) {
        lock.lock()
        viewport = size
        lock.unlock()
    }

    private func worldNow() -> String {
        lock.lock()
        defer { lock.unlock() }
        return world
    }

    /// A hold's frames, each with where the camera stood, until
    /// `stopBurst`.
    func startBurst(every: Double, _ kept: @escaping @Sendable (CGImage, Stance?) -> Void) {
        work.async {
            self.watcher.burstFront = false
            self.watcher.burstEvery = every
            self.watcher.burst = { [weak self] picture in
                kept(picture, self?.standing())
            }
        }
    }

    func stopBurst() {
        work.async {
            self.watcher.burst = nil
        }
    }

    /// Live recognition's frames, each with where the camera stood, until
    /// `stopLive`.
    func startLive(_ made: @escaping @Sendable (LiveFrame) -> Void) {
        work.async {
            self.watcher.liveFront = false
            self.watcher.live = { [weak self] frame in
                var placed = frame
                placed.stance = self?.standing()
                made(placed)
            }
        }
    }

    func stopLive() {
        work.async {
            self.watcher.live = nil
        }
    }

    /// The last live frame has been looked at: the next may be made.
    func liveDone() {
        work.async {
            self.watcher.liveBusy = false
        }
    }

    // ------------------------------------------------------------ frames

    /// Every frame of the session comes here; about six a second go on,
    /// and none while one is being looked at.
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let now = frame.timestamp
        lock.lock()
        let due = watching && !busy && (handed < 0 || now - handed >= CatWatcher.every || now < handed)
        if due {
            busy = true
            handed = now
        }
        let size = viewport
        lock.unlock()
        guard due else { return }
        work.async {
            self.current = frame
            self.seenIn = size
            // ARKit's picture is the sensor's, on its side, as
            // AVFoundation's frames are: the watcher treats it the same.
            self.watcher.look(frame.capturedImage, at: frame.timestamp)
            self.current = nil
            self.lock.lock()
            self.busy = false
            self.lock.unlock()
        }
    }

    /// The watcher found a cat in the frame in hand, or says it is gone.
    private func saw(_ box: CGRect?) {
        guard let box, let frame = current else {
            spot = nil
            lastBox = nil
            sighted?(nil)
            return
        }
        // A box that shares nothing with the last one is another cat, as
        // live recognition's window has it: its place is found afresh.
        if let lastBox, !lastBox.intersects(box) {
            spot = nil
        }
        lastBox = box
        let camera = frame.camera
        let eye = SpaceRig.place(camera.transform)
        if case .normal = camera.trackingState {
            if let found = place(box, in: frame) {
                let far = Double(simd_distance(eye, found))
                if far >= Stance.nearest, far <= Stance.farthest {
                    spot = found
                }
            }
        } else {
            // Tracking is limited: where things are is not known well
            // enough to draw on, or to measure an angle from.
            spot = nil
        }
        // The cat's height: its box runs along the sensor's long side,
        // which is the screen's height on a phone held upright.
        var tall: Float = 0
        let focal = camera.intrinsics.columns.0.x
        if let spot, focal > 0 {
            let pixels = Float(box.width) * Float(camera.imageResolution.width)
            tall = pixels * simd_distance(eye, spot) / focal
        }
        var rect: CGRect?
        let size = seenIn
        if size.width > 0, size.height > 0 {
            // From the frame's own coordinates to the preview's, which
            // shows the frame turned upright and cut to fill.
            let shown = box.applying(frame.displayTransform(for: .portrait, viewportSize: size))
            let fitted = CGRect(
                x: shown.minX * size.width,
                y: shown.minY * size.height,
                width: shown.width * size.width,
                height: shown.height * size.height
            )
            let whole = fitted.origin.x.isFinite && fitted.origin.y.isFinite
                && fitted.width.isFinite && fitted.height.isFinite
            if whole && fitted.width > 0 && fitted.height > 0 {
                rect = fitted
            }
        }
        sighted?(Sight(box: box, rect: rect, spot: spot, tall: tall, world: worldNow()))
    }

    /// Where in the room the middle of the cat's box is: a raycast against
    /// the planes ARKit estimates from the picture; failing that, the
    /// feature point of middle distance among those inside the box.
    private func place(_ box: CGRect, in frame: ARFrame) -> SIMD3<Float>? {
        let middle = CGPoint(x: box.midX, y: box.midY)
        let query = frame.raycastQuery(from: middle, allowing: .estimatedPlane, alignment: .any)
        if let hit = session.raycast(query).first {
            return SpaceRig.place(hit.worldTransform)
        }
        return points(in: box, of: frame)
    }

    private func points(in box: CGRect, of frame: ARFrame) -> SIMD3<Float>? {
        guard let cloud = frame.rawFeaturePoints else { return nil }
        let camera = frame.camera
        let size = camera.imageResolution
        guard size.width > 0, size.height > 0 else { return nil }
        let inside = box.insetBy(dx: box.width * 0.1, dy: box.height * 0.1)
        let back = camera.transform.inverse
        var found: [(far: Float, at: SIMD3<Float>)] = []
        for point in cloud.points {
            // In the camera's own space it looks along -z.
            let seen = back * SIMD4<Float>(point.x, point.y, point.z, 1)
            guard seen.z < 0 else { continue }
            // The sensor's picture is the landscape one.
            let pixel = camera.projectPoint(point, orientation: .landscapeRight, viewportSize: size)
            let spotted = CGPoint(x: pixel.x / size.width, y: pixel.y / size.height)
            if inside.contains(spotted) {
                found.append((far: -seen.z, at: point))
            }
        }
        guard found.count >= SpaceRig.fewest else { return nil }
        found.sort { $0.far < $1.far }
        return found[found.count / 2].at
    }

    /// Where the camera stands around the cat in the frame in hand; nil
    /// with no frame in hand or no place for the cat.
    private func standing() -> Stance? {
        guard let frame = current else { return nil }
        return standing(frame)
    }

    private func standing(_ frame: ARFrame) -> Stance? {
        guard let spot else { return nil }
        return Stance.of(eye: SpaceRig.place(frame.camera.transform), cat: spot, world: worldNow())
    }

    static func place(_ transform: simd_float4x4) -> SIMD3<Float> {
        let at = transform.columns.3
        return SIMD3<Float>(at.x, at.y, at.z)
    }

    // ------------------------------------------------------------ a photo

    /// One photo: ARKit's full-resolution still, taken without stopping
    /// tracking; where the phone gives none, the video's latest frame.
    /// Upright and no larger than any photo sent. `done` also says whether
    /// it was the full still.
    func shoot(flash: Bool, _ done: @escaping @Sendable (Still?, Bool) -> Void) {
        work.async {
            let lit = flash && SpaceRig.torch(true)
            // Answered once, on the work queue: by the still, or, if
            // ARKit says nothing for `patience` seconds (a session
            // paused under the tap), by the frame there is.
            let answered = Answered()
            let answer: @Sendable (ARFrame?, Bool) -> Void = { got, full in
                self.work.async {
                    guard !answered.yet else { return }
                    answered.yet = true
                    if lit {
                        SpaceRig.torch(false)
                    }
                    guard let got, let image = self.still(got.capturedImage) else {
                        done(nil, full)
                        return
                    }
                    done(Still(image: image, stance: self.standing(got)), full)
                }
            }
            let take: @Sendable () -> Void = {
                self.session.captureHighResolutionFrame { frame, _ in
                    answer(frame ?? self.session.currentFrame, frame != nil)
                }
                self.work.asyncAfter(deadline: .now() + SpaceRig.patience) {
                    answer(self.session.currentFrame, false)
                }
            }
            if lit {
                self.work.asyncAfter(deadline: .now() + SpaceRig.lit, execute: take)
            } else {
                take()
            }
        }
    }

    /// The flash: ARKit owns the camera, so its light is the torch of the
    /// device ARKit says may be configured. Answers with whether it took.
    @discardableResult
    static func torch(_ on: Bool) -> Bool {
        let mode: AVCaptureDevice.TorchMode = on ? .on : .off
        guard
            let device = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera,
            device.hasTorch, device.isTorchAvailable, device.isTorchModeSupported(mode)
        else {
            return false
        }
        do {
            try device.lockForConfiguration()
        } catch {
            return false
        }
        device.torchMode = mode
        device.unlockForConfiguration()
        return true
    }

    /// A frame as the phone is held, its longer side `Pictures.longest` at
    /// most: made that size here, so twelve million pixels are never drawn
    /// twice.
    private func still(_ buffer: CVPixelBuffer) -> CGImage? {
        var image = CIImage(cvPixelBuffer: buffer).oriented(.right)
        let side = max(image.extent.width, image.extent.height)
        if side > Pictures.longest {
            image = image.applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: Pictures.longest / side,
                kCIInputAspectRatioKey: 1.0,
            ])
        }
        return context.createCGImage(image, from: image.extent)
    }

    // ------------------------------------------------------------ the session's own news

    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        tracked?(SpaceRig.words(camera.trackingState))
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        failed?()
    }

    func sessionWasInterrupted(_ session: ARSession) {
        interrupted?(true)
    }

    func sessionInterruptionEnded(_ session: ARSession) {
        interrupted?(false)
    }

    /// A tracking state, for the trail: a kind, and why when limited.
    static func words(_ state: ARCamera.TrackingState) -> String {
        switch state {
        case .normal:
            return "normal"
        case .notAvailable:
            return "not available"
        case .limited(let reason):
            switch reason {
            case .initializing:
                return "limited (initializing)"
            case .excessiveMotion:
                return "limited (excessive motion)"
            case .insufficientFeatures:
                return "limited (insufficient features)"
            case .relocalizing:
                return "limited (relocalizing)"
            @unknown default:
                return "limited (other)"
            }
        }
    }
}

/// ARKit's camera as Scan's `CameraModel` uses it, on the main thread: the
/// session's rig, the view that draws it, the card in the room, and what
/// the trail is told.
@MainActor
final class SpaceCamera: NSObject {
    /// Whether this phone has world tracking at all. The simulator has
    /// none, so UI tests never come here.
    static var supported: Bool {
        ARWorldTrackingConfiguration.isSupported
    }

    /// The most "ar: tracking" lines of one start: the trail is eighty
    /// lines for the whole app.
    static let said = 6

    let rig: SpaceRig
    let card = SpaceCard()
    #if !targetEnvironment(simulator)
    private let view: ARView
    private var ticking: (any Cancellable)?
    #endif

    /// The session is running.
    private(set) var running = false
    /// The session failed: AVFoundation's camera is the one from now on.
    private(set) var failed = false
    private(set) var box: CGRect?
    private(set) var rect: CGRect?
    /// The cat has a place in the room: the card is drawn there.
    private(set) var anchored = false
    var changed: (() -> Void)?
    var gaveUp: (() -> Void)?

    private var watching = false
    private var announced = false
    private var world = ""
    /// How many worlds this camera has started, for the trail.
    private var starts = 0
    private var trail: Trail?
    private var tap: (() -> Void)?
    // For the trail: looks with a cat, those that placed it, and how
    // often tracking changed.
    private var looks = 0
    private var placed = 0
    private var turns = 0

    override init() {
        #if targetEnvironment(simulator)
        rig = SpaceRig(session: ARSession())
        #else
        // The view's own session is the session: it is configured here
        // and nowhere else.
        view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        rig = SpaceRig(session: view.session)
        #endif
        super.init()
        rig.sighted = { [weak self] sight in
            Task { @MainActor [weak self] in
                self?.saw(sight)
            }
        }
        rig.tracked = { [weak self] words in
            Task { @MainActor [weak self] in
                self?.tracking(words)
            }
        }
        rig.failed = { [weak self] in
            Task { @MainActor [weak self] in
                self?.broke()
            }
        }
        rig.interrupted = { [weak self] began in
            Task { @MainActor [weak self] in
                self?.interrupted(began)
            }
        }
        #if !targetEnvironment(simulator)
        // A card and a shadow: none of the renderer's costlier looks.
        view.renderOptions.formUnion([.disableMotionBlur, .disableDepthOfField, .disablePersonOcclusion])
        view.scene.addAnchor(card.root)
        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
        // Each drawn frame: the card eases to the cat, floats, and turns
        // to the camera.
        ticking = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            let passed = event.deltaTime
            MainActor.assumeIsolated {
                guard let self else { return }
                self.tick(passed)
            }
        }
        #endif
    }

    /// Runs the session, in a new world, if it is not running; then looks
    /// at its frames. A session only kept for "Which cat is it?" goes on
    /// in the world it has.
    func start(trail: Trail?) {
        if let trail {
            self.trail = trail
        }
        guard !failed else { return }
        if !running {
            world = rig.run()
            starts += 1
            running = true
            looks = 0
            placed = 0
            turns = 0
            card.clear()
            announced = false
        }
        // Said once a start, as soon as there is a trail to say it in.
        if !announced, let trail = self.trail {
            announced = true
            trail.mark("ar: started, world \(starts)")
        }
        watching = true
        rig.watch(true)
    }

    /// "Which cat is it?" is up: the session tracks on and nothing is
    /// looked at.
    func rest() {
        guard running, watching else { return }
        quiet()
        trail?.mark("ar: kept for the answer")
    }

    /// Scan closed, the camera left the screen, the app did, or another
    /// camera took over: the session is paused.
    func stop() {
        quiet()
        card.clear()
        guard running else { return }
        running = false
        rig.pause()
        trail?.mark("ar: paused, \(looks) looks, \(placed) placed, tracking changed \(turns) times")
    }

    private func quiet() {
        watching = false
        rig.watch(false)
        rig.stopLive()
        rig.stopBurst()
        box = nil
        rect = nil
        anchored = false
        card.leave()
    }

    /// The session's picture goes into this view. One `ARView` is kept and
    /// moved, so coming back to the camera does not build another.
    func host(_ host: UIView) {
        #if !targetEnvironment(simulator)
        guard view.superview !== host else { return }
        view.frame = host.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(view)
        #endif
    }

    func fit(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        rig.fit(size)
    }

    /// What the card in the room shows, or nil for none.
    func show(_ face: CardFace?, photos: Photos, tap: @escaping () -> Void) {
        self.tap = tap
        card.show(face, photos: photos)
    }

    func startBurst(every: Double, _ kept: @escaping @Sendable (CGImage, Stance?) -> Void) {
        rig.startBurst(every: every, kept)
    }

    func stopBurst() {
        rig.stopBurst()
    }

    /// Live frames, handed on one at a time as AVFoundation's are: the
    /// next is not made until `saw` has returned.
    func startLive(_ saw: @escaping @MainActor (LiveFrame) async -> Void) {
        let rig = self.rig
        rig.startLive { frame in
            Task { @MainActor in
                await saw(frame)
                rig.liveDone()
            }
        }
    }

    func stopLive() {
        rig.stopLive()
    }

    /// One photo, or nil when the camera gave none.
    func shoot(flash: Bool) async -> Still? {
        guard running else { return nil }
        let rig = self.rig
        let taken: (Still?, Bool) = await withCheckedContinuation { (waiting: CheckedContinuation<(Still?, Bool), Never>) in
            rig.shoot(flash: flash) { still, full in
                waiting.resume(returning: (still, full))
            }
        }
        if taken.0 != nil, !taken.1 {
            trail?.mark("ar: no full still, the frame instead")
        }
        return taken.0
    }

    /// The member said which cat: the card, with that cat on it, turns
    /// once with a burst of sparks, where the cat was if the camera still
    /// sees that place, else a step in front of the camera. Returns when
    /// it is over.
    func caught(_ face: CardFace, photos: Photos) async {
        guard running, !failed, let frame = rig.session.currentFrame else { return }
        let camera = frame.camera
        let eye = camera.transform
        let from = SpaceRig.place(eye)
        let ahead = -SIMD3<Float>(eye.columns.2.x, eye.columns.2.y, eye.columns.2.z)
        var there = false
        let size = camera.imageResolution
        if let held = card.last, simd_dot(held - from, ahead) > 0.3, size.width > 0, size.height > 0 {
            // In the middle part of the picture: the card over it shows.
            let pixel = camera.projectPoint(held, orientation: .landscapeRight, viewportSize: size)
            let middle = CGRect(x: 0.2, y: 0.15, width: 0.6, height: 0.7)
            there = middle.contains(CGPoint(x: pixel.x / size.width, y: pixel.y / size.height))
        }
        if !there {
            card.stand(at: from + ahead * SpaceCard.ahead)
        }
        trail?.mark(there ? "ar: caught, where the cat was" : "ar: caught, in front of the camera")
        await card.caught(face, photos: photos)
    }

    // ------------------------------------------------------------ what the rig says

    private func saw(_ sight: Sight?) {
        // A look that comes back after the looking stopped, or from a
        // world before this one, is nobody's.
        guard watching else { return }
        if let sight, sight.world != world {
            return
        }
        box = sight?.box
        rect = sight?.rect
        if sight != nil {
            looks += 1
        }
        if let sight, let spot = sight.spot {
            placed += 1
            card.place(spot, tall: sight.tall)
            anchored = true
        } else {
            card.leave()
            anchored = false
        }
        changed?()
    }

    private func tracking(_ words: String) {
        guard running else { return }
        turns += 1
        if turns <= SpaceCamera.said {
            trail?.mark("ar: tracking \(words)")
        }
    }

    private func broke() {
        guard !failed else { return }
        failed = true
        trail?.mark("ar: failed")
        stop()
        changed?()
        gaveUp?()
    }

    /// Something else took the camera (a call, another app over this
    /// one), and gave it back: the room may not be where it was, so
    /// tracking starts again in a new world.
    private func interrupted(_ began: Bool) {
        guard running else { return }
        if began {
            trail?.mark("ar: interrupted")
            box = nil
            rect = nil
            anchored = false
            card.clear()
            changed?()
        } else {
            world = rig.run()
            starts += 1
            trail?.mark("ar: back, world \(starts)")
        }
    }

    #if !targetEnvironment(simulator)
    private func tick(_ passed: Double) {
        card.tick(passed, eye: view.cameraTransform.matrix)
    }

    /// A tap on the picture: on the card when it lands inside the card as
    /// the screen shows it, with a little room around.
    @objc private func tapped(_ sender: UITapGestureRecognizer) {
        guard watching, anchored, let corners = card.corners() else { return }
        let seen = corners.compactMap { view.project($0) }
        guard
            seen.count == corners.count,
            let left = seen.map(\.x).min(), let right = seen.map(\.x).max(),
            let top = seen.map(\.y).min(), let bottom = seen.map(\.y).max()
        else { return }
        let around = CGRect(x: left, y: top, width: right - left, height: bottom - top).insetBy(dx: -12, dy: -12)
        if around.contains(sender.location(in: view)) {
            tap?()
        }
    }
    #endif
}

/// ARKit's picture in Scan, and the cat's box in its points for whatever
/// is drawn over it, as `CameraPreview` does for AVFoundation's. The card
/// in the room is told here what to show.
struct SpacePreview: UIViewRepresentable {
    let camera: CameraModel
    @Binding var catFrame: CGRect?
    /// What the card in the room shows; nil for no card.
    var face: CardFace?
    let photos: Photos
    var tap: () -> Void = {}
    /// The picture alone, behind the answer's moment, which draws its own
    /// card.
    var still = false

    func makeUIView(context: Context) -> SpaceHost {
        SpaceHost()
    }

    func updateUIView(_ host: SpaceHost, context: Context) {
        let camera = self.camera
        host.resized = { size in
            camera.fit(size)
        }
        camera.host(host)
        camera.fit(host.bounds.size)
        guard !still else { return }
        camera.show(face, photos: photos, tap: tap)
        // Written after this update, and only when it differs, as
        // `CameraPreview` writes it.
        let result = camera.catRect
        if result != catFrame {
            let binding = $catFrame
            DispatchQueue.main.async {
                if binding.wrappedValue != result {
                    binding.wrappedValue = result
                }
            }
        }
    }
}

/// The view ARKit's picture is put in, which says when its size changes.
final class SpaceHost: UIView {
    var resized: ((CGSize) -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        resized?(bounds.size)
    }
}
