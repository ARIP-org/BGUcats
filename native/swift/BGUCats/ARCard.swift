import Foundation
import RealityKit
import UIKit
import simd

// The guess card in the room (the owner, 2026-12-08: "real 3D"). With
// ARKit's camera on a cat that has a place in the room (ARCamera.swift),
// the card of Live.swift is a thing floating over the cat: the guessed
// cat's cover photo on a rounded plane, its name under it, a soft shadow
// on the ground below. It turns to face the camera wherever the member
// walks, floats a little, and grows in when it appears.
//
// It keeps every rule of the 2D card, because it is the same card:
//
// - The name always ends in its question mark (`LiveCard.words`): the
//   model ranks, the member decides.
// - No number is on it for anyone, and none is handed to it.
// - While unsure it is the same card with a cat's outline and "?".
// - A tap on it does what a tap on the 2D card does (ScanView's
//   `openLive`), and VoiceOver reads the same words from a stand-in over
//   it.
//
// With no place for the cat (tracking limited, no surface found, the
// first second) there is no card here and the 2D one stays over the box.
//
// The one time a name is on it with no question mark is the moment after
// the member has said which cat it is (`caught`): that name is their
// answer, not the model's guess.
//
// Its pictures are drawn by UIKit into textures, so a name in any script
// reads as it does everywhere else in the app, and the materials are
// unlit, so the card reads the same at noon and at dusk.

/// What the card shows: a guess, "unsure", or the member's own answer.
struct CardFace: Equatable {
    /// The cat guessed; nil while unsure.
    let catId: String?
    let name: String?
    /// How many separate encounters the model has of it ("met N×").
    let met: Int
    let cover: URL?
    /// The member said so: the answer's moment. Only then is the name
    /// written with no question mark.
    var said = false

    /// Under the photo: a guess is always a question.
    @MainActor var words: String {
        said ? (name ?? "") : LiveCard.words(name)
    }

    /// Under the name, smaller: how often the cat was met.
    @MainActor var times: String? {
        !said && catId != nil && met > 0 ? LiveCard.times(met) : nil
    }
}

/// The card's pictures, drawn as the 2D card is laid out: the photo's
/// square of `LiveCard.side` in a card of `LiveCard.about`.
@MainActor
enum CardArt {
    /// Pixels to a point: the card is read from a metre or two.
    static let scale: CGFloat = 4
    /// The cover is asked for at this size, in pixels.
    static let pixels = CGSize(width: LiveCard.side * scale, height: LiveCard.side * scale)

    /// The card's own face: light, with the words dark on it, and where
    /// the photo goes a soft square with a cat's outline, which shows
    /// while unsure and until the photo is there.
    static func back(_ face: CardFace?) -> CGImage? {
        let size = LiveCard.about
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let drawn = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(white: 0.97, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let window = CGRect(x: LiveCard.pad, y: LiveCard.pad, width: LiveCard.side, height: LiveCard.side)
            UIColor(white: 0.86, alpha: 1).setFill()
            UIBezierPath(roundedRect: window, cornerRadius: 20).fill()
            let outline = UIImage(systemName: "cat.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 40))?
                .withTintColor(UIColor(white: 0.55, alpha: 1), renderingMode: .alwaysOriginal)
            if let outline {
                outline.draw(at: CGPoint(x: window.midX - outline.size.width / 2, y: window.midY - outline.size.height / 2))
            }
            let middle = NSMutableParagraphStyle()
            middle.alignment = .center
            middle.lineBreakMode = .byTruncatingTail
            let under = window.maxY + 6
            let words = face?.words ?? LiveCard.words(nil)
            (words as NSString).draw(
                in: CGRect(x: 6, y: under, width: size.width - 12, height: 20),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 15, weight: .semibold),
                    .foregroundColor: UIColor(white: 0.08, alpha: 1),
                    .paragraphStyle: middle,
                ]
            )
            if let times = face?.times {
                (times as NSString).draw(
                    in: CGRect(x: 6, y: under + 20, width: size.width - 12, height: 14),
                    withAttributes: [
                        .font: UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                        .foregroundColor: UIColor(white: 0.3, alpha: 1),
                        .paragraphStyle: middle,
                    ]
                )
            }
        }
        return drawn.cgImage
    }

    /// The cover, cut to the square it fills.
    static func square(_ image: UIImage) -> CGImage? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let side = pixels.width
        let fill = max(side / image.size.width, side / image.size.height)
        let size = CGSize(width: image.size.width * fill, height: image.size.height * fill)
        let drawn = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
        return drawn.cgImage
    }
}

/// Turning a flat thing to face the camera.
enum Billboard {
    /// The turn that points a plane's front (its +z) from where it is to
    /// the eye, keeping its top up. Straight above or below, where "up"
    /// says nothing, it keeps its sides level instead.
    static func facing(from at: SIMD3<Float>, to eye: SIMD3<Float>) -> simd_quatf {
        let toward = eye - at
        let length = simd_length(toward)
        guard length > 0.0001 else {
            return simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        }
        let front = toward / length
        var side = simd_cross(SIMD3<Float>(0, 1, 0), front)
        let wide = simd_length(side)
        if wide < 0.0001 {
            side = SIMD3<Float>(1, 0, 0)
        } else {
            side /= wide
        }
        let top = simd_cross(front, side)
        return simd_quatf(simd_float3x3(columns: (side, top, front)))
    }
}

/// The card in the room: its entities, where it is, and how it moves.
/// Everything is moved here, a frame at a time (`tick`), from the camera's
/// own place: the card is the same size on the screen from one metre or
/// four, as a label is, while standing at a real place in the room.
@MainActor
final class SpaceCard {
    /// The card's width a metre from the camera, in metres; its height
    /// and the photo's side follow the 2D card's proportions.
    static let wide: Float = 0.2
    static let high: Float = wide * Float(LiveCard.about.height / LiveCard.about.width)
    static let picture: Float = wide * Float(LiveCard.side / LiveCard.about.width)
    /// A point of the 2D card, in the card's metres.
    static let point: Float = wide / Float(LiveCard.about.width)
    /// Nearer or farther than this, in metres, the card stops growing
    /// or shrinking with the distance.
    static let nearest: Float = 0.4
    static let farthest: Float = 6
    /// The air between the cat's top and the card, a metre away.
    static let gap: Float = 0.05
    /// It grows in over this long, in seconds.
    static let grow: Double = 0.3
    /// It floats this far up and down, a metre away, once in so many
    /// seconds.
    static let bob: Float = 0.012
    static let bobEvery: Double = 2.6
    /// How fast it follows the cat: the share of the way it goes in a
    /// second, capped at all of it.
    static let ease: Float = 10
    /// A move farther than this, in metres, is another cat: no easing.
    static let jump: Float = 1
    /// The answer's moment, in seconds, and its turns.
    static let moment: Double = 1.1
    static let turns: Float = 2
    /// With no place for the cat in view, the moment is this far in
    /// front of the camera, in metres.
    static let ahead: Float = 0.9

    /// What ARKit's view draws.
    let root = AnchorEntity(world: SIMD3<Float>(0, 0, 0))
    /// At the cat.
    private let holder = Entity()
    /// Over the cat: faces the camera, floats, grows.
    private let lift = Entity()
    /// The answer's turn, about the card's own upright.
    private let turner = Entity()
    private let sparks = Entity()
    /// A soft shadow on the ground under the cat.
    private let shade: ModelEntity
    /// The card's face and the photo's square, front and back: a plane
    /// has one side, and the card turns.
    private var backs: [ModelEntity] = []
    private var pictures: [ModelEntity] = []

    private var face: CardFace?
    private var placed = false
    /// Not over a cat: in front of the camera, with no shadow.
    private var loose = false
    private var target: SIMD3<Float>?
    private var at = SIMD3<Float>(0, 0, 0)
    /// Where the cat was last placed, kept for the answer's moment.
    private(set) var last: SIMD3<Float>?
    private var tall: Float = 0.3
    private var reach: Float = 1
    private var grown: Double = 0
    private var clock: Double = 0
    private var caughtAt: Double?
    private var hushed = false
    private var loading: Task<Void, Never>?

    init() {
        var shadow = UnlitMaterial(color: .black)
        shadow.blending = .transparent(opacity: .init(floatLiteral: 0.22))
        shade = ModelEntity(mesh: .generatePlane(width: 1, depth: 1, cornerRadius: 0.5), materials: [shadow])
        let plate = MeshResource.generatePlane(width: SpaceCard.wide, height: SpaceCard.high, cornerRadius: SpaceCard.point * 26)
        let window = MeshResource.generatePlane(width: SpaceCard.picture, height: SpaceCard.picture, cornerRadius: SpaceCard.point * 20)
        for side in 0..<2 {
            let facing = Entity()
            facing.orientation = simd_quatf(angle: side == 0 ? 0 : Float.pi, axis: SIMD3<Float>(0, 1, 0))
            let back = ModelEntity(mesh: plate, materials: [SpaceCard.paper(nil)])
            let picture = ModelEntity(mesh: window, materials: [UnlitMaterial(color: .white)])
            // Where the 2D card has it: under the top edge by the card's
            // padding, and a hair in front of the face.
            let down = SpaceCard.point * Float(LiveCard.pad + LiveCard.side / 2)
            picture.position = SIMD3<Float>(0, SpaceCard.high / 2 - down, 0.002)
            picture.isEnabled = false
            facing.addChild(back)
            facing.addChild(picture)
            turner.addChild(facing)
            backs.append(back)
            pictures.append(picture)
        }
        lift.addChild(turner)
        holder.addChild(shade)
        holder.addChild(lift)
        holder.addChild(sparks)
        holder.isEnabled = false
        root.addChild(holder)
        redraw()
    }

    // ------------------------------------------------------------ what it shows

    /// The guess, "unsure", or nil for no card. Called as often as the
    /// screen is drawn: it does nothing unless the face changed.
    func show(_ face: CardFace?, photos: Photos) {
        // The answer's card is not written over by a guess.
        guard caughtAt == nil, face != self.face else { return }
        self.face = face
        if let face {
            redraw()
            hang(face, photos: photos)
        }
        see()
    }

    private func redraw() {
        let paper = SpaceCard.paper(CardArt.back(face))
        for back in backs {
            back.model?.materials = [paper]
        }
    }

    /// The card's face as a material: light and a little see-through, and
    /// unlit, so the sun and the dusk leave it as it is.
    private static func paper(_ image: CGImage?) -> UnlitMaterial {
        var made = UnlitMaterial(color: UIColor(white: 0.97, alpha: 1))
        if let image, let texture = try? TextureResource(image: image, options: .init(semantic: .color)) {
            made = UnlitMaterial(texture: texture)
        }
        made.blending = .transparent(opacity: .init(floatLiteral: 0.94))
        return made
    }

    /// The cover photo onto its square: at once when the app has it in
    /// memory, else when it has come.
    private func hang(_ face: CardFace, photos: Photos) {
        loading?.cancel()
        loading = nil
        for picture in pictures {
            picture.isEnabled = false
        }
        guard let url = face.cover else { return }
        if let kept = photos.kept(url, filling: CardArt.pixels) {
            hang(kept)
            return
        }
        loading = Task { [weak self] in
            let image = await photos.image(url, filling: CardArt.pixels)
            guard !Task.isCancelled, let self, let image, self.face == face else { return }
            self.hang(image)
        }
    }

    private func hang(_ image: UIImage) {
        guard
            let square = CardArt.square(image),
            let texture = try? TextureResource(image: square, options: .init(semantic: .color))
        else { return }
        let made = UnlitMaterial(texture: texture)
        for picture in pictures {
            picture.model?.materials = [made]
            picture.isEnabled = true
        }
    }

    // ------------------------------------------------------------ where it is

    /// The cat is here, about this tall. The card eases to it.
    func place(_ spot: SIMD3<Float>, tall: Float) {
        guard caughtAt == nil else { return }
        target = spot
        last = spot
        self.tall = min(max(tall, 0.1), 0.6)
        loose = false
        placed = true
        see()
    }

    /// The cat has no place just now: no card here. Where it was is kept.
    func leave() {
        guard caughtAt == nil else { return }
        placed = false
        see()
    }

    /// Another world, or the session paused: nothing is where it was.
    func clear() {
        leave()
        target = nil
        last = nil
    }

    /// The answer's moment with no cat in view: in front of the camera.
    func stand(at spot: SIMD3<Float>) {
        target = spot
        at = spot
        loose = true
    }

    /// There with a face and a place, or for the answer's moment. It
    /// starts at the cat, small, each time it appears.
    private func see() {
        let on = caughtAt != nil || (face != nil && placed && target != nil)
        if on, !holder.isEnabled {
            grown = 0
            if let target {
                at = target
            }
        }
        if holder.isEnabled != on {
            holder.isEnabled = on
        }
    }

    /// The card's four corners in the room, for a tap; nil when it is
    /// not there.
    func corners() -> [SIMD3<Float>]? {
        guard holder.isEnabled else { return nil }
        let frame = turner.transformMatrix(relativeTo: nil)
        let middle = SIMD3<Float>(frame.columns.3.x, frame.columns.3.y, frame.columns.3.z)
        let right = SIMD3<Float>(frame.columns.0.x, frame.columns.0.y, frame.columns.0.z) * (SpaceCard.wide / 2)
        let up = SIMD3<Float>(frame.columns.1.x, frame.columns.1.y, frame.columns.1.z) * (SpaceCard.high / 2)
        return [middle - right - up, middle + right - up, middle - right + up, middle + right + up]
    }

    // ------------------------------------------------------------ how it moves

    static func eased(_ part: Double) -> Double {
        1 - pow(1 - min(max(part, 0), 1), 3)
    }

    /// One drawn frame, `passed` seconds after the last, with the camera
    /// at `eye`. With Reduce Motion it neither floats nor turns.
    func tick(_ passed: Double, eye: simd_float4x4) {
        guard holder.isEnabled else { return }
        let step = min(max(passed, 0), 0.1)
        clock += step
        if let target {
            let off = simd_distance(at, target)
            if off > SpaceCard.jump {
                at = target
            } else {
                at += (target - at) * min(1, Float(step) * SpaceCard.ease)
            }
        }
        holder.position = at
        let from = SIMD3<Float>(eye.columns.3.x, eye.columns.3.y, eye.columns.3.z)
        let far = min(max(simd_distance(from, at), SpaceCard.nearest), SpaceCard.farthest)
        reach = far
        let still = UIAccessibility.isReduceMotionEnabled
        grown = min(1, grown + step / SpaceCard.grow)
        var size = far * Float(SpaceCard.eased(grown))
        var spin: Float = 0
        if let caughtAt {
            let part = min(1, (clock - caughtAt) / SpaceCard.moment)
            if !still {
                spin = SpaceCard.turns * 2 * Float.pi * Float(SpaceCard.eased(part))
            }
            let swell = Float(sin(part * Double.pi))
            size *= 1 + 0.25 * swell
            if part > 0.25 {
                hush()
            }
        }
        var drift: Float = 0
        if !still {
            drift = SpaceCard.bob * far * Float(sin(clock * 2 * Double.pi / SpaceCard.bobEvery))
        }
        var rise: Float = 0
        if !loose {
            rise = tall / 2 + (SpaceCard.gap + SpaceCard.high / 2) * far
        }
        let over = SIMD3<Float>(0, rise + drift, 0)
        lift.position = over
        lift.scale = SIMD3<Float>(repeating: max(size, 0.001))
        lift.orientation = Billboard.facing(from: at + over, to: from)
        turner.orientation = simd_quatf(angle: spin, axis: SIMD3<Float>(0, 1, 0))
        shade.isEnabled = !loose
        shade.position = SIMD3<Float>(0, -tall / 2, 0)
        shade.scale = SIMD3<Float>(repeating: min(max(tall * 1.2, 0.2), 0.8))
        sparks.position = over
    }

    // ------------------------------------------------------------ the answer's moment

    /// The member said which cat it is: the card shows that cat, turns
    /// twice and swells, with a burst of sparks from where it is. Over in
    /// `moment` seconds; then the card is gone, and Scan goes on to the
    /// cat met.
    func caught(_ face: CardFace, photos: Photos) async {
        self.face = face
        redraw()
        hang(face, photos: photos)
        caughtAt = clock
        hushed = false
        see()
        if !UIAccessibility.isReduceMotionEnabled {
            burst()
        }
        try? await Task.sleep(for: .seconds(SpaceCard.moment))
        hush()
        caughtAt = nil
        self.face = nil
        placed = false
        loose = false
        see()
    }

    /// Sparks, all at once and for a moment after.
    private func burst() {
        var emitter = ParticleEmitterComponent()
        emitter.emitterShape = .sphere
        emitter.emitterShapeSize = SIMD3<Float>(repeating: 0.05 * reach)
        emitter.speed = 0.5 * reach
        emitter.burstCount = 80
        emitter.mainEmitter.birthRate = 150
        emitter.mainEmitter.lifeSpan = 0.8
        emitter.mainEmitter.size = 0.02 * reach
        emitter.mainEmitter.color = .constant(.single(.systemOrange))
        emitter.burst()
        sparks.components.set(emitter)
    }

    /// No more sparks are made; those in the air live out their time.
    private func hush() {
        guard !hushed else { return }
        hushed = true
        guard var emitter = sparks.components[ParticleEmitterComponent.self] else { return }
        emitter.isEmitting = false
        sparks.components.set(emitter)
    }
}
