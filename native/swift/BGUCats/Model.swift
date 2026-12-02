import CoreML
import CryptoKit
import Foundation

/// What turns a photo's pixels into a vector: the model on this phone, or
/// a stand-in in UI tests.
protocol Engine: AnyObject, Sendable {
    /// The model's version, as the server keeps its vectors.
    var version: String { get }
    /// The side of the square it reads (`Pixels`).
    var inputSize: Int { get }
    /// A unit vector for the pixels (`Pixels.of`).
    func embed(_ pixels: [Float]) async throws -> [Float]
}

/// Where the model comes from.
protocol ModelSource: AnyObject, Sendable {
    /// The model, ready and checked, or why there is none now; the trail
    /// says more. `anyway`: the member asked for it in Low Data Mode
    /// ("Download now"), so its files may come over that this once.
    func engine(anyway: Bool) async -> ModelStart
}

/// What a start of the model came to.
enum ModelStart: Sendable {
    /// Ready and checked.
    case ready(Engine)
    /// Its files are not on this phone and the phone is in Low Data Mode:
    /// the download (`bytes`) waits until that is off, or until the member
    /// asks for it.
    case lowData(bytes: Int)
    /// None now: not published, not reachable, or refused by its self-test.
    case off
}

/// Why the model is not used, in words for the trail.
struct ModelError: Error {
    let words: String
}

/// The model's files were refused because the phone is in Low Data Mode.
struct LowDataMode: Error {
    /// The download that waits.
    let bytes: Int
}

/// The model the site publishes (scripts/publish_model.py): the same one
/// the labeling desk runs, as Core ML with 8-bit weights, 27 MB. Read
/// from the site's `/model/`, downloaded once per version (in Low Data
/// Mode only when the member asks), compiled on the phone, kept out of
/// backups, and checked every time it is loaded: its self-test must give
/// the original model's vectors, where Core ML puts it or else on the CPU
/// alone, or that version is never used, nor downloaded again, on this
/// phone. The phone's Neural Engine runs it where it can
/// (`computeUnits = .all`).
final class SiteModel: ModelSource, @unchecked Sendable {
    private let trail: Trail
    private let folder: URL
    /// Any network, Low Data Mode too: the small files every start reads
    /// (the manifest, a few kilobytes, each time; the self-test, three
    /// vectors in some tens of kilobytes, once per version), so a model
    /// already on the phone is used in Low Data Mode as anywhere. And the
    /// model's own files when the member asked for them ("Download now").
    private let anyNetwork: URLSession
    /// Never in Low Data Mode, the phone's own "save my data": the model's
    /// files, 27 MB, wait until it is off, or until the member asks (the
    /// web app asks first in data-saver mode).
    private let notInLowData: URLSession

    init(trail: Trail, folder: URL = SiteModel.home) {
        self.trail = trail
        self.folder = folder
        anyNetwork = SiteModel.session(constrained: true)
        notInLowData = SiteModel.session(constrained: false)
    }

    /// Every file is checked by its hash, so nothing is cached.
    private static func session(constrained: Bool) -> URLSession {
        let configuration = URLSessionConfiguration.default
        configuration.allowsConstrainedNetworkAccess = constrained
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 60
        return URLSession(configuration: configuration)
    }

    static var home: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("model", isDirectory: true)
    }

    func engine(anyway: Bool) async -> ModelStart {
        do {
            let part = try await manifest()
            // A version that failed its self-test here is never tried, nor
            // downloaded, again: the same bytes would fail the same way.
            // A new version published is a new name, and its own chance.
            let refused = folder.appendingPathComponent("\(part.version).refused")
            if FileManager.default.fileExists(atPath: refused.path) {
                throw ModelError(words: "this version failed its self-test on this phone; waiting for another")
            }
            let compiled = try await compiledModel(part, anyway: anyway)
            let expected = try await selfTest(part)
            // Where Core ML wants first (the Neural Engine, in 16-bit
            // floats), then on the CPU alone, which computes differently:
            // a phone whose Neural Engine gives other numbers still gets a
            // model, slower.
            for units in [MLComputeUnits.all, .cpuOnly] {
                let place = units == .all ? "where Core ML puts it" : "on the CPU alone"
                let loading = Date()
                let configuration = MLModelConfiguration()
                configuration.computeUnits = units
                let model = try await MLModel.load(contentsOf: compiled, configuration: configuration)
                trail.mark("model: loaded \(place) in \(SiteModel.ms(since: loading)) ms")
                let engine = CoreMLEngine(model: model, part: part)
                let testing = Date()
                var got: [[Float]] = []
                for name in SelfTest.names {
                    guard let input = SelfTest.pattern(name, size: part.inputSize) else {
                        throw ModelError(words: "no self-test input")
                    }
                    got.append(try await engine.embed(input))
                }
                let least = SelfTest.least(got, expected)
                trail.mark("model: self-test \(String(format: "%.4f", least)), floor \(String(format: "%.2f", expected.floor)), in \(SiteModel.ms(since: testing)) ms")
                if least >= expected.floor {
                    trail.mark("model: ready, \(part.version), \(place)")
                    return .ready(engine)
                }
            }
            // Kept on the phone, and marked: no download a minute later.
            try? Data().write(to: refused)
            trail.mark("model: refused, its vectors are not the original model's; not tried again")
            return .off
        } catch let failure as ModelError {
            trail.mark("model: \(failure.words)")
            return .off
        } catch let waiting as LowDataMode {
            trail.mark("model: waiting, Low Data Mode is on")
            return .lowData(bytes: waiting.bytes)
        } catch {
            trail.mark("model: not now (\(Auth.kind(error)))")
            return .off
        }
    }

    /// The manifest's part for this app, read fresh every time, on any
    /// network: a few kilobytes.
    private func manifest() async throws -> ModelPart {
        let (data, response) = try await anyNetwork.data(from: Site.origin.appendingPathComponent("model/manifest.json"))
        guard
            (response as? HTTPURLResponse)?.statusCode == 200,
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { throw ModelError(words: "no manifest on the site") }
        guard let part = ModelPart.read(json) else {
            throw ModelError(words: "none published for the iPhone yet")
        }
        return part
    }

    /// The compiled model of this version: kept from an earlier start, or
    /// downloaded file by file (each checked by its size and hash) and
    /// compiled here. Another version's files are dropped. In Low Data
    /// Mode the download is refused at once, before a byte comes, unless
    /// the member asked for it (`anyway`).
    private func compiledModel(_ part: ModelPart, anyway: Bool) async throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        var kept = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? kept.setResourceValues(values)
        let compiled = folder.appendingPathComponent("\(part.version).mlmodelc", isDirectory: true)
        if files.fileExists(atPath: compiled.path) {
            return compiled
        }
        for name in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] where !name.hasPrefix(part.version) {
            try? files.removeItem(at: folder.appendingPathComponent(name))
        }

        let package = files.temporaryDirectory.appendingPathComponent("\(part.version).mlpackage", isDirectory: true)
        try? files.removeItem(at: package)
        defer { try? files.removeItem(at: package) }
        let network = anyway ? anyNetwork : notInLowData
        let downloading = Date()
        var started = false
        for file in part.files {
            let target = package.appendingPathComponent(file.path)
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let address = Site.origin.appendingPathComponent(String(part.package.dropFirst()) + file.path)
            let fetched: (URL, URLResponse)
            do {
                fetched = try await network.download(from: address)
            } catch let failure as URLError where failure.networkUnavailableReason == .constrained {
                // Low Data Mode, by the reason iOS gives: the code alone,
                // "not connected", is also a phone with no network at all.
                throw LowDataMode(bytes: part.bytes)
            }
            let (downloaded, response) = fetched
            if !started {
                // Said once the first file comes, so a download refused
                // in Low Data Mode is not said to have begun.
                started = true
                trail.mark("model: downloading \(String(format: "%.1f", Double(part.bytes) / 1_048_576)) MB\(anyway ? ", asked for in Low Data Mode" : "")")
            }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                try? files.removeItem(at: downloaded)
                throw ModelError(words: "a file of it is missing on the site")
            }
            try files.moveItem(at: downloaded, to: target)
            let read = try SiteModel.sha256(of: target)
            guard read.bytes == file.bytes, read.digest == file.sha256 else {
                throw ModelError(words: "a file of it arrived damaged")
            }
        }
        trail.mark("model: downloaded in \(String(format: "%.1f", Date().timeIntervalSince(downloading))) s")

        let compiling = Date()
        let made = try await MLModel.compileModel(at: package)
        try? files.removeItem(at: compiled)
        try files.moveItem(at: made, to: compiled)
        trail.mark("model: compiled in \(SiteModel.ms(since: compiling)) ms")
        return compiled
    }

    /// The self-test published with the model, kept beside it: read once
    /// per version, on any network, three vectors in some tens of
    /// kilobytes.
    private func selfTest(_ part: ModelPart) async throws -> SelfTest.Expected {
        let kept = folder.appendingPathComponent("\(part.version)-selftest.json")
        let data: Data
        if let saved = try? Data(contentsOf: kept) {
            data = saved
        } else {
            let (fetched, response) = try await anyNetwork.data(from: Site.origin.appendingPathComponent(String(part.selftest.dropFirst())))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw ModelError(words: "its self-test is missing on the site")
            }
            data = fetched
        }
        guard let expected = SelfTest.read(data, inputSize: part.inputSize, dimensions: part.dimensions) else {
            try? FileManager.default.removeItem(at: kept)
            throw ModelError(words: "its self-test cannot be read")
        }
        try? data.write(to: kept)
        return expected
    }

    /// The file's SHA-256 and its size, read once. The size is counted
    /// here rather than asked of the file system, whose file attributes
    /// are an API Apple wants a reason for (the privacy manifest gives one
    /// for UserDefaults alone).
    static func sha256(of file: URL) throws -> (digest: String, bytes: Int) {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        var bytes = 0
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
            bytes += chunk.count
        }
        return (hasher.finalize().map { String(format: "%02x", $0) }.joined(), bytes)
    }

    static func ms(since start: Date) -> Int {
        Int(Date().timeIntervalSince(start) * 1000)
    }
}

/// The model, loaded. One photo at a time: an actor.
actor CoreMLEngine: Engine {
    nonisolated let version: String
    nonisolated let inputSize: Int
    private let model: MLModel
    private let input: String
    private let output: String

    init(model: MLModel, part: ModelPart) {
        self.model = model
        version = part.version
        inputSize = part.inputSize
        input = part.input
        output = part.output
    }

    func embed(_ pixels: [Float]) async throws -> [Float] {
        let size = inputSize
        let plane = size * size
        guard pixels.count == 3 * plane else { throw ModelError(words: "an input of the wrong size") }
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: pixels.count)
        buffer.initialize(from: pixels, count: pixels.count)
        // [1, 3, size, size], channels first, as the exporter traced it.
        let array = try MLMultiArray(
            dataPointer: buffer,
            shape: [1, 3, NSNumber(value: size), NSNumber(value: size)],
            dataType: .float32,
            strides: [NSNumber(value: 3 * plane), NSNumber(value: plane), NSNumber(value: size), 1],
            deallocator: { $0.deallocate() }
        )
        let features = try MLDictionaryFeatureProvider(dictionary: [input: MLFeatureValue(multiArray: array)])
        let result = try await model.prediction(from: features)
        guard let out = result.featureValue(for: output)?.multiArrayValue, out.count > 0 else {
            throw ModelError(words: "the model gave no vector")
        }
        var vector = [Float](repeating: 0, count: out.count)
        for index in 0..<out.count {
            vector[index] = out[index].floatValue
        }
        guard let unit = Vectors.unit(vector) else { throw ModelError(words: "the model gave an empty vector") }
        return unit
    }
}

/// For UI tests: a model that is there at once and is made of nothing.
/// Every photo, once made into pixels as for the real one, gives the same
/// vector, so the guess is the same on every run (`StandInBackend`'s
/// shared vectors are made against it).
final class StandInModel: ModelSource, @unchecked Sendable {
    private let trail: Trail

    init(trail: Trail) {
        self.trail = trail
    }

    func engine(anyway: Bool) async -> ModelStart {
        trail.mark("model: ready, \(StandInEngine.name)")
        return .ready(StandInEngine())
    }
}

/// For UI tests: no model at all, as on a phone that has none yet.
final class NoModel: ModelSource, @unchecked Sendable {
    func engine(anyway: Bool) async -> ModelStart {
        .off
    }
}

final class StandInEngine: Engine, @unchecked Sendable {
    static let name = "standin-1"
    static let dimensions = 64

    let version = StandInEngine.name
    let inputSize = 224

    func embed(_ pixels: [Float]) async throws -> [Float] {
        guard pixels.count == 3 * inputSize * inputSize, pixels.allSatisfy({ (0...1).contains($0) }) else {
            throw ModelError(words: "an input of the wrong size")
        }
        return StandInEngine.vector(score: 1, axis: 1)
    }

    /// A unit vector whose score against every photo's is `score`.
    static func vector(score: Float, axis: Int) -> [Float] {
        var vector = [Float](repeating: 0, count: dimensions)
        vector[0] = score
        vector[axis] = (1 - score * score).squareRoot()
        return vector
    }
}
