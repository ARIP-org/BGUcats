import CoreGraphics
import CoreMotion
import Foundation
import UIKit
import Vision

// Automatic photos (the owner, 2026-12-03: "make it choose when to take a
// photo and take it automatically, but leave the option to take a photo by
// hand"). While the camera is on a cat, the frames live recognition looks
// at (Camera.swift's `LiveFrame`: the whole video frame, upright, at most
// twice a second) are also weighed here, and now and then one is kept as a
// photo: a cat large enough and whole in the frame, sharp for this cat in
// this light, and a new view of it. It is the enrolment of CLAUDE.md, "pan
// the camera around the cat", without asking anyone to hold a button:
// what decides how well a cat is recognised later is how different its
// photos are (research/FINDINGS.md, round 2), so a new angle is what a
// photo is taken for.
//
// With what the phone has: Vision's box for the cat and its aesthetics
// request, the model's vector of the frame when there is a model, and a
// count of the frame's own edges for sharpness. For "a new angle" there
// are two measures. With ARKit's camera on a cat that has a place in the
// room (ARCamera.swift, since 2026-12-08), it is where the camera stands
// around the cat (`Stance`, Angle.swift): a walk around the cat counts and
// a turn of the wrist does not. Without that (the other camera, tracking
// limited, a phone with no ARKit) it is Core Motion's device motion, which
// asks nobody's permission: how far the phone has turned.
//
// A photo taken here is a photo like any other: it joins the scan's
// photos, on the phone, and nothing is sent until the member says which
// cat it is. Nothing here writes or sends anything. A video frame makes
// no shutter sound. The shutter works as ever beside it.

/// The rules for an automatic photo. Sizes, seconds, degrees and counts:
/// none of them is about which cat it is, and none weighs the model's
/// guess.
enum AutoRules {
    /// The cat's box is at least this share of the frame.
    static let least: CGFloat = 0.08
    /// A box this near a frame's side touches it. One touching two sides
    /// or more is a cat mostly out of the picture.
    static let edge: CGFloat = 0.01
    /// The best frame of about this long is the one kept, in seconds,
    /// rather than the first that passes.
    static let window: Double = 1
    /// Photos are at least this far apart, in seconds.
    static let apart: Double = 2
    /// A new angle: the camera is this far around the cat, in degrees,
    /// from every photo kept; where the cat has no place in the room,
    /// the phone has turned this far.
    static let angle: Double = 25
    /// Two vectors of one model closer than this are the same view of the
    /// cat: a near-duplicate. It compares two frames of one encounter,
    /// never a frame with a known cat.
    static let alike: Float = 0.9
    /// With no model to tell two views apart and no turn of the phone, a
    /// cat still in view this long, in seconds, has moved by itself.
    static let still: Double = 6
    /// The most automatic photos of one encounter.
    static let most = 6
    /// A frame is sharp when it is no softer than the middle one of this
    /// many frames before it.
    static let recent = 8
    /// The side of the patch its sharpness is read from, in pixels.
    static let patch = 192
}

/// Whether this phone takes photos by itself: on unless the member turned
/// it off, and remembered (UserDefaults, which the privacy manifest
/// declares). The stand-in world keeps nothing on the phone and has it off
/// unless a UI test asks ("-autoPhotos"), so a test's photos are the ones
/// it took.
enum AutoSwitch {
    static let key = "bgucats.scan.auto"

    static func on(drawn: Bool, arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        if drawn {
            return arguments.contains("-autoPhotos")
        }
        return UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    static func keep(_ on: Bool, drawn: Bool) {
        guard !drawn else { return }
        UserDefaults.standard.set(on, forKey: key)
    }
}

/// How sharp a picture is: the variance of its edges (a Laplacian) over a
/// patch from its middle, at the picture's own pixels, in grey. A blurred
/// frame has soft edges and a small number. The number depends on the cat
/// (a black coat has few edges) and on the light, so it is only ever
/// compared with the frames just before it. A few thousand sums: it is
/// made where the frame is made, on the camera's queue.
enum Sharpness {
    static func of(_ image: CGImage) -> Double {
        let side = min(AutoRules.patch, image.width, image.height)
        guard side >= 8 else { return 0 }
        let middle = CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side)
        guard let cut = image.cropping(to: middle) else { return 0 }
        var grey = [UInt8](repeating: 0, count: side * side)
        let drawn: Bool = grey.withUnsafeMutableBytes { bytes in
            guard
                let context = CGContext(
                    data: bytes.baseAddress,
                    width: side,
                    height: side,
                    bitsPerComponent: 8,
                    bytesPerRow: side,
                    space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue
                )
            else { return false }
            context.interpolationQuality = .none
            context.draw(cut, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return 0 }
        var sum = 0.0
        var squares = 0.0
        for y in 1..<(side - 1) {
            let row = y * side
            for x in 1..<(side - 1) {
                let at = row + x
                let here = 4 * Int(grey[at])
                let across = Int(grey[at - 1]) + Int(grey[at + 1])
                let along = Int(grey[at - side]) + Int(grey[at + side])
                let edge = Double(here - across - along)
                sum += edge
                squares += edge * edge
            }
        }
        let count = Double((side - 2) * (side - 2))
        let mean = sum / count
        return squares / count - mean * mean
    }
}

/// What Vision makes of a picture as a picture
/// (`VNCalculateImageAestheticsScoresRequest`): how good it looks overall,
/// from -1 to 1, and whether it is a "utility" picture, one of no
/// memorable content. The costly look: made of one frame a window, off the
/// main thread, one at a time.
struct Looks: Sendable {
    let overall: Float
    let utility: Bool

    static func of(_ image: CGImage) -> Looks? {
        let request = VNCalculateImageAestheticsScoresRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let found = request.results?.first else { return nil }
        return Looks(overall: found.overallScore, utility: found.isUtility)
    }
}

/// How far the phone has turned about the vertical, in degrees, since it
/// began: walking around a cat with the camera on it turns the phone as
/// far as the walk goes around. Core Motion's device motion, which needs
/// no permission. The attitude's own yaw is not used: a phone held
/// upright is where its angles lose each other. The turn is the rotation
/// rate measured along gravity, added up, which holds however the phone
/// is held.
final class Turning: @unchecked Sendable {
    private let motion = CMMotionManager()
    private let queue = OperationQueue()
    private let lock = NSLock()
    private var total = 0.0
    private var last: TimeInterval?
    private var known = false

    func start() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        queue.maxConcurrentOperationCount = 1
        motion.deviceMotionUpdateInterval = 1.0 / 30.0
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: queue) { [weak self] sample, _ in
            guard let self, let sample else { return }
            self.add(sample)
        }
    }

    func stop() {
        if motion.isDeviceMotionActive {
            motion.stopDeviceMotionUpdates()
        }
        lock.lock()
        last = nil
        lock.unlock()
    }

    /// Nil on a phone with no motion to read (the simulator), and before
    /// the first reading.
    var degrees: Double? {
        lock.lock()
        defer { lock.unlock() }
        return known ? total : nil
    }

    private func add(_ sample: CMDeviceMotion) {
        let down = sample.gravity
        let rate = sample.rotationRate
        let length = (down.x * down.x + down.y * down.y + down.z * down.z).squareRoot()
        guard length > 0 else { return }
        // Radians a second about the vertical.
        let about = (rate.x * down.x + rate.y * down.y + rate.z * down.z) / length
        lock.lock()
        defer { lock.unlock() }
        if let last, sample.timestamp > last, sample.timestamp - last < 1 {
            total += about * (sample.timestamp - last) * 180 / Double.pi
        }
        last = sample.timestamp
        known = true
    }

    /// The smaller angle between two headings, in degrees.
    static func between(_ a: Double, _ b: Double) -> Double {
        abs((a - b).remainder(dividingBy: 360))
    }
}

/// Automatic photos for the Scan camera: weighs each live frame and now
/// and then answers with one to keep.
@MainActor
final class AutoShots: ObservableObject {
    /// Why a frame was kept, for the trail.
    enum Why: Equatable {
        /// Nothing kept of this cat yet.
        case first
        /// The camera is so many degrees around the cat from every photo
        /// kept (or, with no place for the cat, the phone has turned so
        /// many).
        case angle(Int)
        /// The model's vector is unlike every kept photo's.
        case view
        /// No model, no turn: the cat has been in view a while.
        case time

        var words: String {
            switch self {
            case .first: return "first"
            case .angle(let degrees): return "new angle, \(degrees)°"
            case .view: return "new view"
            case .time: return "a while on"
            }
        }
    }

    /// A frame to keep as a photo, and what was measured of it.
    struct Shot {
        let image: UIImage
        let why: Why
        /// The cat's box as a share of the frame, in hundredths.
        let share: Int
        let sharp: Int
        /// Vision's overall score in hundredths; nil when it gave none.
        let looks: Int?
        /// Where the camera stood around the cat (Angle.swift); nil with
        /// no place for the cat.
        let stance: Stance?
    }

    /// What is remembered of a photo kept, by the camera or by hand.
    private struct Kept {
        let at: Double
        let heading: Double?
        let vector: [Float]?
        let stance: Stance?
    }

    private struct Candidate: @unchecked Sendable {
        let whole: CGImage
        let sharp: Double
        let at: Double
        let heading: Double?
        let vector: [Float]?
        let stance: Stance?
        let why: Why
        let share: Int
    }

    /// Goes up with each automatic photo: the brackets pulse.
    @Published private(set) var pulse = 0
    /// "Walk around the cat", for a few seconds, once an encounter.
    @Published private(set) var hint = false
    /// The automatic photos' ids, so the screen can tell them from the
    /// member's own.
    @Published private(set) var ids: Set<String> = []
    /// How many were taken of this encounter.
    private(set) var taken = 0

    private let turning = Turning()
    private var running = false
    private var kept: [Kept] = []
    private var pending: Candidate?
    private var opened: Double?
    private var recent: [Double] = []
    private var judging = false
    private var hinted = false
    private var hiding: Task<Void, Never>?
    private var run = 0
    private var lastAt: Double = 0
    private var lastVector: [Float]?
    // For the trail: frames weighed since the start, and why not kept.
    private var frames = 0
    private var small = 0
    private var cut = 0
    private var soft = 0
    private var same = 0
    private var plain = 0
    private var since = 0

    /// Still waiting for its first photo: the stand-in camera goes on
    /// drawing frames for it.
    var waiting: Bool {
        running && taken == 0
    }

    func start() {
        guard !running else { return }
        running = true
        frames = 0
        small = 0
        cut = 0
        soft = 0
        same = 0
        plain = 0
        since = taken
        turning.start()
    }

    func stop(trail: Trail) {
        guard running else { return }
        running = false
        turning.stop()
        lost()
        if frames > 0 {
            trail.mark("auto: stopped, \(taken - since) photos of \(frames) frames; passed over \(small) small, \(cut) cut off, \(soft) soft, \(same) nothing new, \(plain) plain")
        }
    }

    /// The cat left the view: the frame being waited on is dropped. The
    /// photos kept, and where the phone was for each, stay.
    func lost() {
        run += 1
        pending = nil
        opened = nil
        recent = []
    }

    /// Another encounter: nothing is remembered of the last one.
    func fresh() {
        lost()
        kept = []
        ids = []
        taken = 0
        since = 0
        hinted = false
        hiding?.cancel()
        hiding = nil
        if hint {
            hint = false
        }
    }

    /// The member took a photo by hand, from `stance` when the cat has a
    /// place in the room: its view counts as kept, so the camera does not
    /// take the same one a moment later.
    func noted(_ stance: Stance? = nil) {
        guard running else { return }
        kept.append(Kept(at: lastAt, heading: turning.degrees, vector: lastVector, stance: stance))
    }

    /// An automatic photo joined the scan's photos.
    func joined(_ id: String) {
        ids.insert(id)
        pulse += 1
    }

    /// One live frame, with the model's vector of it when there is one.
    /// Answers with a frame to keep, rarely: the best of about a second of
    /// frames that each passed every rule. `holding`: the member's finger
    /// is on the shutter. `room`: the scan can take another photo. `vet`:
    /// Vision looks at the chosen frame first (not the drawn camera's).
    func saw(_ frame: LiveFrame, vector: [Float]?, holding: Bool, room: Bool, vet: Bool) async -> Shot? {
        guard running, !judging else { return nil }
        if frame.at < lastAt {
            // Another camera: its frames are no neighbours of the last.
            lost()
        }
        lastAt = frame.at
        lastVector = vector
        guard !holding, room, taken < AutoRules.most else {
            pending = nil
            opened = nil
            return nil
        }
        frames += 1
        if let passed = candidate(frame, vector: vector) {
            if let best = pending {
                if passed.sharp > best.sharp {
                    pending = passed
                }
            } else {
                pending = passed
                opened = frame.at
            }
        }
        // The window is over: its best frame is the one.
        guard let best = pending, let opened, frame.at - opened >= AutoRules.window else { return nil }
        pending = nil
        self.opened = nil
        var looks: Looks?
        if vet {
            judging = true
            let run = self.run
            looks = await Task.detached(priority: .utility) { Looks.of(best.whole) }.value
            judging = false
            // Stopped, or the cat left, while Vision looked.
            guard running, run == self.run else { return nil }
            if looks?.utility == true {
                plain += 1
                return nil
            }
        }
        if kept.count == 1 || kept.count == 2 {
            suggest(best)
        }
        kept.append(Kept(at: best.at, heading: best.heading, vector: best.vector, stance: best.stance))
        taken += 1
        return Shot(
            image: UIImage(cgImage: best.whole),
            why: best.why,
            share: best.share,
            sharp: Int(best.sharp.rounded()),
            looks: looks.map { Int(($0.overall * 100).rounded()) },
            stance: best.stance
        )
    }

    /// A frame that passes every rule, or nil, counted by the rule it
    /// failed.
    private func candidate(_ frame: LiveFrame, vector: [Float]?) -> Candidate? {
        // Large enough, and not mostly out of the frame.
        let box = frame.box
        let area = box.width * box.height
        guard area >= AutoRules.least else {
            small += 1
            return nil
        }
        var touching = 0
        for near in [box.minX, box.minY, 1 - box.maxX, 1 - box.maxY] where near <= AutoRules.edge {
            touching += 1
        }
        guard touching < 2 else {
            cut += 1
            return nil
        }
        // Sharp: no softer than the middle one of the frames before it.
        let before = recent.sorted()
        recent.append(frame.sharp)
        if recent.count > AutoRules.recent {
            recent.removeFirst(recent.count - AutoRules.recent)
        }
        if before.count >= 3, frame.sharp < before[before.count / 2] {
            soft += 1
            return nil
        }
        // New: an angle the camera has not been at, or a view the model
        // has not seen of this cat.
        let heading = turning.degrees
        guard let why = news(at: frame.at, heading: heading, vector: vector, stance: frame.stance) else {
            same += 1
            return nil
        }
        return Candidate(
            whole: frame.whole,
            sharp: frame.sharp,
            at: frame.at,
            heading: heading,
            vector: vector,
            stance: frame.stance,
            why: why,
            share: Int((area * 100).rounded())
        )
    }

    /// What is new about a frame beside the photos kept, or nil. Either
    /// measure is enough: a new angle, or the model sees another view.
    /// The angle is the camera's place around the cat where that is
    /// known (ARKit's camera, the cat placed): 25° from every photo kept
    /// whose own place is known. Only without it is the angle the turn
    /// of the phone, which a twist of the wrist also makes. With no
    /// model, the angle and the time decide alone.
    private func news(at: Double, heading: Double?, vector: [Float]?, stance: Stance?) -> Why? {
        guard let last = kept.last else { return .first }
        let gap = at >= last.at ? at - last.at : Double.infinity
        guard gap >= AutoRules.apart else { return nil }
        if let around = around(from: stance) {
            if around >= AutoRules.angle {
                return .angle(Int(around.rounded()))
            }
        } else if let turned = turned(from: heading), turned >= AutoRules.angle {
            return .angle(Int(turned.rounded()))
        }
        let known = kept.compactMap(\.vector)
        if let vector, !known.isEmpty {
            let closest = known.map { Ranking.dot(vector, $0) }.max() ?? 1
            return closest < AutoRules.alike ? .view : nil
        }
        return gap >= AutoRules.still ? .time : nil
    }

    /// How far the phone is, in degrees, from the nearest photo kept
    /// whose own heading is known; nil when none is, or this one is not.
    private func turned(from heading: Double?) -> Double? {
        guard let heading else { return nil }
        let marks = kept.compactMap(\.heading)
        guard !marks.isEmpty else { return nil }
        return marks.map { Turning.between(heading, $0) }.min()
    }

    /// How far around the cat the camera is, in degrees, from the nearest
    /// photo kept whose own place around the cat is known in the same
    /// tracking world; nil when none is, or this one is not.
    private func around(from stance: Stance?) -> Double? {
        guard let stance else { return nil }
        return kept.compactMap { $0.stance?.around(stance) }.min()
    }

    /// A second or third photo from nearly where another was taken: say,
    /// once an encounter and for a few seconds, that a walk around the
    /// cat is what helps.
    private func suggest(_ best: Candidate) {
        let moved = around(from: best.stance) ?? turned(from: best.heading)
        guard !hinted, let moved, moved < AutoRules.angle else { return }
        hinted = true
        hint = true
        hiding = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.hint = false
        }
    }
}
