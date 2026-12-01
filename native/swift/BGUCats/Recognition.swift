import Accelerate
import CoreGraphics
import Foundation
import ImageIO

// The parts of recognition that need no model: the guess and how it is
// ranked, the vectors as the server keeps them, the self-test's inputs,
// the manifest's part for this app, and a photo made into the model's
// input. Each is the web app's (web/recognition.js) or the exporter's
// (research/catreid/export_coreml.py), so the two apps rank alike.

/// The model's guess for one encounter: the cats, best first, each with
/// its score, and the model that made it. Kept with the flow (`ScanFlow`),
/// so a closed app opens on the same guess, and sent with the pick, which
/// is how the answer scores the model.
struct Guess: Codable, Equatable {
    struct Entry: Codable, Equatable {
        let catId: String
        /// A cosine similarity, in [-1, 1].
        let score: Double
    }

    /// The model's version: its vectors are kept under it, never mixed.
    let version: String
    /// Best first.
    let ranked: [Entry]
    /// How many of the encounter's photos the model looked at.
    let photoCount: Int

    /// "Is it one of these?": as many as the web app shows (`SHOWN` in
    /// web/social/scan.js).
    static let shown = 3
    /// As many as the server keeps of a ranking (`MAX_PREDICTION_CATS`).
    static let keep = 200

    /// The cats shown first, in the guess's order.
    var shownIds: [String] {
        ranked.prefix(Guess.shown).map(\.catId)
    }

    /// Every part as `_record_pick` (src/admin/handler.py) takes it.
    var whole: Bool {
        Guess.isVersion(version)
            && !ranked.isEmpty && ranked.count <= Guess.keep
            && photoCount >= 1
            && Set(ranked.map(\.catId)).count == ranked.count
            && ranked.allSatisfy { !$0.catId.isEmpty && $0.score.isFinite && (-1...1).contains($0.score) }
    }

    /// `_model_version_param`: lower case, digits, dots and dashes, 40 at most.
    static func isVersion(_ text: String) -> Bool {
        text.range(of: "^[a-z0-9][a-z0-9.-]{0,39}$", options: .regularExpression) != nil
    }
}

/// A labeled photo's vector: what an encounter's photos are matched
/// against.
struct Template: Equatable {
    let photoId: String
    let catId: String
    let sessionId: String?
    let vector: [Float]
}

/// A page of `GET /api/recognition/vectors`.
struct VectorPage: Equatable {
    let templates: [Template]
    /// The photo id to read on from; nil on the last page.
    let next: String?

    static func read(_ json: [String: Any]) -> VectorPage {
        let templates = (json["templates"] as? [[String: Any]] ?? []).compactMap { entry -> Template? in
            guard
                let photoId = entry["photoId"] as? String,
                let catId = entry["catId"] as? String,
                let vector = (entry["vector"] as? String).flatMap(Vectors.decode)
            else { return nil }
            return Template(photoId: photoId, catId: catId, sessionId: entry["sessionId"] as? String, vector: vector)
        }
        return VectorPage(templates: templates, next: json["next"] as? String)
    }
}

/// A labeled photo an admin's phone may learn (`GET /api/recognition/gallery`).
struct GalleryPhoto: Equatable {
    let photoId: String
    let catId: String
    let sessionId: String?
    /// Its 1024 px derivative, signed for a while.
    let medium: URL

    static func list(_ json: [String: Any]) -> [GalleryPhoto] {
        (json["photos"] as? [[String: Any]] ?? []).compactMap { entry in
            guard
                let photoId = entry["photoId"] as? String,
                let catId = entry["catId"] as? String,
                let medium = (entry["mediumUrl"] as? String).flatMap(URL.init(string:))
            else { return nil }
            return GalleryPhoto(photoId: photoId, catId: catId, sessionId: entry["sessionId"] as? String, medium: medium)
        }
    }
}

/// A vector this phone made, for every other phone (`POST /api/recognition/vectors`).
struct SharedVector: Equatable {
    let photoId: String
    let vector: [Float]
}

enum Ranking {
    /// web/recognition.js `rank`: each cat scores the mean, over the
    /// encounter's photos, of its best template for that photo. The best
    /// template, so one good view is enough; the mean over photos, so one
    /// odd photo is not. Best first; a tie keeps the order the cats were
    /// first seen in.
    static func rank(_ query: [[Float]], templates: [Template]) -> [Guess.Entry] {
        guard !query.isEmpty else { return [] }
        var best: [String: [Float]] = [:]
        var order: [String] = []
        for template in templates {
            var row: [Float]
            if let known = best[template.catId] {
                row = known
            } else {
                order.append(template.catId)
                row = [Float](repeating: -1, count: query.count)
            }
            for (index, vector) in query.enumerated() {
                row[index] = max(row[index], dot(vector, template.vector))
            }
            best[template.catId] = row
        }
        let scored = order.enumerated().map { place, catId in
            (place, Guess.Entry(catId: catId, score: Double(best[catId, default: []].reduce(0, +)) / Double(query.count)))
        }
        return scored
            .sorted { $0.1.score != $1.1.score ? $0.1.score > $1.1.score : $0.0 < $1.0 }
            .map { $0.1 }
    }

    /// The cosine of two unit vectors. Vectors of two lengths come from two
    /// models and match nothing.
    static func dot(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return -1 }
        var sum: Float = 0
        vDSP_dotpr(a, 1, b, 1, &sum, vDSP_Length(a.count))
        return sum
    }

    /// How many separate encounters a cat already has: what, by
    /// research/FINDINGS.md, decides how well it is recognised ("met N×").
    static func encounters(of catId: String, in templates: [Template]) -> Int {
        Set(templates.filter { $0.catId == catId }.map { $0.sessionId ?? $0.photoId }).count
    }

    /// Up to `n` of the items, spread evenly (web/recognition.js `spaced`).
    static func spaced<T>(_ items: [T], _ n: Int) -> [T] {
        guard items.count > n, n > 0 else { return items }
        return (0..<n).map { items[$0 * items.count / n] }
    }
}

/// Vectors as the server keeps them: little-endian 32-bit floats, in
/// base64, of unit length (`_decode_vector` in src/admin/handler.py).
enum Vectors {
    static func encode(_ vector: [Float]) -> String {
        var data = Data(capacity: vector.count * 4)
        for value in vector {
            withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) }
        }
        return data.base64EncodedString()
    }

    static func decode(_ text: String) -> [Float]? {
        guard let data = Data(base64Encoded: text), !data.isEmpty, data.count % 4 == 0 else { return nil }
        let vector = stride(from: 0, to: data.count, by: 4).map { offset -> Float in
            let bits = data[data.startIndex + offset ..< data.startIndex + offset + 4]
                .enumerated()
                .reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
            return Float(bitPattern: bits)
        }
        return vector.allSatisfy(\.isFinite) ? vector : nil
    }

    /// The vector at length one, or nil for one with no length. The model
    /// normalises inside; at 16 bits on the phone it may land a little off.
    static func unit(_ vector: [Float]) -> [Float]? {
        let length = vector.reduce(Float(0)) { $0 + $1 * $1 }.squareRoot()
        guard length.isFinite, length > 0 else { return nil }
        return vector.map { $0 / length }
    }
}

/// The model's part of the site's manifest (`coreml`, written by
/// scripts/publish_model.py): which version, its files with their sizes
/// and hashes, and its self-test.
struct ModelPart: Equatable {
    struct File: Equatable {
        /// Inside the package, as `Data/com.apple.CoreML/model.mlmodel`.
        let path: String
        let bytes: Int
        let sha256: String
    }

    let version: String
    let inputSize: Int
    let input: String
    let output: String
    let dimensions: Int
    /// Where the package's files are on the site, ending in a slash.
    let package: String
    let files: [File]
    let bytes: Int
    let selftest: String
    let license: String

    /// The part, or nil: none published, or one this app cannot use.
    static func read(_ manifest: [String: Any]) -> ModelPart? {
        guard
            let part = manifest["coreml"] as? [String: Any],
            let version = part["version"] as? String, Guess.isVersion(version),
            let inputSize = part["inputSize"] as? Int, (32...1024).contains(inputSize),
            let input = part["input"] as? String, !input.isEmpty,
            let output = part["output"] as? String, !output.isEmpty,
            let dimensions = part["dimensions"] as? Int, (64...4096).contains(dimensions),
            let package = part["package"] as? String, package.hasPrefix("/model/"), package.hasSuffix("/"),
            let selftest = part["selftest"] as? String, selftest.hasPrefix("/model/"),
            let listed = part["files"] as? [[String: Any]], !listed.isEmpty
        else { return nil }
        var files: [File] = []
        for entry in listed {
            guard
                let path = entry["path"] as? String, ModelPart.safe(path),
                let bytes = entry["bytes"] as? Int, bytes >= 0,
                let sha256 = entry["sha256"] as? String,
                sha256.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil
            else { return nil }
            files.append(File(path: path, bytes: bytes, sha256: sha256))
        }
        guard files.contains(where: { $0.path == "Manifest.json" }) else { return nil }
        return ModelPart(
            version: version,
            inputSize: inputSize,
            input: input,
            output: output,
            dimensions: dimensions,
            package: package,
            files: files,
            bytes: files.reduce(0) { $0 + $1.bytes },
            selftest: selftest,
            license: part["license"] as? String ?? ""
        )
    }

    /// A path inside the package, and only inside it.
    static func safe(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && !path.contains("\\")
            && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }
}

/// The check the model passes before it is used, on this phone, every
/// time it is loaded: three inputs built from formulas, and the original
/// model's vector for each (research/catreid/export_coreml.py). A file
/// that does not give the same vectors is refused.
enum SelfTest {
    /// In the exporter's order (`PATTERNS`).
    static let names = ["ramp", "checker", "rings"]

    struct Expected: Equatable {
        let floor: Float
        let vectors: [[Float]]
    }

    /// The published file, read whole or not at all.
    static func read(_ data: Data, inputSize: Int, dimensions: Int) -> Expected? {
        guard
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            json["inputSize"] as? Int == inputSize,
            let floor = (json["floor"] as? NSNumber)?.floatValue, floor > 0, floor < 1,
            let patterns = json["patterns"] as? [[String: Any]],
            patterns.compactMap({ $0["name"] as? String }) == names
        else { return nil }
        let vectors = patterns.compactMap { pattern -> [Float]? in
            guard let numbers = pattern["embedding"] as? [NSNumber], numbers.count == dimensions else { return nil }
            return Vectors.unit(numbers.map(\.floatValue))
        }
        guard vectors.count == names.count else { return nil }
        return Expected(floor: floor, vectors: vectors)
    }

    /// `pattern` in research/catreid/export_coreml.py: an input in [0, 1],
    /// channels first, from a formula alone. tests/research/
    /// test_export_coreml.py holds the exporter to known pixels; these are
    /// the same formulas.
    static func pattern(_ name: String, size: Int) -> [Float]? {
        guard names.contains(name), size > 1 else { return nil }
        let plane = size * size
        let last = Float(size - 1)
        let half = Float(size) / 2
        var out = [Float](repeating: 0, count: 3 * plane)
        for y in 0..<size {
            for x in 0..<size {
                let index = y * size + x
                let fx = Float(x)
                let fy = Float(y)
                let rgb: (Float, Float, Float)
                switch name {
                case "ramp":
                    rgb = (fx / last, fy / last, (fx + fy) / (2 * last))
                case "checker":
                    let cell = Float((x / 16 + y / 16) % 2)
                    rgb = (cell, 1 - cell, 0.5)
                default:
                    let r = ((fx - half) * (fx - half) + (fy - half) * (fy - half)).squareRoot()
                    rgb = ((sin(r / 6) + 1) / 2, (cos(r / 9) + 1) / 2, (sin(r / 13 + 1) + 1) / 2)
                }
                out[index] = rgb.0
                out[plane + index] = rgb.1
                out[2 * plane + index] = rgb.2
            }
        }
        return out
    }

    /// The least cosine between what the model gave and what it should
    /// have; -1 if anything is missing.
    static func least(_ got: [[Float]], _ expected: Expected) -> Float {
        guard got.count == expected.vectors.count else { return -1 }
        return zip(got, expected.vectors).map { Ranking.dot($0, $1) }.min() ?? -1
    }
}

/// A photo made into what the model reads (web/recognition.js
/// `pixelsOfBlob`): the centre square, scaled to the model's size, RGB in
/// [0, 1], channels first.
enum Pixels {
    /// A photo is read at this size at most first: the size of the labeled
    /// photos' derivative (`medium-1024.webp`) their vectors are made from,
    /// and a twelfth of the work of a camera's full picture.
    static let read = 1024

    static func of(_ data: Data, size: Int) -> [Float]? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: read,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return of(image, size: size)
    }

    static func of(_ image: CGImage, size: Int) -> [Float]? {
        let side = min(image.width, image.height)
        guard
            side > 0, size > 0,
            let square = image.cropping(to: CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side)),
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil,
                width: size,
                height: size,
                bitsPerComponent: 8,
                bytesPerRow: size * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
        else { return nil }
        context.interpolationQuality = .high
        context.draw(square, in: CGRect(x: 0, y: 0, width: size, height: size))
        guard let data = context.data else { return nil }
        // The first row in memory is the picture's top row.
        let bytes = data.bindMemory(to: UInt8.self, capacity: size * size * 4)
        let plane = size * size
        var out = [Float](repeating: 0, count: 3 * plane)
        for index in 0..<plane {
            out[index] = Float(bytes[index * 4]) / 255
            out[plane + index] = Float(bytes[index * 4 + 1]) / 255
            out[2 * plane + index] = Float(bytes[index * 4 + 2]) / 255
        }
        return out
    }
}
