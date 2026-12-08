import Foundation
import simd

// Every photo knows its angle around the cat (the owner, 2026-12-08: "we
// can also collect a lot of information, such as the angle each photo was
// taken from"). With ARKit's camera (ARCamera.swift) the phone knows where
// it is in the room and where the cat is, so a photo can say from which
// side of the cat it was taken, from how high and from how far. What
// decides how well a cat is recognised later is how different its photos
// are (research/FINDINGS.md, round 2): these three numbers are that
// difference, measured, where Core Motion only knew how far the phone had
// turned in the hand.
//
// They are the camera's place, never the cat's pose: a cat that turns
// round shows another side to a camera that has not moved, and nothing
// here knows it. They are not a place on Earth either: metres and degrees
// around one cat, in a frame that starts again each time tracking does.
//
// Nothing here is sent yet. A photo carries its angle in memory
// (`Chosen.angle`) and in the scan's draft (`Outbox.DraftShot.angle`);
// the server change that adds it to the photo record is separate.

/// Where the camera stood around the cat for one frame, in the tracking
/// world's own terms. Made off the main thread, with the frame.
struct Stance: Equatable, Sendable {
    /// The camera's bearing around the cat, in degrees, from the tracking
    /// world's own zero, which means nothing by itself: two bearings of
    /// one world are compared, never one read alone.
    let bearing: Double
    /// How high the camera is over the cat, in degrees: 0 level with it,
    /// 90 straight above.
    let elevation: Double
    /// From the camera to the cat, in metres.
    let distance: Double
    /// Which tracking world this is: an id made at each start of
    /// tracking, never made twice, on this launch or another. Each start
    /// has its own zero, so bearings of two worlds are never compared.
    let world: String

    /// Nearer or farther than this, in metres, the cat's place is not
    /// believed.
    static let nearest: Double = 0.2
    static let farthest: Double = 8

    /// From where the camera is and where the cat is, both in the world's
    /// metres, with y up (ARKit's gravity alignment).
    static func of(eye: SIMD3<Float>, cat: SIMD3<Float>, world: String) -> Stance? {
        let away = eye - cat
        let far = Double(simd_length(away))
        guard far.isFinite, far >= nearest, far <= farthest else { return nil }
        // Around the vertical: from +z towards +x, which is anticlockwise
        // seen from above.
        let bearing = atan2(Double(away.x), Double(away.z)) * 180 / Double.pi
        let elevation = asin(max(-1, min(1, Double(away.y) / far))) * 180 / Double.pi
        return Stance(bearing: bearing, elevation: elevation, distance: far, world: world)
    }

    /// How far around the cat two stances are from each other, in degrees;
    /// nil when they are of two worlds.
    func around(_ other: Stance) -> Double? {
        guard world == other.world else { return nil }
        return abs((bearing - other.bearing).remainder(dividingBy: 360))
    }
}

/// A photo's angle around the cat, as the photo keeps it: what the server
/// change will send with the photo, under these names.
struct ShotAngle: Codable, Equatable, Sendable {
    /// Around the cat, in whole degrees from the encounter's first photo:
    /// -180 to 180, positive when the member has stepped to their right
    /// (anticlockwise seen from above). 0 for the first photo.
    let azimuth: Double
    /// The camera's height over the cat, in whole degrees.
    let elevation: Double
    /// To the cat, in metres, to a tenth.
    let distance: Double
    /// Which tracking world the azimuth is of: an id made when tracking
    /// started, unlike any other's, so a photo back from a draft of
    /// another launch is never taken for one of this launch's world.
    /// Tracking that starts again (the app left the screen, the other
    /// camera and back) has a new zero: the first photo after it is 0
    /// again, and azimuths compare only within one world.
    let world: String

    enum CodingKeys: String, CodingKey {
        case azimuth, elevation, distance, world
    }

    /// For the trail: ", azimuth 52°, 0.9 m", or nothing.
    static func words(_ angle: ShotAngle?) -> String {
        guard let angle else { return "" }
        return ", azimuth \(Int(angle.azimuth))°, \(String(format: "%.1f", angle.distance)) m"
    }
}

extension ShotAngle {
    /// A draft kept by the first build with angles counted its worlds
    /// from 1 at each launch. Such a number is read as a world of its
    /// own, which no world made since can be.
    init(from decoder: Decoder) throws {
        let kept = try decoder.container(keyedBy: CodingKeys.self)
        azimuth = try kept.decode(Double.self, forKey: .azimuth)
        elevation = try kept.decode(Double.self, forKey: .elevation)
        distance = try kept.decode(Double.self, forKey: .distance)
        if let id = try? kept.decode(String.self, forKey: .world) {
            world = id
        } else {
            let counted = try kept.decode(Int.self, forKey: .world)
            world = "before-\(counted)"
        }
    }
}

/// One encounter's angles: remembers where its first photo of each
/// tracking world was taken from, and says every photo's angle from
/// there.
struct Angles {
    private var first: [String: Double] = [:]

    /// The angle of a photo taken from this stance; nil with no stance
    /// (no anchor, the other camera, a phone with no ARKit). The first
    /// photo of a world is its zero.
    mutating func of(_ stance: Stance?) -> ShotAngle? {
        guard let stance else { return nil }
        let zero = first[stance.world] ?? stance.bearing
        first[stance.world] = zero
        let azimuth = (stance.bearing - zero).remainder(dividingBy: 360)
        // "+ 0": a rounded -0.4 is a zero with a minus sign.
        return ShotAngle(
            azimuth: azimuth.rounded() + 0,
            elevation: stance.elevation.rounded() + 0,
            distance: (stance.distance * 10).rounded() / 10,
            world: stance.world
        )
    }
}
