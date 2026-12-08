import Foundation

/// The model in the app (CLAUDE.md, "Recognition in the app"): started in
/// the background when Scan opens, it looks at an encounter's photos as
/// they are sent and ranks the cats for "Which cat?". It only ranks: the
/// member says which cat it was, and their answer, with what was shown,
/// is how the model is scored. While the camera is on a cat it also looks
/// at the live view (`glance`, `rank`; Live.swift), for a guess the member
/// confirms; the photos taken meanwhile are looked at as they come, and
/// their vectors join that guess (`seen`).
///
/// It matches against the labeled photos' vectors for its own version,
/// which every phone downloads (`GET /api/recognition/vectors`): numbers,
/// not photos. An admin's phone makes the ones nobody has made yet, from
/// the labeled photos, and shares them, as an admin's browser does for
/// the web app's model; a vector of one model is never matched against
/// another's.
@MainActor
final class Recognizer: ObservableObject {
    enum Phase: Equatable {
        case idle
        case loading
        case ready
        /// Not on this phone, and the phone is in Low Data Mode: its
        /// download (`bytes`) waits until that is off, tried again at the
        /// next Scan a minute on, or until the member says "Download now".
        case lowData(bytes: Int)
        /// None now: not published, not reachable, or refused by its
        /// self-test. Tried again at the next Scan, a minute on.
        case off
    }

    @Published private(set) var phase: Phase = .idle
    /// The labeled photos' vectors for this model.
    @Published private(set) var templates: [Template] = []

    /// As many of an encounter's photos as the model looks at, spread over
    /// it (`MAX_QUERY_FRAMES` in web/recognition.js).
    static let frames = 8
    /// The shared vectors are read again after this long.
    static let refresh: TimeInterval = 5 * 60
    /// A model that could not be had is tried again after this long.
    static let retry: TimeInterval = 60
    /// How long a guess waits for an admin's phone still learning the
    /// labeled photos: long enough for a campus of today's size (47 photos
    /// in 16 s on the owner's phone, 2026-12-01), not so long that a
    /// campus of hundreds holds the guess for minutes.
    static let learningWait: TimeInterval = 20
    /// An admin's phone shares this many vectors a call (`VECTOR_WRITE_BATCH`).
    static let batch = 25

    private let source: ModelSource
    private let backend: Backend
    private let photos: Photos
    private let trail: Trail
    private var engine: Engine?
    /// The start under way, or the one that made `engine`. It ends once
    /// the phase is said and the learning has begun, so a guess waiting
    /// for it finds both.
    private var loading: Task<Engine?, Never>?
    private var failedAt: Date?
    private var learning: Task<Void, Never>?
    private var learnedAt: Date?
    /// When an admin's phone last shared the vectors nobody had made.
    private var taughtAt: Date?
    /// The account was found to be an admin's: kept, so the phone teaches
    /// once the model has loaded and any read under way has ended, even if
    /// it was asked while either was going on.
    private var adminAsked = false
    /// Each photo's vector, by its id, for this run only: never written
    /// to the phone.
    private var vectors: [String: Task<[Float]?, Never>] = [:]
    /// How long each photo took, in milliseconds: said once per guess, not
    /// once per photo, so the trail's eighty lines keep the rest.
    private var took: [String: (read: Int, all: Int)] = [:]
    /// The vectors already made, by their photo's id: what the live guess
    /// reads without waiting (`seen`). For this run only, as `vectors`.
    private var finished: [String: [Float]] = [:]

    init(source: ModelSource, backend: Backend, photos: Photos, trail: Trail) {
        self.source = source
        self.backend = backend
        self.photos = photos
        self.trail = trail
    }

    /// The model's version, once it is ready.
    var version: String? {
        engine?.version
    }

    /// The model's size while its download waits for Low Data Mode to be
    /// off; nil otherwise.
    var waitingDownload: Int? {
        if case .lowData(let bytes) = phase {
            return bytes
        }
        return nil
    }

    /// How many separate encounters the model has of a cat ("met N×").
    func encounters(of catId: String) -> Int {
        Ranking.encounters(of: catId, in: templates)
    }

    /// Starts the model, in the background, and reads what it knows. Never
    /// in a tap's way: starting a model held the thread it started on for
    /// seconds in the web app (CLAUDE.md, "Starting the model stops the
    /// thread it starts on"), so nothing here waits for it, "Download now"
    /// included. `anyway`: the member said "Download now" in Low Data
    /// Mode, so the model's files may come over it, and at once, not a
    /// minute on.
    func prepare(admin: Bool, anyway: Bool = false) {
        // Kept for whenever the model can act on it: an ask that comes
        // while the model still loads or reads is never dropped.
        if admin {
            adminAsked = true
        }
        if loading == nil {
            if !anyway, let failedAt, Date().timeIntervalSince(failedAt) < Recognizer.retry {
                return
            }
            phase = .loading
            let source = self.source
            let started = Task.detached(priority: .utility) { await source.engine(anyway: anyway) }
            loading = Task { () -> Engine? in
                switch await started.value {
                case .ready(let made):
                    self.engine = made
                    self.phase = .ready
                    self.learn(admin: self.adminAsked)
                    return made
                case .lowData(let bytes):
                    self.loading = nil
                    self.failedAt = Date()
                    self.phase = .lowData(bytes: bytes)
                    return nil
                case .off:
                    self.loading = nil
                    self.failedAt = Date()
                    self.phase = .off
                    return nil
                }
            }
        } else if engine != nil {
            learn(admin: adminAsked)
        }
    }

    /// The encounter's photos, as they are sent: up to eight, spread over
    /// it, each made into a vector in the background. With no model and
    /// none on its way nothing is kept, so a start after it ("Download
    /// now") looks at the same photos then.
    func look(_ shots: [(id: String, jpeg: Data)]) {
        guard engine != nil || loading != nil else { return }
        for shot in Ranking.spaced(shots, Recognizer.frames) where vectors[shot.id] == nil {
            let jpeg = shot.jpeg
            vectors[shot.id] = Task { () -> [Float]? in
                guard let engine = await self.ready() else { return nil }
                let size = engine.inputSize
                let began = Date()
                let pixels = await Task.detached(priority: .userInitiated) { Pixels.of(jpeg, size: size) }.value
                guard let pixels else {
                    self.trail.mark("model: a photo it could not read")
                    return nil
                }
                let read = SiteModel.ms(since: began)
                guard let vector = try? await engine.embed(pixels) else {
                    self.trail.mark("model: a photo it could not look at")
                    return nil
                }
                self.took[shot.id] = (read, SiteModel.ms(since: began))
                self.finished[shot.id] = vector
                return vector
            }
        }
    }

    /// The model's guess for an encounter's photos, over the cats listed,
    /// best first; nil when there is no model, nothing learned yet, or no
    /// photo it looked at.
    func guess(photoIds: [String], cats: Set<String>) async -> Guess? {
        guard let engine = await ready() else { return nil }
        if templates.isEmpty, let learning {
            await learning.value
        }
        // An admin's phone may still be learning the labeled photos (the
        // first Scan of a new model): the guess waits a little for them,
        // so it is not made against half the campus. The list is on
        // screen meanwhile.
        // A page gone away cancels its guess, and a cancelled sleep throws
        // at once: the wait ends there, or it would spin on the main
        // thread until the learning ends (the reviewer, #224).
        let waiting = Date()
        while learning != nil, Date().timeIntervalSince(waiting) < Recognizer.learningWait {
            do {
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                return nil
            }
        }
        if learning != nil {
            trail.mark("model: guessing before it has learned every labeled photo, from \(templates.count)")
        }
        guard !templates.isEmpty else { return nil }
        let began = Date()
        var query: [[Float]] = []
        var times: [(read: Int, all: Int)] = []
        for id in photoIds {
            if let task = vectors[id], let vector = await task.value {
                query.append(vector)
                times += took[id].map { [$0] } ?? []
            }
        }
        guard !query.isEmpty else { return nil }
        let ranked = Ranking.rank(query, templates: templates).filter { cats.contains($0.catId) }
        guard !ranked.isEmpty else { return nil }
        let each = times.isEmpty ? 0 : times.map { $0.all }.reduce(0, +) / times.count
        let reading = times.isEmpty ? 0 : times.map { $0.read }.reduce(0, +) / times.count
        trail.mark("model: guessed from \(query.count) photos in \(SiteModel.ms(since: began)) ms; a photo took \(each) ms, \(reading) of them reading it")
        return Guess(version: engine.version, ranked: Array(ranked.prefix(Guess.keep)), photoCount: query.count)
    }

    /// Live recognition (Live.swift): the vector of one live frame's cat,
    /// made as a photo's is, with the same model and the same pixels. Only
    /// with a model ready: it never waits for one, and keeps nothing.
    func glance(_ frame: LiveFrame) async -> [Float]? {
        guard let engine else { return nil }
        let size = engine.inputSize
        let pixels = await Task.detached(priority: .utility) { Pixels.of(frame.crop, size: size) }.value
        guard let pixels else { return nil }
        return try? await engine.embed(pixels)
    }

    /// Live recognition: the vectors already made of these photos, in
    /// their order (`look` makes them). It waits for none and makes none:
    /// a photo still being looked at is not there yet.
    func seen(_ photoIds: [String]) -> [[Float]] {
        photoIds.compactMap { finished[$0] }
    }

    /// Live recognition: the ranking for the vectors of a cat in view, over
    /// the cats listed, as `guess` ranks an encounter's photos; nil with no
    /// model, nothing learned or no cat listed. It ranks and decides
    /// nothing: no score is compared with anything here.
    func rank(_ vectors: [[Float]], cats: Set<String>) -> Guess? {
        guard let engine, !templates.isEmpty, !vectors.isEmpty else { return nil }
        let ranked = Ranking.rank(vectors, templates: templates).filter { cats.contains($0.catId) }
        guard !ranked.isEmpty else { return nil }
        return Guess(version: engine.version, ranked: Array(ranked.prefix(Guess.keep)), photoCount: vectors.count)
    }

    /// One line for App info.
    var summary: String {
        switch phase {
        case .idle: return "model: not started"
        case .loading: return "model: starting"
        case .lowData: return "model: waiting for Low Data Mode to be off"
        case .off: return "model: none now"
        case .ready:
            let cats = Set(templates.map(\.catId)).count
            return "model: \(version ?? "?"), knows \(cats) cats from \(templates.count) photos"
        }
    }

    // ------------------------------------------------------------ learning

    private func ready() async -> Engine? {
        if let engine {
            return engine
        }
        guard let loading else { return nil }
        return await loading.value
    }

    private func learn(admin: Bool) {
        guard let engine, learning == nil else { return }
        let now = Date()
        let readDue = learnedAt.map { now.timeIntervalSince($0) >= Recognizer.refresh } ?? true
        // Teaching keeps its own time: the model starts behind the camera
        // before the account is read, so a phone first learns as a member
        // and must still teach once it is known to be an admin's, not five
        // minutes later (the reviewer, #262).
        let teachDue = admin && (taughtAt.map { now.timeIntervalSince($0) >= Recognizer.refresh } ?? true)
        guard readDue || teachDue else { return }
        learning = Task {
            if readDue {
                await read(engine)
                learnedAt = Date()
            }
            if teachDue {
                await teach(engine)
                taughtAt = Date()
            }
            learning = nil
            // Known to be an admin's phone while this read as a member's:
            // it teaches now, not at the next start (the reviewer, #263).
            if adminAsked && !teachDue {
                learn(admin: true)
            }
        }
    }

    /// What every phone matches against: the shared vectors of this model,
    /// page by page.
    private func read(_ engine: Engine) async {
        let began = Date()
        var found: [Template] = []
        var after: String?
        do {
            for _ in 0..<100 {
                let page = try await backend.vectors(version: engine.version, after: after)
                found += page.templates
                after = page.next
                if after == nil {
                    break
                }
            }
        } catch {
            trail.mark("model: shared vectors not read (\(Recognizer.why(error)))")
            return
        }
        templates = found
        let cats = Set(found.map(\.catId)).count
        trail.mark("model: knows \(cats) cats from \(found.count) photos, read in \(SiteModel.ms(since: began)) ms")
    }

    /// An admin's phone: the labeled photos no phone has made a vector of
    /// for this model, made here and shared, so every other phone
    /// downloads numbers, not photos.
    private func teach(_ engine: Engine) async {
        let gallery: [GalleryPhoto]
        do {
            gallery = try await backend.gallery()
        } catch {
            trail.mark("model: labeled photos not read (\(Recognizer.why(error)))")
            return
        }
        let known = Set(templates.map(\.photoId))
        let todo = gallery.filter { !known.contains($0.photoId) }
        guard !todo.isEmpty else { return }
        trail.mark("model: learning \(todo.count) labeled photos")
        let began = Date()
        var made: [SharedVector] = []
        var shared = 0
        let size = engine.inputSize
        for photo in todo {
            guard let data = await photos.data(photo.medium) else { continue }
            let pixels = await Task.detached(priority: .utility) { Pixels.of(data, size: size) }.value
            guard let pixels, let vector = try? await engine.embed(pixels) else { continue }
            templates.append(Template(photoId: photo.photoId, catId: photo.catId, sessionId: photo.sessionId, vector: vector))
            made.append(SharedVector(photoId: photo.photoId, vector: vector))
            if made.count == Recognizer.batch {
                shared += await share(engine, made)
                made = []
            }
        }
        if !made.isEmpty {
            shared += await share(engine, made)
        }
        trail.mark("model: learned \(todo.count) labeled photos in \(SiteModel.ms(since: began)) ms, shared \(shared)")
    }

    private func share(_ engine: Engine, _ batch: [SharedVector]) async -> Int {
        do {
            return try await backend.shareVectors(version: engine.version, batch)
        } catch {
            trail.mark("model: vectors not shared (\(Recognizer.why(error)))")
            return 0
        }
    }

    /// An API's refusal by its status, anything else by its kind.
    static func why(_ error: Error) -> String {
        if let refusal = error as? ApiError {
            return refusal.status == 0 ? "not reached" : "\(refusal.status)"
        }
        return Auth.kind(error)
    }
}
