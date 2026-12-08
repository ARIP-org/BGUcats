import SwiftUI
import UIKit

/// The upload queue: the web app's (web/outbox.js), for this app. What is
/// sent is written to the phone first (each photo's file, once, and a small
/// index beside them) and uploaded from there, so a dead spot on campus or a
/// closed app never loses a photo: the queue goes on at the next launch.
/// Nothing leaves the phone's storage until the server has confirmed it.
///
/// Every id is a ULID made here (`Ulid.swift`), so a retry after a lost
/// answer lands on the same records. The write order is the web app's: the encounter (with its
/// first photo, never empty), then for each photo its record as `pending`,
/// its bytes, and the confirmation. A photo never goes before its
/// encounter, and one photo's failure never holds up the others.
///
/// What follows the photos rides here too (rows 6, 8 and 9 of "The capture
/// flow" in docs/app-plan/04-api.md): the member's pick or their new cat's
/// proposal, then the post. Each waits until every photo of its encounter
/// is confirmed, goes once, in that order, and is kept in the index until
/// the server has it. `not_ready` is "try again shortly"; `already_posted`
/// is the post already there, `already_proposed` the proposal.
///
/// A case for a cat that is hurt or sick rides here too, behind its
/// encounter's photos (`openCase`): it goes once the encounter exists, and
/// `uploading` (425, a photo's record not written yet) waits and goes again
/// with no tap. A case refused for good leaves the queue, and the form,
/// which is still up, says why.
///
/// Beside the queue, the Scan screen's flow (`ScanFlow`): which encounter
/// it is about and how far the member got, kept so a closed app comes back
/// to the same page.
@MainActor
final class Outbox: ObservableObject {
    /// One photo as the screen shows it.
    enum State: Equatable {
        case waiting
        /// Its bytes are going: 0 to 1.
        case sending(Double)
        /// It failed and will be tried again; in words, why.
        case retrying(String)
        /// Refused for good; in words, why. "Try again" is a person's call.
        case failed(String)
        case sent
    }

    struct Shown: Identifiable {
        let id: String
        let gallery: Bool
        var thumb: UIImage?
    }

    /// What is kept in the index. No name, no picture: ids, places, times.
    struct Encounter: Codable {
        let id: String
        let place: Fix?
        var created: Bool
        /// What follows its photos, once "Post" was tapped. Absent from an
        /// index written before this existed: nothing follows.
        var after: After? = nil
        /// The cases opened from it and not on the server yet. Absent from
        /// an index written before cases: none.
        var cases: [CaseBody]? = nil

        /// It is kept while something of it is still to send, or a refusal
        /// of its post is still to show.
        var holds: Bool {
            (after?.kept ?? false) || !(cases ?? []).isEmpty
        }
    }

    /// A case as the form shows it, by its id.
    enum CaseState: Equatable {
        /// Kept on the phone; `why` says why it has not gone yet, if it
        /// was tried and must be tried again.
        case waiting(String?)
        case sent
        /// Refused for good: the server's word and its sentence. It is no
        /// longer in the queue.
        case refused(code: String?, message: String)
    }

    /// The pick or the proposal, and the post, of one encounter, and which
    /// have gone.
    struct After: Codable, Equatable {
        var pick: PickBody?
        var pickSent = false
        /// Optional, both: an index kept before they existed has neither,
        /// and must still be read (a field it lacks would drop it whole).
        var proposal: ProposalBody?
        var proposalDone: Bool?
        var post: PostBody?
        var postSent = false
        /// The post, or with no post the proposal, refused for good, in
        /// words: it is not tried again.
        var postFailed: String?

        /// Something here is still to send.
        var pending: Bool {
            (pick != nil && !pickSent)
                || (proposal != nil && proposalDone != true)
                || (post != nil && !postSent && postFailed == nil)
        }

        /// Kept in the index: something is still to send, or a post was
        /// refused for good and its flow, which shows why, is not over. The
        /// refusal lives here only, so forgetting it would turn "Posted"
        /// after a launch into a post that was never made.
        var kept: Bool {
            pending || postFailed != nil
        }
    }

    /// A post as the screen shows it; with no post, a new cat's proposal.
    enum PostState: Equatable {
        /// Kept on the phone; it goes once the photos have.
        case waiting
        case sent
        case failed(String)
    }

    struct Item: Codable {
        let id: String
        let encounterId: String
        let gallery: Bool
        let capturedAt: Date?
        let place: Fix?
        var failed: String?
    }

    struct Index: Codable {
        var encounters: [Encounter] = []
        var items: [Item] = []
    }

    /// The photos of the last "Send", in order, with each one's state.
    @Published private(set) var batch: [Shown] = []
    @Published private(set) var states: [String: State] = [:]
    /// Each post "Post" queued (or proposal "Just add" queued), by its
    /// encounter.
    @Published private(set) var posts: [String: PostState] = [:]
    /// How many posts reached the server since the app opened: the feed
    /// reads itself again when it changes.
    @Published private(set) var postsSent = 0
    /// Each case queued in this run of the app, by its id.
    @Published private(set) var cases: [String: CaseState] = [:]
    /// The Scan screen's flow, kept beside the queue; nil when none is open.
    @Published private(set) var flow: ScanFlow?
    /// The flow's small pictures, by photo id.
    @Published private(set) var flowThumbs: [String: UIImage] = [:]
    /// The queue kept on the phone has been read (`open`), and with it the
    /// flow the last launch left. The camera the app opens on is up before
    /// it is (Home.swift), so it brings that flow back once this is true.
    @Published private(set) var isOpen = false

    /// Photos in flight at once, as in the web app: each is three round
    /// trips, and on a phone's link waiting is most of the time.
    static let parallel = 3

    private let folder: URL
    private let backend: Backend
    private let trail: Trail
    /// Waits between passes that left something to try again, then the last.
    private let waits: [Double]
    private var index = Index()
    private var opened = false
    private var running = false
    private var again = false
    private var failures = 0
    private var sleeper: Task<Void, Never>?

    init(folder: URL, backend: Backend, trail: Trail, waits: [Double] = [2, 5, 15, 60]) {
        self.folder = folder
        self.backend = backend
        self.trail = trail
        self.waits = waits
    }

    /// Where the real app keeps its queue: its own storage, not the cache,
    /// which iOS may empty.
    static var home: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("outbox", isDirectory: true)
    }

    // ------------------------------------------------------------ the screen

    var sentCount: Int {
        batch.filter { states[$0.id] == .sent }.count
    }

    var failedCount: Int {
        batch.filter { if case .failed = states[$0.id] { return true } else { return false } }.count
    }

    /// Something of the batch is still on its way.
    var busy: Bool {
        batch.contains { shown in
            switch states[shown.id] {
            case .sent, .failed: return false
            default: return true
            }
        }
    }

    /// Opens the queue kept on the phone and sends what waits in it. The
    /// app's start, behind the camera once it is live, with the tokens
    /// kept on the phone (the account need not be read): no tap needed.
    func open() {
        guard !opened else {
            kick()
            return
        }
        opened = true
        if let data = try? Data(contentsOf: indexFile), let kept = try? JSONDecoder().decode(Index.self, from: data) {
            index = kept
        }
        // A record whose file is not there cannot be sent; a file with no
        // record was written by a "Send" that never finished writing.
        let files = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        index.items.removeAll { !files.contains(Outbox.fileName($0.id)) }
        let known = Set(index.items.map { Outbox.fileName($0.id) })
        for name in files where name.hasSuffix(".jpg") && !known.contains(name) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        let kept = index.items
        index.encounters.removeAll { encounter in
            !kept.contains { $0.encounterId == encounter.id } && !encounter.holds
        }
        save()
        for encounter in index.encounters {
            for waiting in encounter.cases ?? [] {
                cases[waiting.caseId] = .waiting(nil)
            }
        }
        for encounter in index.encounters where encounter.after?.post != nil || encounter.after?.proposal != nil {
            if let failed = encounter.after?.postFailed {
                posts[encounter.id] = .failed(failed)
            } else if encounter.after?.pending == true {
                posts[encounter.id] = .waiting
            }
        }
        openFlow()
        // A refusal is kept for its flow only: with that flow gone, so is it.
        dropRefused(keeping: flow?.encounterId)
        isOpen = true
        guard !index.items.isEmpty else {
            kick()
            return
        }

        batch = index.items.map { Shown(id: $0.id, gallery: $0.gallery, thumb: nil) }
        for item in index.items {
            states[item.id] = item.failed.map { .failed($0) } ?? .waiting
        }
        trail.mark("upload: \(index.items.count) waiting from before")
        // The small pictures, read away from the screen's thread.
        for item in index.items {
            let file = self.file(item.id)
            Task.detached(priority: .utility) {
                let small = UIImage(contentsOfFile: file.path).map(Shrink.thumb)
                await MainActor.run { self.setThumb(item.id, small) }
            }
        }
        kick()
    }

    /// "Send": writes the photos to the phone, then the index, then sends.
    /// `lateFix`: where the phone is now, for an encounter whose camera
    /// photos were all taken before the first fix. `alone`: the photos of
    /// a case on its own ("A cat needs help"): the same encounter, the
    /// same write order; its flow goes to the case form alone.
    @discardableResult
    func send(_ photos: [Chosen], lateFix: Fix?, alone: Bool = false) async throws -> String? {
        guard !photos.isEmpty else { return nil }
        let folder = self.folder
        try await Task.detached(priority: .userInitiated) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for photo in photos {
                // Written once and never again: only read from here on.
                try photo.jpeg.write(to: folder.appendingPathComponent(Outbox.fileName(photo.id)), options: .atomic)
            }
        }.value

        // The encounter is placed by its first camera photo that has a
        // place, never by a photo from the gallery.
        let camera = photos.filter { !$0.gallery }
        let place = camera.first(where: { $0.place != nil })?.place ?? (camera.isEmpty ? nil : lateFix)
        let encounter = Encounter(id: Ulid.make(), place: place, created: false)
        index.encounters.append(encounter)
        index.items += photos.map {
            Item(id: $0.id, encounterId: encounter.id, gallery: $0.gallery, capturedAt: $0.capturedAt, place: $0.gallery ? nil : $0.place, failed: nil)
        }
        save()
        batch = photos.map { Shown(id: $0.id, gallery: $0.gallery, thumb: $0.thumb) }
        for photo in photos {
            states[photo.id] = .waiting
        }
        trail.mark("upload: \(photos.count) photos queued")
        // The flow names only photos the queue already holds.
        startFlow(encounterId: encounter.id, photos: photos, alone: alone)
        kick()
        return encounter.id
    }

    /// "Try again" on photos refused for good.
    func retryFailed() {
        for at in index.items.indices where index.items[at].failed != nil {
            index.items[at].failed = nil
            states[index.items[at].id] = .waiting
        }
        save()
        kick()
    }

    /// "Scan another cat": the batch and the flow leave the screen, and
    /// photos refused for good leave the phone, and any post waiting for
    /// them goes without them (or not at all, if none is left).
    func clear() {
        let dropped = Set(index.items.filter { $0.failed != nil }.map(\.id))
        for photoId in dropped {
            forget(photoId)
        }
        for at in index.encounters.indices {
            guard var post = index.encounters[at].after?.post, !dropped.isDisjoint(with: post.photoIds) else { continue }
            post.photoIds.removeAll { dropped.contains($0) }
            let encounterId = index.encounters[at].id
            if post.photoIds.isEmpty {
                index.encounters[at].after?.post = nil
                posts[encounterId] = nil
            } else {
                index.encounters[at].after?.post = post
            }
        }
        save()
        batch = []
        states = [:]
        endFlow()
    }

    /// "Post" or "Just add": the pick (nil for "Not sure" and a new cat),
    /// the proposal (a new cat's) and the post (nil for "Just add"), queued
    /// behind the encounter's photos. Its photos may all be on the server
    /// already, and the encounter forgotten here: it comes back, as created.
    func finish(encounterId: String, pick: PickBody?, proposal: ProposalBody? = nil, post: PostBody?) {
        let after = After(pick: pick, proposal: proposal, post: post)
        if let at = index.encounters.firstIndex(where: { $0.id == encounterId }) {
            index.encounters[at].after = after
        } else {
            index.encounters.append(Encounter(id: encounterId, place: nil, created: true, after: after))
        }
        posts[encounterId] = post == nil && proposal == nil ? nil : PostState.waiting
        save()
        let what: [String?] = [pick == nil ? "no pick" : "pick", proposal == nil ? nil : "a proposal", post == nil ? "no post" : "a post"]
        trail.mark("upload: \(what.compactMap { $0 }.joined(separator: ", ")) queued")
        kick()
    }

    /// "Send" on the case form: the case, queued behind its encounter's
    /// photos. They may all be on the server already, and the encounter
    /// forgotten here: it comes back, as created. The same id again
    /// replaces what was queued under it.
    func openCase(_ body: CaseBody) {
        if let at = index.encounters.firstIndex(where: { $0.id == body.sessionId }) {
            var waiting = index.encounters[at].cases ?? []
            waiting.removeAll { $0.caseId == body.caseId }
            waiting.append(body)
            index.encounters[at].cases = waiting
        } else {
            index.encounters.append(Encounter(id: body.sessionId, place: nil, created: true, cases: [body]))
        }
        cases[body.caseId] = .waiting(nil)
        save()
        trail.mark("upload: a case queued")
        kick()
    }

    /// The account is being deleted: everything waiting leaves the phone,
    /// photos, picks, proposals, posts and the scan flow, and the folder
    /// with them. Nothing of it could be sent any more: every call by the
    /// person answers `gone`. A launch after this opens an empty queue.
    func dropEverything() {
        sleeper?.cancel()
        index = Index()
        batch = []
        states = [:]
        posts = [:]
        cases = [:]
        flow = nil
        flowThumbs = [:]
        opened = false
        isOpen = false
        try? FileManager.default.removeItem(at: folder)
        trail.mark("upload: everything waiting dropped")
    }

    // ------------------------------------------------------------ the sending

    func kick() {
        if running {
            again = true
            sleeper?.cancel()
            return
        }
        running = true
        Task { await drain() }
    }

    private func drain() async {
        while true {
            again = false
            let stuck = await pass()
            if again {
                continue
            }
            guard stuck else { break }
            failures += 1
            let wait = waits[min(failures, waits.count) - 1]
            let sleeper = Task<Void, Never> {
                try? await Task.sleep(for: .seconds(wait))
            }
            self.sleeper = sleeper
            await sleeper.value
            self.sleeper = nil
        }
        failures = 0
        running = false
    }

    /// One pass over the queue: the encounters first, then the photos of
    /// those that exist, three at a time. Answers whether something is left
    /// to try again.
    private func pass() async -> Bool {
        var stuck = false
        for encounter in index.encounters where !encounter.created {
            let items = index.items.filter { $0.encounterId == encounter.id && $0.failed == nil }
            guard !items.isEmpty else { continue }
            do {
                let status = try await backend.createEncounter(id: encounter.id, place: encounter.place)
                trail.mark("upload: encounter \(status)")
                if let at = index.encounters.firstIndex(where: { $0.id == encounter.id }) {
                    index.encounters[at].created = true
                }
                save()
            } catch {
                let outcome = Outbox.judge(error, step: "encounter")
                trail.mark(outcome.line)
                for item in items {
                    if outcome.again {
                        states[item.id] = .retrying(outcome.words)
                    } else {
                        refuse(item.id, outcome.words)
                    }
                }
                stuck = stuck || outcome.again
            }
        }

        let ready = Set(index.encounters.filter(\.created).map(\.id))
        let items = index.items.filter { ready.contains($0.encounterId) && $0.failed == nil }
        let later = await withTaskGroup(of: Bool.self, returning: Bool.self) { group in
            var queue = items[...]
            for _ in 0..<Outbox.parallel {
                if let item = queue.popFirst() {
                    group.addTask { await self.sendOne(item) }
                }
            }
            var later = false
            while let again = await group.next() {
                later = later || again
                if let item = queue.popFirst() {
                    group.addTask { await self.sendOne(item) }
                }
            }
            return later
        }
        let behind = await sendAfter()
        let cased = await sendCases()
        let left = index.items
        index.encounters.removeAll { encounter in
            encounter.created && !left.contains { $0.encounterId == encounter.id } && !encounter.holds
        }
        save()
        return stuck || later || behind || cased
    }

    /// The picks, proposals and posts whose photos are all confirmed: the
    /// pick or the proposal first, then the post, each once. Answers
    /// whether one must be tried again.
    private func sendAfter() async -> Bool {
        var again = false
        let waiting = Set(index.items.map(\.encounterId))
        for encounter in index.encounters where encounter.created && !waiting.contains(encounter.id) {
            guard let after = encounter.after, after.pending else { continue }
            if let pick = after.pick, !after.pickSent {
                do {
                    let status = try await backend.pick(encounterId: encounter.id, pick)
                    trail.mark("upload: pick \(status)")
                } catch {
                    let outcome = Outbox.judge(error, step: "pick")
                    trail.mark(outcome.line)
                    if outcome.again {
                        // The post waits for its pick: in order.
                        again = true
                        continue
                    }
                    // Refused (the cat merged away meanwhile): the post
                    // matters more than the answer, which is dropped.
                }
                changeAfter(encounter.id, from: after) { $0.pickSent = true }
            }
            if let proposal = after.proposal, after.proposalDone != true {
                do {
                    let status = try await backend.propose(proposal)
                    trail.mark("upload: proposal \(status)")
                } catch let failure as ApiError where failure.code == "already_proposed" {
                    // The encounter has its new cat on the server already
                    // (a retry whose first answer was lost): sent.
                    trail.mark("upload: proposal \(failure.status), already there")
                } catch {
                    let outcome = Outbox.judge(error, step: "proposal")
                    trail.mark(outcome.line)
                    if outcome.again {
                        // The post waits for its proposal: in order.
                        again = true
                        continue
                    }
                    // Refused for good: the post that names it cannot go
                    // either, and the screen says why.
                    changeAfter(encounter.id, from: after) {
                        $0.proposalDone = true
                        $0.postFailed = outcome.words
                    }
                    posts[encounter.id] = .failed(outcome.words)
                    continue
                }
                changeAfter(encounter.id, from: after) { $0.proposalDone = true }
                if after.post == nil {
                    // "Just add": the proposal was all there was to send.
                    posts[encounter.id] = .sent
                }
            }
            guard let post = after.post, !after.postSent, after.postFailed == nil else { continue }
            do {
                let status = try await backend.post(post)
                trail.mark("upload: post \(status)")
                postWent(encounter.id, post)
            } catch let failure as ApiError where failure.code == "already_posted" {
                // Another post of this encounter is on the server (a resent
                // postId is answered with its own post, not this). The
                // encounter is in the feed, which is what "Post" was for.
                trail.mark("upload: post \(failure.status), already there")
                postWent(encounter.id, post)
            } catch let failure as ApiError where failure.code == "not_ready" || failure.status == 425 {
                // A photo is still being processed: not an error to show.
                trail.mark("upload: post \(failure.status), not ready yet")
                again = true
            } catch {
                let outcome = Outbox.judge(error, step: "post")
                trail.mark(outcome.line)
                if outcome.again {
                    again = true
                } else {
                    changeAfter(encounter.id, from: nil) { $0.postFailed = outcome.words }
                    posts[encounter.id] = .failed(outcome.words)
                }
            }
        }
        return again
    }

    /// The cases of encounters that exist, after this pass's photos: a case
    /// needs its photos' records, not their bytes. Answers whether one must
    /// be tried again. The trail says "upload: case …" by kind and number,
    /// never a kind of hurt, the note or an id.
    private func sendCases() async -> Bool {
        var again = false
        for encounter in index.encounters where encounter.created {
            for body in encounter.cases ?? [] {
                do {
                    let status = try await backend.openCase(body)
                    trail.mark("upload: case \(status)")
                    dropCase(body)
                    cases[body.caseId] = .sent
                } catch let failure as ApiError where failure.status == 425 || failure.code == "uploading" {
                    // A photo's record is not written yet: not an error to show.
                    trail.mark("upload: case \(failure.status), a photo is on its way")
                    again = true
                } catch {
                    let outcome = Outbox.judge(error, step: "case")
                    let failure = error as? ApiError
                    // Three a day: trying again within the day only fails.
                    if outcome.again && failure?.status != 429 {
                        trail.mark(outcome.line)
                        cases[body.caseId] = .waiting(outcome.words)
                        again = true
                    } else {
                        trail.mark("upload: failed, case \(failure?.status ?? 0)")
                        dropCase(body)
                        cases[body.caseId] = .refused(code: failure?.code, message: failure?.message ?? outcome.words)
                    }
                }
            }
        }
        return again
    }

    /// The case leaves the queue: the server has it, or refused it for good.
    private func dropCase(_ body: CaseBody) {
        guard let at = index.encounters.firstIndex(where: { $0.id == body.sessionId }) else { return }
        index.encounters[at].cases?.removeAll { $0 == body }
        save()
    }

    /// Changes what follows an encounter's photos, unless "Post" replaced
    /// it while a request was on its way (`from`: what was read; nil: any).
    private func changeAfter(_ encounterId: String, from: After?, _ change: (inout After) -> Void) {
        guard let at = index.encounters.firstIndex(where: { $0.id == encounterId }), var after = index.encounters[at].after else { return }
        if let from, from.pick != after.pick || from.proposal != after.proposal || from.post != after.post {
            return
        }
        change(&after)
        index.encounters[at].after = after
        save()
    }

    private func postWent(_ encounterId: String, _ post: PostBody) {
        guard let at = index.encounters.firstIndex(where: { $0.id == encounterId }), index.encounters[at].after?.post == post else { return }
        index.encounters[at].after?.postSent = true
        save()
        posts[encounterId] = .sent
        postsSent += 1
    }

    /// One photo: its record, its bytes, the confirmation. Answers whether
    /// it must be tried again.
    private func sendOne(_ item: Item) async -> Bool {
        states[item.id] = .sending(0)
        var step = "media"
        do {
            let started = try await backend.startPhoto(PhotoStart(
                encounterId: item.encounterId,
                photoId: item.id,
                capturedAt: item.capturedAt,
                gallery: item.gallery,
                place: item.place
            ))
            trail.mark("upload: media \(started.status)")
            if let target = started.target {
                step = "storage"
                let id = item.id
                let began = Date()
                let stored = try await backend.upload(file(item.id), to: target) { [weak self] value in
                    Task { @MainActor in self?.progressed(id, value) }
                }
                // How much went and how long it took: a slow link, or a
                // photo kept at full size, reads plainly in App info.
                let seconds = String(format: "%.1f", Date().timeIntervalSince(began))
                trail.mark("upload: storage \(stored.status), \(Outbox.megabytes(stored.bytes))\(stored.smaller ? " made smaller" : "") in \(seconds) s")
            }
            step = "complete"
            let status = try await backend.complete(photoId: item.id)
            trail.mark("upload: complete \(status)")
            forget(item.id)
            states[item.id] = .sent
            return false
        } catch {
            let outcome = Outbox.judge(error, step: step)
            trail.mark(outcome.line)
            if outcome.again {
                states[item.id] = .retrying(outcome.words)
                return true
            }
            refuse(item.id, outcome.words)
            return false
        }
    }

    /// What a failure means: try again or not, the words for the screen,
    /// and the trail's line (kinds and numbers, never an id).
    struct Outcome {
        let again: Bool
        let words: String
        let line: String
    }

    nonisolated static func judge(_ error: Error, step: String) -> Outcome {
        guard let failure = error as? ApiError else {
            return Outcome(again: true, words: "Something went wrong. Trying again.", line: "upload: retry, \(step) error")
        }
        switch failure.status {
        case 0:
            let kind = failure.code ?? "not reached"
            let words = kind == "timed out"
                ? "The upload took too long. Trying again."
                : "The server could not be reached. Trying again when it can."
            // Which step: on 2026-12-02 every retry was storage's, and the
            // line did not say so.
            return Outcome(again: true, words: words, line: "upload: retry, \(step), \(kind)")
        case 401:
            return Outcome(again: true, words: "Your sign-in ended. It goes on once you sign in again.", line: "upload: retry, \(step) 401")
        case 409 where step == "complete":
            // Storage has not shown the file to the server yet.
            return Outcome(again: true, words: "Storage has not confirmed it yet. Trying again.", line: "upload: retry, \(step) 409")
        case 403 where step == "storage":
            // The storage slot ran out (an hour) while the upload waited:
            // the next pass asks for a new one. Never a photo lost for it.
            return Outcome(again: true, words: "The upload waited too long. Trying again.", line: "upload: retry, storage 403")
        case 429 where step == "proposal":
            // Ten new cats a day: trying again within the day only fails.
            return Outcome(again: false, words: failure.message, line: "upload: failed, \(step) 429")
        case 400, 403, 404, 409, 413:
            return Outcome(again: false, words: failure.message, line: "upload: failed, \(step) \(failure.status)")
        case 400..<500 where step == "storage":
            return Outcome(again: false, words: failure.message, line: "upload: failed, \(step) \(failure.status)")
        default:
            return Outcome(again: true, words: "The server did not answer (\(failure.status)). Trying again.", line: "upload: retry, \(step) \(failure.status)")
        }
    }

    // ------------------------------------------------------------ the phone

    private var indexFile: URL {
        folder.appendingPathComponent("index.json")
    }

    /// "0.8 MB": what App info says an upload weighed.
    nonisolated static func megabytes(_ bytes: Int) -> String {
        String(format: "%.1f MB", Double(bytes) / 1_048_576)
    }

    nonisolated static func fileName(_ photoId: String) -> String {
        "\(photoId).jpg"
    }

    private func file(_ photoId: String) -> URL {
        folder.appendingPathComponent(Outbox.fileName(photoId))
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(index).write(to: indexFile, options: .atomic)
        } catch {
            trail.mark("upload: the queue could not be kept (\(Auth.kind(error)))")
        }
    }

    /// Off the phone: the server has it, or it was refused and dropped.
    private func forget(_ photoId: String) {
        index.items.removeAll { $0.id == photoId }
        try? FileManager.default.removeItem(at: file(photoId))
        save()
    }

    private func refuse(_ photoId: String, _ why: String) {
        if let at = index.items.firstIndex(where: { $0.id == photoId }) {
            index.items[at].failed = why
        }
        states[photoId] = .failed(why)
        save()
    }

    // ------------------------------------------------------------ the flow

    private var flowFile: URL {
        folder.appendingPathComponent("flow.json")
    }

    nonisolated static func thumbName(_ photoId: String) -> String {
        "\(photoId).thumb"
    }

    /// A new flow, at "Send": its photos' small pictures first, then the
    /// flow that names them.
    private func startFlow(encounterId: String, photos: [Chosen], alone: Bool) {
        endFlow()
        for photo in photos {
            if let small = photo.thumb.jpegData(compressionQuality: 0.7) {
                try? small.write(to: folder.appendingPathComponent(Outbox.thumbName(photo.id)), options: .atomic)
            }
            flowThumbs[photo.id] = photo.thumb
        }
        keepFlow(ScanFlow(encounterId: encounterId, photos: photos.map { ScanFlow.Shot(id: $0.id, gallery: $0.gallery) }, alone: alone))
    }

    /// The flow as the screen changed it, kept at once.
    func keepFlow(_ changed: ScanFlow) {
        flow = changed
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(changed).write(to: flowFile, options: .atomic)
        } catch {
            trail.mark("scan: the flow could not be kept (\(Auth.kind(error)))")
        }
    }

    /// The flow is over: what was kept for it leaves the phone.
    func endFlow() {
        flow = nil
        flowThumbs = [:]
        dropRefused(keeping: nil)
        try? FileManager.default.removeItem(at: flowFile)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in files where name.hasSuffix(".thumb") {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// Forgets the encounters kept only for a post refused for good (nothing
    /// of them waits), but for `encounterId`'s, whose flow still shows it.
    private func dropRefused(keeping encounterId: String?) {
        let waiting = Set(index.items.map(\.encounterId))
        let gone = index.encounters.filter { encounter in
            guard let after = encounter.after, after.postFailed != nil, !after.pending else { return false }
            return encounter.id != encounterId && !waiting.contains(encounter.id)
        }.map(\.id)
        guard !gone.isEmpty else { return }
        index.encounters.removeAll { gone.contains($0.id) }
        for id in gone {
            posts[id] = nil
        }
        save()
    }

    /// The flow the last launch left, checked before it is used: one that
    /// is not whole is dropped, and the tab opens empty.
    private func openFlow() {
        guard let data = try? Data(contentsOf: flowFile) else { return }
        guard let kept = ScanFlow.read(data) else {
            trail.mark("scan: kept flow dropped, not whole")
            endFlow()
            return
        }
        flow = kept
        trail.mark("scan: kept flow back (\(kept.step.rawValue))")
        // Posted or added, and nothing of it left waiting or refused here:
        // it reached the server, and its encounter, done, was forgotten.
        if kept.ended, posts[kept.encounterId] == nil {
            posts[kept.encounterId] = .sent
        }
        let folder = self.folder
        for shot in kept.photos {
            Task.detached(priority: .utility) {
                let small = UIImage(contentsOfFile: folder.appendingPathComponent(Outbox.thumbName(shot.id)).path)
                await MainActor.run { self.setFlowThumb(shot.id, small) }
            }
        }
    }

    private func setFlowThumb(_ photoId: String, _ thumb: UIImage?) {
        if let thumb, flow?.photos.contains(where: { $0.id == photoId }) == true {
            flowThumbs[photoId] = thumb
        }
    }

    private func progressed(_ photoId: String, _ value: Double) {
        if case .sending = states[photoId] {
            states[photoId] = .sending(value)
        }
    }

    private func setThumb(_ photoId: String, _ thumb: UIImage?) {
        if let at = batch.firstIndex(where: { $0.id == photoId }) {
            batch[at].thumb = thumb
        }
    }
}

/// A photo chosen on the Scan screen and not sent yet.
struct Chosen: Identifiable {
    let id: String
    /// JPEG, 20 MB at most.
    let jpeg: Data
    let thumb: UIImage
    let gallery: Bool
    let capturedAt: Date?
    /// Where the phone was when it was taken. Always nil from the gallery.
    let place: Fix?
    /// From where around the cat it was taken (Angle.swift): only a photo
    /// ARKit's camera took of a cat that had a place in the room. Kept
    /// with the photo on the phone and in the draft; not sent yet: the
    /// photo record has no field for it until the server change that
    /// adds one.
    var angle: ShotAngle? = nil

    /// The same photo, taken from this angle.
    func at(_ angle: ShotAngle?) -> Chosen {
        var photo = self
        photo.angle = angle
        return photo
    }
}

/// Small copies of pictures, for the grid.
enum Shrink {
    static func thumb(_ image: UIImage) -> UIImage {
        let side: CGFloat = 300
        let scale = min(1, side / max(1, min(image.size.width, image.size.height)))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

// ------------------------------------------------------------ the draft

/// Photos taken in Scan and not sent yet: "Ready" was tapped and the cat is
/// not said. They are kept on the phone beside the queue, so an app that
/// iOS closes while "Which cat is it?" is up (the model loading is when
/// memory is shortest) finds them at the next launch (the reviewer, #233).
/// Not the queue: nothing here is sent until the member says which cat, or
/// closes Scan and sends them; then the draft goes.
extension Outbox {
    struct DraftShot: Codable {
        let id: String
        let gallery: Bool
        let capturedAt: Date?
        let place: Fix?
        /// The photo's angle around the cat. Optional, so a draft kept
        /// by a build before it had one is read as it was.
        var angle: ShotAngle? = nil
    }

    /// Writes and deletes in the order they were asked: a draft dropped
    /// once its photos are in the queue is never written again after it.
    private static let draftQueue = DispatchQueue(label: "bgucats.outbox.draft")

    private var draftFolder: URL {
        folder.appendingPathComponent("draft", isDirectory: true)
    }

    /// The photos as the draft, in their order, in place of any before.
    func keepDraft(_ shots: [Chosen]) {
        let draft = draftFolder
        let listing = shots.map { DraftShot(id: $0.id, gallery: $0.gallery, capturedAt: $0.capturedAt, place: $0.place, angle: $0.angle) }
        let files = shots.map { (name: Outbox.fileName($0.id), jpeg: $0.jpeg) }
        Outbox.draftQueue.async {
            try? FileManager.default.removeItem(at: draft)
            do {
                try FileManager.default.createDirectory(at: draft, withIntermediateDirectories: true)
                for file in files {
                    try file.jpeg.write(to: draft.appendingPathComponent(file.name), options: .atomic)
                }
                // The listing last: a draft with no listing is not read.
                try JSONEncoder().encode(listing).write(to: draft.appendingPathComponent("draft.json"), options: .atomic)
            } catch {
                try? FileManager.default.removeItem(at: draft)
            }
        }
        trail.mark("scan: \(shots.count) photos kept until the cat is said")
    }

    /// The draft the last launch left, its photos in order; empty when
    /// there is none, or it is not whole.
    func draft() async -> [Chosen] {
        let draft = draftFolder
        return await withCheckedContinuation { (done: CheckedContinuation<[Chosen], Never>) in
            Outbox.draftQueue.async {
                guard
                    let data = try? Data(contentsOf: draft.appendingPathComponent("draft.json")),
                    let listing = try? JSONDecoder().decode([DraftShot].self, from: data)
                else {
                    done.resume(returning: [])
                    return
                }
                var shots: [Chosen] = []
                for shot in listing {
                    guard
                        let jpeg = try? Data(contentsOf: draft.appendingPathComponent(Outbox.fileName(shot.id))),
                        let image = UIImage(data: jpeg)
                    else {
                        // A photo missing: the draft is not whole.
                        done.resume(returning: [])
                        return
                    }
                    shots.append(Chosen(id: shot.id, jpeg: jpeg, thumb: Shrink.thumb(image), gallery: shot.gallery, capturedAt: shot.capturedAt, place: shot.place, angle: shot.angle))
                }
                done.resume(returning: shots)
            }
        }
    }

    /// The draft leaves the phone: its photos are in the queue, or the
    /// member left them.
    func dropDraft() {
        let draft = draftFolder
        Outbox.draftQueue.async {
            try? FileManager.default.removeItem(at: draft)
        }
    }
}
